import CoreGraphics
import Foundation
import Testing
@testable import JumpCore

@Suite struct LabelTests {
    @Test(arguments: [0, 1, 2, 8, 9, 10, 17, 80, 81, 82, 500, 729, 3000])
    func countUniqueAndPrefixFree(_ n: Int) {
        let labels = Labels.make(n)
        #expect(labels.count == n)
        #expect(Set(labels).count == n)
        // In sorted order a prefix comes right before a word that starts with it.
        let sorted = labels.sorted()
        for (a, b) in zip(sorted, sorted.dropFirst()) { #expect(!b.hasPrefix(a)) }
        #expect(labels.allSatisfy { $0.allSatisfy(Labels.homeRow.contains) })
    }
    @Test func shortestFirstAndAsShortAsPossible() {
        #expect(Labels.make(9) == ["a", "s", "d", "f", "g", "h", "j", "k", "l"])
        #expect(Labels.make(10).map(\.count) == Array(repeating: 1, count: 8) + [2, 2])
        #expect(Labels.make(81).allSatisfy { $0.count == 2 })
        #expect(Labels.make(729).map(\.count).max() == 3)
        for n in [10, 100, 800] { let c = Labels.make(n).map(\.count); #expect(c == c.sorted()) }
        #expect(Labels.make(3, alphabet: Labels.digits) == ["1", "2", "3"])
    }
}

@Suite struct MatcherTests {
    @Test func everyLabelReachesItsOwnTarget() {
        let labels = Labels.make(200)
        for (index, label) in labels.enumerated() {
            var matcher = Matcher(labels: labels)
            for letter in label.dropLast() { #expect(matcher.type(letter) == .partial) }
            #expect(matcher.type(label.last!) == .chosen(index))
        }
    }
    @Test func typosBackspaceAndCapitals() {
        var m = Matcher(labels: ["as", "ad", "s"])
        #expect(m.type("x") == .ignored)
        #expect(m.type("A") == .partial)
        #expect(m.isAlive(0) && m.isAlive(1) && !m.isAlive(2))
        #expect(m.type("k") == .ignored)
        #expect(m.typed == "a")
        m.deleteLast(); m.deleteLast()
        #expect(m.typed == "")
        #expect(m.type("S") == .chosen(2))
    }
}

@Suite struct GeometryTests {
    let primary: CGFloat = 1440

    @Test func primaryDisplay() {
        #expect(Geometry.flip(CGRect(x: 10, y: 0, width: 100, height: 20), primaryHeight: primary)
            == CGRect(x: 10, y: 1420, width: 100, height: 20))
    }
    @Test(arguments: [
        CGRect(x: 2560, y: 200, width: 1920, height: 1080),   // right
        CGRect(x: -1512, y: 458, width: 1512, height: 982),   // left, laptop
        CGRect(x: 300, y: -1080, width: 1920, height: 1080),  // above: negative y
        CGRect(x: 0, y: 1440, width: 1728, height: 1117),     // below
    ])
    func otherDisplaysRoundTrip(_ display: CGRect) {
        let cocoa = Geometry.flip(display, primaryHeight: primary)
        #expect(Geometry.flip(cocoa, primaryHeight: primary) == display)
        // The top of the display in one system is the top in the other one.
        #expect(cocoa.maxY == primary - display.minY)
    }
    @Test(arguments: [1.0, 2.0, 3.0])
    func visionBoxIsTheSameAtEveryScale(_ scale: CGFloat) {
        let region = CGRect(x: -1512, y: 100, width: 1500, height: 1000)
        let word = CGRect(x: -1212, y: 300, width: 150, height: 20)
        let px = Geometry.pixels(word, in: region, scale: scale)
        #expect(px == CGRect(x: 300 * scale, y: 200 * scale, width: 150 * scale, height: 20 * scale))
        let w = region.width * scale, h = region.height * scale
        let box = CGRect(x: px.minX / w, y: 1 - px.maxY / h, width: px.width / w, height: px.height / h)
        let back = Geometry.fromVision(box, region: region)
        #expect(abs(back.minX - word.minX) < 0.001 && abs(back.minY - word.minY) < 0.001)
        #expect(abs(back.width - word.width) < 0.001 && abs(back.height - word.height) < 0.001)
    }
}

@Suite struct VisibilityTests {
    let window = CGRect(x: 100, y: 100, width: 800, height: 600)
    let screens = [CGRect(x: 0, y: 0, width: 1000, height: 1000), CGRect(x: -500, y: 0, width: 500, height: 500)]

    @Test func dropsHiddenAndTiny() {
        #expect(Visibility.visiblePart(of: CGRect(x: 950, y: 150, width: 50, height: 20), in: window) == nil)
        #expect(Visibility.visiblePart(of: CGRect(x: 200, y: 200, width: 1, height: 1), in: window) == nil)
        #expect(Visibility.visiblePart(of: CGRect(x: 200, y: 200, width: 0, height: 0), in: window) == nil)
        #expect(Visibility.visiblePart(of: CGRect(x: 898, y: 200, width: 60, height: 20), in: window) == nil)
        #expect(Visibility.visiblePart(of: CGRect(x: CGFloat.nan, y: 0, width: 9, height: 9), in: window) == nil)
    }
    @Test func cutsAPartlyScrolledRow() {
        #expect(Visibility.visiblePart(of: CGRect(x: 100, y: 90, width: 200, height: 24), in: window)
            == CGRect(x: 100, y: 100, width: 200, height: 14))
    }
    @Test func clickPointAvoidsCoveringWindows() {
        let rect = CGRect(x: 200, y: 200, width: 100, height: 20)
        #expect(Visibility.clickPoint(in: rect, screens: screens, occluders: []) == CGPoint(x: 250, y: 210))
        let cover = CGRect(x: 240, y: 0, width: 500, height: 900)
        let point = Visibility.clickPoint(in: rect, screens: screens, occluders: [cover])
        #expect(point != nil && !cover.contains(point!) && rect.contains(point!))
        #expect(Visibility.clickPoint(in: rect, screens: screens, occluders: [rect.insetBy(dx: -1, dy: -1)]) == nil)
    }
    @Test func clickPointMustBeOnADisplay() {
        #expect(Visibility.clickPoint(in: CGRect(x: -300, y: 100, width: 10, height: 10), screens: screens, occluders: []) != nil)
        #expect(Visibility.clickPoint(in: CGRect(x: -300, y: 700, width: 10, height: 10), screens: screens, occluders: []) == nil)
    }
    @Test func findsWindowsThatOthersCoverTogether() {
        let left = CGRect(x: 0, y: 0, width: 500, height: 900), right = CGRect(x: 500, y: 0, width: 500, height: 900)
        #expect(Visibility.isPartlyVisible(window, screens: screens, occluders: [left]))
        #expect(!Visibility.isPartlyVisible(window, screens: screens, occluders: [left, right]))
        #expect(Visibility.isPartlyVisible(window, screens: screens, occluders: [left, right.offsetBy(dx: 10, dy: 0)]))
        #expect(!Visibility.isPartlyVisible(window.offsetBy(dx: 5000, dy: 0), screens: screens, occluders: []))
    }
    @Test func mergesALinkAndItsText() {
        let link = CGRect(x: 10, y: 10, width: 100, height: 20)
        let text = CGRect(x: 12, y: 11, width: 96, height: 18)
        let row = CGRect(x: 0, y: 0, width: 600, height: 40)
        let next = CGRect(x: 112, y: 10, width: 100, height: 20)
        #expect(Visibility.withoutDuplicates([link, text, row, next]) == [0, 2, 3])
    }
}

@Suite struct WordTests {
    func words(_ s: String) -> [String] { Words.ranges(in: s).map { (s as NSString).substring(with: $0) } }
    @Test func splitsOnPunctuationAndSkipsSingles() {
        #expect(words("Hola, mundo: a b (señal) año_2") == ["Hola", "mundo", "señal", "año_2"])
        #expect(words("") == [])
        #expect(words("  \n ") == [])
    }
    @Test func rangesAreUTF16() {
        let s = "👩‍🔬 médico"
        #expect(words(s) == ["médico"])
        #expect(Words.ranges(in: s) == [(s as NSString).range(of: "médico")])
    }
}

@Suite struct KeyGuardTests {
    func after(_ seconds: Double) -> KeyGuard { var g = KeyGuard(); g.start(at: 10, for: seconds, key: 1); return g }

