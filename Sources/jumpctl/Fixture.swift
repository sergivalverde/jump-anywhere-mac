import AppKit

/// A small window with one of each control. It writes what happens to it, one line per event.
/// It never becomes the key window, so tests do not take the focus from anyone.
final class QuietPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

func report(_ s: String) { print(s); fflush(stdout) }

/// Text that Accessibility cannot see: only OCR finds it.
final class Painted: NSView {
    let words = ["Cardiff", "Lisboa", "Madrid"]
    let font = NSFont.systemFont(ofSize: 15)
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { false }
    func x(_ i: Int) -> CGFloat { CGFloat(i) * 110 + 4 }
    override func draw(_ r: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        for (i, w) in words.enumerated() {
            (w as NSString).draw(at: CGPoint(x: x(i), y: 3), withAttributes: [.font: font, .foregroundColor: NSColor.black])
        }
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        for (i, w) in words.enumerated() {
            let width = (w as NSString).size(withAttributes: [.font: font]).width
            if p.x > x(i) - 6, p.x < x(i) + width { report("painted \(w) offset \(Int((p.x - x(i)).rounded()))") }
        }
    }
}

final class Button: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { report("right \(title)") }
}
final class Table: NSTableView { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
final class Editor: NSTextView { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

final class Fixture: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate {
    var panel: QuietPanel!
    let field = NSTextField(string: "campo")

    @objc func pressed(_ b: NSButton) { report("left \(b.title)") }
    func numberOfRows(in tableView: NSTableView) -> Int { 500 }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? { NSTextField(labelWithString: "Fila \(row)") }
    func tableViewSelectionDidChange(_ n: Notification) { report("row \((n.object as! NSTableView).selectedRow)") }
    func textViewDidChangeSelection(_ n: Notification) { report("caret \((n.object as! NSTextView).selectedRange().location)") }

    func applicationDidFinishLaunching(_ n: Notification) {
        let screen = NSScreen.screens[0].visibleFrame
        panel = QuietPanel(contentRect: CGRect(x: screen.maxX - 380, y: screen.minY + 20, width: 360, height: 300),
                           styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Jump Anywhere: ventana de prueba"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        let v = panel.contentView!
        func place(_ s: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { s.frame = CGRect(x: x, y: y, width: w, height: h); v.addSubview(s) }
        for (i, title) in ["Uno", "Dos", "Tres"].enumerated() {
            place(Button(title: title, target: self, action: #selector(pressed)), 10 + CGFloat(i) * 80, 262, 76, 28)
        }
        let off = Button(title: "Apagado", target: self, action: #selector(pressed)); off.isEnabled = false
        place(off, 250, 262, 90, 28)
        let check = Button(checkboxWithTitle: "Casilla", target: self, action: #selector(pressed))
        place(check, 10, 232, 90, 22)
        place(field, 110, 232, 230, 22)
        place(Painted(), 10, 198, 340, 26)
        let textScroll = NSScrollView(); textScroll.hasVerticalScroller = true
        let text = Editor(frame: CGRect(x: 0, y: 0, width: 330, height: 80))
        text.string = "El cerebro del paciente cambia poco cada año.\nLas letras saltan a cada palabra visible.\n" + (0..<60).map { "Línea oculta \($0)" }.joined(separator: "\n")
        text.font = .systemFont(ofSize: 13); text.delegate = self
        text.isVerticallyResizable = true; text.autoresizingMask = .width; text.sizeToFit()
        textScroll.documentView = text
        place(textScroll, 10, 108, 340, 84)
        let tableScroll = NSScrollView(); let table = Table()
        table.addTableColumn(NSTableColumn(identifier: .init("a"))); table.headerView = nil
        table.dataSource = self; table.delegate = self
        tableScroll.documentView = table; tableScroll.hasVerticalScroller = true
        place(tableScroll, 10, 10, 340, 90)
        for (name, scroll) in [("editor", textScroll), ("table", tableScroll)] {
            scroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { n in
                let clip = n.object as! NSClipView
                report("scroll \(name) \(Int(clip.bounds.minY)) of \(Int(clip.documentRect.height - clip.bounds.height))")
            }
        }
        panel.orderFrontRegardless()
        text.scrollToBeginningOfDocument(nil)
        report("window \(panel.windowNumber)")
        // Never outlive the test.
        Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { _ in NSApp.terminate(nil) }
    }
}
