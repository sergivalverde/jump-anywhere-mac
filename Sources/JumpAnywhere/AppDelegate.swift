import AppKit
import JumpKit

/// The shortcuts, kept in the app's own preferences.
enum Settings {
    static func shortcut(_ mode: Mode) -> Shortcut {
        let standard = mode == .controls ? Shortcut.controls : .words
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
            Settings.shortcut(.controls).matches(code, flags) || Settings.shortcut(.words).matches(code, flags)
        }
        session.onLabels = { [weak self] t in
            self?.last = "Último salto: \(t.targets) letras en \(Int(t.total * 1000)) ms"
            if t.mode == .words, !t.usedOCR, !CGPreflightScreenCaptureAccess() {
                self?.toast.show("Sin permiso de Grabación de pantalla: solo salen las palabras que la app deja leer.")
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
        let refused = hotKeys.set([
            (Settings.shortcut(.controls), { [weak self] in self?.session.toggle(.controls) }),
            (Settings.shortcut(.words), { [weak self] in self?.session.toggle(.words) }),
        ])
        if let first = refused.first { toast.show("macOS no deja usar \(first.text). Elige otro atajo.") }
    }

    private func explain(_ problem: Session.Problem) {
        switch problem {
        case .accessibility: settings.open()
        case .secureInput: toast.show("Hay un campo de contraseña activo: macOS no deja leer el teclado ahora.")
        case .nothingFound: toast.show("No encuentro nada donde saltar.")
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, key: String = "") {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            menu.addItem(i)
        }
        add("Saltar a botones y enlaces   \(Settings.shortcut(.controls).text)", #selector(jumpControls))
        add("Saltar a una palabra   \(Settings.shortcut(.words).text)", #selector(jumpWords))
        menu.addItem(.separator())
        if let last { add(last, nil) }
        if !AXIsProcessTrusted() { add("⚠️ Falta el permiso de Accesibilidad", #selector(openSettings)) }
        if !CGPreflightScreenCaptureAccess() { add("⚠️ Falta el permiso de Grabación de pantalla", #selector(openSettings)) }
        add("Atajos y permisos…", #selector(openSettings), key: ",")
        menu.addItem(.separator())
        add("Salir de Jump Anywhere", #selector(quit), key: "q")
    }

    // The menu must be gone before the scan, or it covers what is under it.
    @objc private func jumpControls() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.session.start(.controls) } }
    @objc private func jumpWords() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.session.start(.words) } }
    @objc private func openSettings() { settings.open() }
    @objc private func quit() { NSApp.terminate(nil) }
}
