import AppKit
import Carbon.HIToolbox
import JumpCore
import JumpKit

let args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func since(_ s: CFAbsoluteTime) -> Int { Int((CFAbsoluteTimeGetCurrent() - s) * 1000) }
func appName(_ pid: pid_t) -> String { NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?" }
let mode = Mode(rawValue: args.count > 1 ? args[1] : "") ?? .controls
let only = option("--window").flatMap { CGWindowID($0) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

switch args.first {
case "windows":
    for w in Desktop.current().windows { print(w.id, appName(w.pid), w.layer, w.frame) }
case "scan":
    // Counts and times only: it never prints what is on the screen.
    let t0 = CFAbsoluteTimeGetCurrent()
    let desktop = Desktop.current(only: only)
    let (targets, reports) = Scanner(desktop: desktop, mode: mode, budget: Double(option("--budget") ?? "") ?? 0.6).run(windowsOnly: only != nil)
    print("total \(since(t0)) ms, targets \(targets.count)")
    for r in reports { print("  \(appName(r.pid)): visited \(r.visited), targets \(r.targets), \(Int(r.milliseconds)) ms, finished \(r.finished)") }
    print("  roles", Dictionary(grouping: targets, by: \.role).mapValues(\.count))
case "ocr":
    // How many words different tilings read, and how long it takes. Prints counts only.
    let screen = Desktop.current().screens[0]
    for _ in 0..<3 { let t = CFAbsoluteTimeGetCurrent(); _ = OCR.capture(screen); print("capture \(since(t)) ms") }
    let image = OCR.capture(screen)!
    for fast in [false, true] {
        for (nx, ny) in [(1, 1), (2, 1), (2, 2), (3, 2), (3, 3), (4, 4)] {
            var best = Int.max, count = 0
            for _ in 0..<3 {
                let t = CFAbsoluteTimeGetCurrent(), lock = NSLock()
                count = 0
                DispatchQueue.concurrentPerform(iterations: nx * ny) { i in
                    let w = screen.width / CGFloat(nx), h = screen.height / CGFloat(ny)
                    let r = CGRect(x: CGFloat(i % nx) * w, y: CGFloat(i / nx) * h, width: w, height: h)
                    let n = OCR.words(in: image.cropping(to: r.applying(.init(scaleX: 2, y: 2)))!, region: r, fast: fast).count
                    lock.lock(); count += n; lock.unlock()
                }
                best = min(best, since(t))
            }
            print("fast \(fast) tiles \(nx)x\(ny): \(count) words, \(best) ms")
        }
    }
case "panels":
    // Apps, roles and frames only.
    let t0 = CFAbsoluteTimeGetCurrent()
    let r = TargetFinder.find(.scroll, desktop: Desktop.current(only: only), windowsOnly: only != nil)
    print("\(since(t0)) ms")
    for t in r.targets { print("  \(appName(t.pid)) \(t.role) \(t.rect.integral) wheel at \(Int(t.point.x)),\(Int(t.point.y))") }
case "bench":
    // Shortcut to labels drawn, in one warm process like the app. The labels stay behind everything.
    let session = Session()
    session.listens = false
    session.only = only
    session.placement = .hidden
    var times: [Session.Timing] = []
    session.onLabels = { times.append($0) }
    for _ in 0..<(Int(option("--runs") ?? "") ?? 12) { let n = times.count; session.start(mode); spin(4) { times.count > n }; session.cancel(); spin(0.2) }
    times.removeFirst()
    let totals = times.map { Int($0.total * 1000) }.sorted()
    print("\(mode.rawValue): front \(appName(Desktop.current().frontPID ?? 0)), \(times.last!.targets) labels, ocr \(times.last!.usedOCR), \(totals.count) runs, median \(totals[totals.count / 2]) ms, min \(totals.first!), max \(totals.last!)")
    print("  of that, drawing: \(Int(times.map { ($0.total - $0.scan) * 1000 }.reduce(0, +) / Double(times.count))) ms")
case "shot":
    // The real labels over one real window. Both are captured alone, so nothing else gets in the picture.
    guard let only, let out = option("--out") else { print("needs --window and --out"); break }
    let session = Session()
    session.listens = false
    session.only = only
    session.placement = .above(only)
    session.picture = { region in Pictures.take([only], region: region) }
    var timing: Session.Timing?
    session.onLabels = { timing = $0 }
    session.onProblem = { print("problem", $0) }
    session.start(mode); spin(5) { timing != nil }
    // A first run may only have switched the app's accessibility on.
    timing = nil; session.start(mode); spin(5) { timing != nil }
    for c in option("--type") ?? "" { _ = session.key(0, String(c), []) }
    spin(0.3)
    let frame = Desktop.current(only: only).windows[0].frame
    if let image = Pictures.take([only] + session.overlayWindows, region: frame) { Pictures.save(image, out) }
    let t = session.shownTargets
    print("labels \(t.count), accessibility \(t.filter { $0.source == .accessibility }.count), ocr \(t.filter { $0.source == .ocr }.count)")
    print("  roles", Dictionary(grouping: t, by: \.role).mapValues(\.count))
    session.cancel()
case "keys":
    // F20 is on no keyboard here and no app uses it, so nothing of the person's is touched.
    let tag: Int64 = 0x4A41
    func post() {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F20), keyDown: down)!
            e.setIntegerValueField(.eventSourceUserData, value: tag); e.post(tap: .cghidEventTap)
        }
        spin(0.3)
    }
    var hot = 0, tapped = 0
    let keys = HotKeys()
    let refused = keys.set([(Shortcut(keyCode: UInt32(kVK_F20), modifiers: 0, key: "F20"), { hot += 1 })])
    post(); print("hot key fires:", hot == 1 && refused.isEmpty)
    let tap = KeyTap { e in
        guard e.type == .keyDown, e.cgEvent?.getIntegerValueField(.eventSourceUserData) == tag else { return false }
        tapped += 1
        return tapped > 1  // the first one passes, the second one is kept
    }
    post(); print("the tap sees the key before the hot key:", tapped == 1, "and lets it pass:", hot == 2)
    post(); print("a kept key goes no further:", tapped == 2 && hot == 2)
    // A key that our tap keeps: which of the two key states still knows that it is down?
    let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F20), keyDown: true)!
    down.setIntegerValueField(.eventSourceUserData, value: tag); down.post(tap: .cghidEventTap); spin(0.2)
    print("kept key is down for the session:", CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_F20)),
          "for the hardware:", CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_F20)))
    tapped = 2
    let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F20), keyDown: false)!
    up.setIntegerValueField(.eventSourceUserData, value: tag); up.post(tap: .cghidEventTap); spin(0.1)
    tap?.stop(); post(); print("a stopped tap is gone:", tapped == 2 && hot == 3)
