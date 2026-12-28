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
            _ = session.key(0, shift ? String(letter).uppercased() : String(letter), shift ? .shift : [])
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
        labels(.words); t = session.shownTargets
        let painted = t.indices.filter { t[$0].source == .ocr && abs(t[$0].rect.minY - (t.filter { $0.source == .ocr }.map(\.rect.minY).max() ?? 0)) < 200 }
        var hits = 0
        for i in painted {
            labels(.words); t = session.shownTargets
            guard i < t.count, t[i].source == .ocr else { continue }
            // Buttons have text too. Only the painted row reports "painted".
            let out = jump(i)
            for line in out where line.hasPrefix("painted") {
                hits += 1
                let offset = Int(line.split(separator: " ").last!)!
                check(line, abs(offset) <= 5)
            }
        }
        check("the 3 painted words come from OCR", hits == 3, "\(hits)")
        check("the front app is the same as before", NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "(the person may have changed it)")
        print(failed == 0 ? "all ok" : "\(failed) failed")
        return failed == 0 ? 0 : 1
    }
}
