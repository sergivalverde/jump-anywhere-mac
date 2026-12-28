import AppKit
import JumpKit

/// Permissions and shortcuts.
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let changed: () -> Void
    private let recording: () -> Void
    private var window: NSWindow?
    private var timer: Timer?
    private var monitor: Any?
    private var accessibility = NSButton(), screen = NSButton()
    private var recorders: [Mode: NSButton] = [:]
    private var recordingMode: Mode?

    init(changed: @escaping () -> Void, recording: @escaping () -> Void) {
        self.changed = changed
        self.recording = recording
    }

    func open() {
        if window == nil { build() }
        refresh()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func windowWillClose(_ notification: Notification) {
        stopRecording()
        timer?.invalidate()
    }

    private func build() {
        func label(_ s: String, bold: Bool = false, small: Bool = false) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: s)
            l.font = small ? .systemFont(ofSize: 11) : bold ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: 13)
            if small { l.textColor = .secondaryLabelColor }
            l.preferredMaxLayoutWidth = small ? 400 : 280
            return l
        }
        func button(_ action: Selector) -> NSButton {
            let b = NSButton(title: "", target: self, action: action)
            b.bezelStyle = .rounded
            b.widthAnchor.constraint(equalToConstant: 150).isActive = true
            return b
        }
        accessibility = button(#selector(askAccessibility))
        screen = button(#selector(askScreen))
        recorders = [.controls: button(#selector(recordControls)), .words: button(#selector(recordWords)),
                     .scroll: button(#selector(recordScroll))]
        let grid = NSGridView(views: [
            [label("Accessibility"), accessibility],
            [label("Screen Recording"), screen],
            [label("Buttons, links and fields"), recorders[.controls]!],
            [label("Words"), recorders[.words]!],
            [label("Scroll a panel with j and k"), recorders[.scroll]!],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 16
        let reset = NSButton(title: "Restore Default Shortcuts", target: self, action: #selector(resetShortcuts))
        reset.bezelStyle = .rounded
        let stack = NSStackView(views: [
            label("Permissions and shortcuts", bold: true), grid, reset,
            label("Accessibility finds the buttons and clicks them. Screen Recording reads words in apps that do not give them. Pictures stay in memory: the app does not save them or send them.\n\nIf the switch in System Settings is on but the permission is still missing here, remove Jump Anywhere from that list with the minus button and grant it again.\n\nTo change a shortcut, click it and press the new keys. Esc keeps the old one.", small: true),
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: stack.fittingSize), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Jump Anywhere"
        w.contentView = stack
        w.isReleasedWhenClosed = false
        w.delegate = self
        window = w
    }

    private func refresh() {
        func show(_ b: NSButton, _ granted: Bool) {
            b.title = granted ? "✓ Granted" : "Grant…"
            b.isEnabled = !granted
        }
        show(accessibility, AXIsProcessTrusted())
        show(screen, CGPreflightScreenCaptureAccess())
        for (mode, b) in recorders { b.title = recordingMode == mode ? "Press the keys…" : Settings.shortcut(mode).text }
    }

    // macOS shows its own question and adds the app to the list. The person decides there.
    @objc private func askAccessibility() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    @objc private func askScreen() { CGRequestScreenCaptureAccess() }

    @objc private func recordControls() { record(.controls) }
    @objc private func recordWords() { record(.words) }
    @objc private func recordScroll() { record(.scroll) }
    @objc private func resetShortcuts() {
        stopRecording()
        Mode.allCases.forEach { Settings.set(nil, $0) }
        changed()
        refresh()
    }

    private func record(_ mode: Mode) {
        stopRecording()
        recordingMode = mode
        recording()  // our own shortcuts must not fire now
        refresh()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { self.stopRecording(); return nil }
            let others = Mode.allCases.filter { $0 != mode }.map(Settings.shortcut)
            guard let shortcut = Shortcut(event: event), !others.contains(shortcut) else { NSSound.beep(); return nil }
            Settings.set(shortcut, mode)
            self.stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        guard recordingMode != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recordingMode = nil
        changed()
        refresh()
    }
}