case "selftest":
    exit(SelfTest().run())
case "cold":
    // How long a Chromium app needs from the switch to a full tree, with one process that asks again and again.
    let desktop = Desktop.current(only: only)
    let t = CFAbsoluteTimeGetCurrent()
    while since(t) < 4000 {
        let n = Scanner(desktop: desktop, mode: .controls, budget: 0.6).run(windowsOnly: true).targets.count
        print("\(since(t)) ms: \(n) targets"); usleep(150_000)
    }
case "scroll":
    // Real scrolling in a test window that is on top: jumpctl scroll --window id --target n. The window logs where it is.
    guard let only else { print("needs --window"); break }
    let session = Session()
    session.listens = false
    session.only = only
    session.start(.scroll); spin(3) { session.isShowing || session.scrollingPanel != nil }
    if session.isShowing { for c in session.shownLabels[Int(option("--target") ?? "") ?? 0] { _ = session.key(5, String(c), []) } }
    guard let panel = session.scrollingPanel else { print("no panel"); break }
    print("panel", panel.role, panel.rect)
    for (c, code, hold) in [("j", 38, 0.6), ("k", 40, 0.3), ("d", 2, 0.02), ("u", 32, 0.02), ("G", 5, 0.1), ("g", 5, 0.02), ("g", 5, 0.1)] as [(String, UInt16, Double)] {
        SelfTest.waitForQuietHands()
        _ = session.key(code, c, c == "G" ? .shift : [])
        spin(hold); session.release(code); spin(0.6)
        print(c, session.scrollingPanel != nil)
        if let log = option("--log"), let text = try? String(contentsOfFile: log, encoding: .utf8) { print("   ", text.split(separator: "\n").last.map(String.init) ?? "") }
    }
    session.cancel()
case "jump":
    // One real jump on a test window that must be on top: jumpctl jump controls|words --window id (--target n | --word w) [--right]
    // Without --target it lists the targets.
    guard let only else { print("needs --window"); break }
    let session = Session()
    session.listens = false
    session.only = only
    session.placement = .hidden
    session.act = SelfTest.safeAct(only)
    var done = false
    session.onLabels = { _ in done = true }
    session.start(mode); spin(3) { done }
    let named = option("--word").flatMap { w in session.shownTargets.firstIndex { $0.text == w } }
    if let n = named ?? option("--target").flatMap({ Int($0) }), n < session.shownLabels.count {
        for c in session.shownLabels[n] { _ = session.key(0, String(c), args.contains("--right") ? .shift : []) }
        spin(0.5)
    } else {
        for (i, t) in session.shownTargets.enumerated() { print(i, session.shownLabels[i], t.role, t.source, t.text, t.rect) }
    }
case "fixture":
    let fixture = Fixture()
    app.delegate = fixture
    app.run()
default:
    print("usage: jumpctl windows | panels [--window id] | scan|bench controls|words [--window id] | shot controls|words --window id --out file.png | keys | selftest | fixture")
}