    // #expect cannot call a mutating method.
    func eats(_ g: inout KeyGuard, _ key: UInt16, text: Bool = true, held: Bool = false, at now: Double) -> Bool {
        g.swallows(key, isText: text, isRepeat: held, at: now)
    }

    @Test(arguments: [0.0, 0.05, 0.1, 0.15, 0.249])
    func swallowsAnExtraKeyAfterAJump(_ delay: Double) {
        var g = after(KeyGuard.afterJump)
        do { let r = eats(&g, 2, text: true, held: false, at: 10 + delay); #expect(r) }
    }
    @Test func thenTypingIsNormal() {
        var g = after(KeyGuard.afterJump)
        do { let r = eats(&g, 2, text: true, held: false, at: 10.25); #expect(!r) }
    }
    @Test func shortcutsAndEscapePassAtOnce() {
        var g = after(KeyGuard.afterJump)
        do { let r = eats(&g, 53, text: false, held: false, at: 10); #expect(!r) }
    }
    @Test func aHeldKeyStaysOutUntilItGoesUp() {
        var g = after(KeyGuard.afterJump)
        for t in stride(from: 10.0, to: 14.0, by: 0.03) { do { let r = eats(&g, 1, text: true, held: true, at: t); #expect(r) } }
        #expect(!g.isOver(at: 14))
        g.released(1)
        #expect(g.isOver(at: 14))
        do { let r = eats(&g, 1, text: true, held: false, at: 14); #expect(!r) }
    }
    @Test func anExtraKeyThatStaysDownIsHeldToo() {
        var g = after(KeyGuard.afterJump)
        do { let r = eats(&g, 2, text: true, held: false, at: 10.1); #expect(r) }
        do { let r = eats(&g, 2, text: true, held: true, at: 11); #expect(r) }
    }
}

@Suite struct ScrollMotionTests {
    /// Points moved in `seconds`, at 120 steps per second.
    func run(_ m: inout ScrollMotion, _ seconds: Double) -> Int {
        var sum = 0
        for _ in 0..<Int(seconds * 120) { sum += m.step(1.0 / 120) }
        return sum
    }
    @Test func aShortPressMovesAFewLinesAndStops() {
        var m = ScrollMotion()
        m.press(down: true)
        var moved = run(&m, 0.03)
        m.release()
        moved += run(&m, 1)
        #expect(moved == Int(ScrollMotion.tap))
        #expect(m.isIdle)
    }
    @Test func upIsTheMirrorOfDown() {
        var a = ScrollMotion(), b = ScrollMotion()
        a.press(down: true); b.press(down: false)
        let down = run(&a, 0.7), up = run(&b, 0.7)
        #expect(down == -up)
        #expect(down > 0)
    }
    @Test func holdingIsSmoothAndGetsFaster() {
        var m = ScrollMotion()
        m.press(down: true)
        var steps: [Int] = []
        for _ in 0..<240 { steps.append(m.step(1.0 / 120)) }
        #expect(steps.allSatisfy { $0 >= 6 && $0 <= 19 })
        #expect(steps.last! > steps.first! * 2)
        m.release()
        let after = run(&m, 0.5)
        #expect(abs(after) <= 1)  // the last fraction of a point
    }
    @Test func halfPageMovesExactly() {
        for want in [400.0, -333.0, 1.0] {
            var m = ScrollMotion()
            m.move(by: want)
            let moved = run(&m, 1.5)
            #expect(moved == Int(want))
            #expect(m.isIdle)
        }
    }
    @Test func theOtherKeyTurnsRoundAtOnce() {
        var m = ScrollMotion()
        m.press(down: true); _ = run(&m, 0.5)
        m.press(down: false)
        let back = run(&m, 0.1)
        #expect(back < 0)
        m.stop()
        let still = run(&m, 1)
        #expect(still == 0)
    }
}

@Suite struct PanelTests {
    let box = CGRect(x: 100, y: 100, width: 300, height: 400)
    let screens = [CGRect(x: 0, y: 0, width: 1000, height: 1000)]

    @Test func appKitContentThatDoesNotFitScrolls() {
        #expect(Panels.overflows(box, content: [CGRect(x: 100, y: -900, width: 300, height: 5000)]))
        #expect(Panels.overflows(box, content: [CGRect(x: 100, y: 480, width: 300, height: 20)]))
        #expect(!Panels.overflows(box, content: [CGRect(x: 100, y: 100, width: 300, height: 200)]))
        #expect(!Panels.overflows(box, content: [CGRect(x: 100, y: 100, width: 300, height: 1.7e13)]))
        #expect(!Panels.overflows(box, content: []))
    }
    @Test func chromiumContentWithoutHeightAtAnEdgeScrolls() {
        #expect(Panels.isScrolledOut(CGRect(x: 100, y: 500, width: 300, height: 0), of: box))
        #expect(Panels.isScrolledOut(CGRect(x: 110, y: 100, width: 80, height: 0), of: box))
        #expect(!Panels.isScrolledOut(CGRect(x: 100, y: 300, width: 300, height: 0), of: box))
        #expect(!Panels.isScrolledOut(CGRect(x: 100, y: 476, width: 300, height: 24), of: box))
        #expect(!Panels.isScrolledOut(CGRect(x: 0, y: 100, width: 0, height: 0), of: box))
    }
    @Test func paddingIsPartOfThePanelButTheWindowIsNot() {
        #expect(Panels.isWrapper(box.insetBy(dx: -12, dy: 0), of: box))
        #expect(!Panels.isWrapper(CGRect(x: 0, y: 0, width: 900, height: 500), of: box))
    }
    @Test func onePanelForEachPlace() {
        let side = CGRect(x: 420, y: 100, width: 300, height: 400)
        let inner = CGRect(x: 120, y: 300, width: 200, height: 100)
        #expect(Panels.distinct([box, box.insetBy(dx: 3, dy: 3), side, inner]) == [0, 2, 3])
    }
    @Test func theWheelTurnsOutsideTheInnerPanel() {
        let inner = CGRect(x: 150, y: 200, width: 200, height: 200)  // over the middle
        let rects = [box, inner]
        let outer = Panels.wheelPoint(0, of: rects, screens: screens, occluders: [])!
        #expect(box.contains(outer) && !inner.contains(outer))
        #expect(Panels.wheelPoint(1, of: rects, screens: screens, occluders: []) == CGPoint(x: 250, y: 300))
        #expect(Panels.wheelPoint(0, of: rects, screens: screens, occluders: [box]) == nil)
    }
}
