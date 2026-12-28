import AppKit
import JumpKit

/// The shortcuts, kept in the app's own preferences.
enum Settings {
    static func shortcut(_ mode: Mode) -> Shortcut {
        let standard = Shortcut.standard(mode)
        guard let data = UserDefaults.standard.data(forKey: mode.rawValue) else { return standard }
        return (try? JSONDecoder().decode(Shortcut.self, from: data)) ?? standard
    }
    static func set(_ shortcut: Shortcut?, _ mode: Mode) {
        UserDefaults.standard.set(shortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: mode.rawValue)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let session = Session()
    private let hotKeys = HotKeys()
    private let toast = Toast()
    private var item: NSStatusItem!
    private var last: String?
    private lazy var settings = SettingsWindow(changed: { [weak self] in self?.registerShortcuts() },
                                               recording: { [weak self] in self?.hotKeys.clear() })

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "character.cursor.ibeam", accessibilityDescription: "Jump Anywhere")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu

        session.isShortcut = { code, flags in
            Mode.allCases.contains { Settings.shortcut($0).matches(code, flags) }
        }
        session.onLabels = { [weak self] t in
            self?.last = "Last jump: \(t.targets) labels in \(Int(t.total * 1000)) ms"
            if t.mode == .words, !t.usedOCR, !CGPreflightScreenCaptureAccess() {
                self?.toast.show("No Screen Recording permission: only the words that the app gives have labels.")
            }
        }
        session.onProblem = { [weak self] in self?.explain($0) }
        registerShortcuts()

        // Web-based apps need a moment to build their accessibility tree, so ask as soon as one comes forward.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.session.cancel()
            guard AXIsProcessTrusted(), let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            ChromiumSwitch.enableSoon(app)
        }
        if AXIsProcessTrusted() {
            NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.forEach(ChromiumSwitch.enableSoon)
        }
        let quiet = CommandLine.arguments.contains("--quiet")
        if !quiet, !AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess() { settings.open() }
    }

    private func registerShortcuts() {
        let refused = hotKeys.set(Mode.allCases.map { mode in
            (Settings.shortcut(mode), { [weak self] in self?.session.toggle(mode) })
        })
        if let first = refused.first { toast.show("macOS does not allow \(first.text). Choose another shortcut.") }
    }

    private func explain(_ problem: Session.Problem) {
        switch problem {
        case .accessibility: settings.open()
        case .secureInput: toast.show("A password field is active: macOS does not let the app read the keyboard now.")
        case .nothingFound: toast.show("Nothing to jump to here.")
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, key: String = "") {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            menu.addItem(i)
        }
        add("Jump to buttons and links   \(Settings.shortcut(.controls).text)", #selector(jumpControls))
        add("Jump to a word   \(Settings.shortcut(.words).text)", #selector(jumpWords))
        add("Scroll a panel   \(Settings.shortcut(.scroll).text)", #selector(scrollPanel))
        menu.addItem(.separator())
        if let last { add(last, nil) }
        if !AXIsProcessTrusted() { add("⚠️ Accessibility permission is missing", #selector(openSettings)) }
        if !CGPreflightScreenCaptureAccess() { add("⚠️ Screen Recording permission is missing", #selector(openSettings)) }
        add("Shortcuts and Permissions…", #selector(openSettings), key: ",")
        menu.addItem(.separator())
        add("Quit Jump Anywhere", #selector(quit), key: "q")
    }

    // The menu must be gone before the scan, or it covers what is under it.
    @objc private func jumpControls() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.session.start(.controls) } }
    @objc private func jumpWords() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.session.start(.words) } }
    @objc private func scrollPanel() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.session.start(.scroll) } }
    @objc private func openSettings() { settings.open() }
    @objc private func quit() { NSApp.terminate(nil) }
}
