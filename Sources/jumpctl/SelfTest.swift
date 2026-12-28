import AppKit
import JumpCore
import JumpKit

func spin(_ seconds: Double, until ok: () -> Bool = { false }) {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end, !ok() { 
        // Through NSApp, because hot keys arrive as app events.
        if let e = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.01), inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
     }
}

/// The whole path on the test window: labels, letters, real clicks. It touches no other window.
final class SelfTest {
    var lines: [String] = []
    var failed = 0
    let session = Session()
    var window: CGWindowID = 0
    let child = Process()

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        print(ok ? "  ok   " : "  FAIL ", name, ok ? "" : detail)
        if !ok { failed += 1 }
    }

    func labels(_ mode: Mode) {
        session.start(mode)
        spin(4) { self.session.isShowing }
    }

    /// Types the label of a target, like the keyboard would. The click goes out only if the test window is on top there.
    func jump(_ index: Int, shift: Bool = false) -> [String] {
        let before = lines.count
        for letter in session.shownLabels[index] {
            _ = session.key(5, shift ? String(letter).uppercased() : String(letter), shift ? .shift : [])
        }
        spin(1.5) { self.lines.count > before }
        spin(0.15)
        return Array(lines[before...])
    }

    /// A real click, only when the test window is on top there, with the pointer put back after it.
    static func safeAct(_ id: CGWindowID) -> (Target, Bool) -> Void {
        { target, right in
            // Do not move the pointer while the person uses it.
            while CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 1 { usleep(50_000) }
            guard Desktop.current().windows.first(where: { $0.frame.contains(target.point) })?.id == id else {
                print("  the test window is not on top: no click"); return
            }
            let pointer = CGEvent(source: nil)!.location
            Clicks.perform(target, right: right, raise: false)
            usleep(30_000)
            CGWarpMouseCursorPosition(pointer)
        }
    }

    func run() -> Int32 {
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["fixture"]
        let pipe = Pipe()
        child.standardOutput = pipe
        pipe.fileHandleForReading.readabilityHandler = { h in
            let new = String(decoding: h.availableData, as: UTF8.self).split(separator: "\n").map(String.init)
            DispatchQueue.main.async { self.lines += new }
        }
        try! child.run()
        defer { child.terminate() }
        spin(5) { self.lines.contains { $0.hasPrefix("window") } }
        guard let id = lines.first(where: { $0.hasPrefix("window") })?.split(separator: " ").last.flatMap({ CGWindowID($0) }) else {
            print("no test window"); return 1
        }
        window = id
        spin(0.5)

        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        session.listens = false
        session.only = id
        session.placement = .above(id)
        session.act = SelfTest.safeAct(id)

        print("controls")
        labels(.controls)
        var t = session.shownTargets
        let roles = Dictionary(grouping: t, by: \.role).mapValues(\.count)
        print("  roles", roles)
        check("3 buttons, not the disabled one", roles["AXButton"] == 3, "\(roles)")
        check("checkbox, field, editor", roles["AXCheckBox"] == 1 && roles["AXTextField"] == 1 && roles["AXTextArea"] == 1)
        check("only the visible rows of 500", (3...6).contains(roles["AXRow"] ?? 0), "\(roles["AXRow"] ?? 0)")
        func index(_ role: String, _ n: Int = 0) -> Int { t.indices.filter { t[$0].role == role }[n] }
        func again() { labels(.controls); t = session.shownTargets }
        var out = jump(index("AXButton", 1))
        check("label clicks the button", out == ["left Dos"], "\(out)")
        again(); out = jump(index("AXButton", 0), shift: true)
        check("Shift on the letters is a right click", out == ["right Uno"], "\(out)")
        again(); out = jump(index("AXCheckBox"))
        check("checkbox", out == ["left Casilla"], "\(out)")
        again(); out = jump(index("AXRow", 2))
        check("row", out == ["row 2"], "\(out)")
        again(); _ = session.key(53, "", [])
        check("Esc closes", !session.isActive && session.overlayWindows.isEmpty)
        again(); session.toggle(.controls)
        check("the same shortcut closes", !session.isActive)

        print("stray keys")
        let act = session.act
        var chosen = 0
        session.act = { _, _ in chosen += 1 }
        // Its own clock, so the delays are exact. Key codes: 0 is a, 1 is s, 13 is w.
        var now = ProcessInfo.processInfo.systemUptime
        func press(_ code: UInt16, _ c: String, after ms: Double, repeated: Bool = false, _ flags: NSEvent.ModifierFlags = []) -> Bool {
            now += ms / 1000
            return session.key(code, c, flags, isRepeat: repeated, at: now)
        }
        func fresh() { labels(.controls); chosen = 0; now = ProcessInfo.processInfo.systemUptime }
        /// The first label has one or two letters. Types all of it.
        func match() { for c in session.shownLabels[0] { _ = press(5, String(c), after: 1) } }
        for delay in [0.0, 50, 100, 150] {
            fresh(); match()
            check("extra key \(Int(delay)) ms after a match is swallowed", chosen == 1 && press(1, "s", after: delay))
        }
        fresh(); match()
        check("Escape and shortcuts pass at once", !press(53, "\u{1b}", after: 1) && !press(8, "c", after: 1, .command) && !press(0, "a", after: 1, .control))
        session.cancel()
        check("another app coming forward does not end the pause", press(1, "s", after: 10))
        fresh(); match()
        check("typing works again after 0.25 s", !press(1, "s", after: 260))
        fresh(); match()
        check("a held key stays out, however long", (0..<60).allSatisfy { _ in press(5, "g", after: 33, repeated: true) })
        session.release(5)
        check("and passes after it goes up", !press(5, "g", after: 1))
        fresh()
        let single = session.shownLabels.first { $0.count == 1 }!
        check("wrong first letter: the rest is swallowed and chooses nothing",
              press(13, "w", after: 1) && press(1, single, after: 80) && chosen == 0 && session.isShowing)
        check("after the pause the label works", press(1, single, after: 701) && chosen == 1)
        labels(.words); chosen = 0; now = ProcessInfo.processInfo.systemUptime
        let long = session.shownLabels.first { $0.count == 2 }!
        check("wrong second letter: the rest is swallowed too", press(4, String(long.first!), after: 1)
              && press(13, "w", after: 80) && press(1, String(long.last!), after: 80) && chosen == 0 && session.isShowing)
        session.start(.controls)
        check("a letter before the labels are up is swallowed", press(1, "s", after: 1) && chosen == 0)
        session.cancel()
        spin(0.4)
        session.act = act

        print("words")
        labels(.words)
        t = session.shownTargets
        print("  accessibility \(t.filter { $0.source == .accessibility }.count), ocr \(t.filter { $0.source == .ocr }.count)")
        print("  ocr read:", t.filter { $0.source == .ocr }.map(\.text).joined(separator: " "))
        let text = "El cerebro del paciente cambia poco cada año.\nLas letras saltan a cada palabra visible." as NSString
        for word in ["paciente", "saltan"] {
            let at = text.range(of: word).location
            labels(.words); t = session.shownTargets
            guard let i = t.firstIndex(where: { if case .caret(let c) = $0.kind { return c == at } else { return false } }) else {
                check("cursor before \(word)", false, "no label"); continue
            }
            out = jump(i)
            check("cursor before \"\(word)\"", out.last == "caret \(at)", "\(out)")
        }
        var hits = 0
        for word in ["Cardiff", "Lisboa", "Madrid"] {
            // By word, not by index: OCR can read an icon as text in one scan and not in the next one.
            labels(.words); t = session.shownTargets
            guard let i = t.firstIndex(where: { $0.source == .ocr && $0.text == word }) else { print("  OCR did not read \(word):", t.filter { $0.source == .ocr }.map(\.text)); continue }
            let heard = jump(i)
            if !heard.contains(where: { $0.hasPrefix("painted") }) { print("  heard for \(word): \(heard)") }
            for line in heard where line.hasPrefix("painted \(word)") {
                hits += 1
                check(line, abs(Int(line.split(separator: " ").last!)!) <= 5)
            }
        }
        check("the 3 painted words come from OCR", hits == 3, "\(hits)")
        check("the front app is the same as before", NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "(the person may have changed it)")
        print(failed == 0 ? "all ok" : "\(failed) failed")
        return failed == 0 ? 0 : 1
    }
}
