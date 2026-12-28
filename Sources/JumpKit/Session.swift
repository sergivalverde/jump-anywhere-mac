import AppKit
import Carbon.HIToolbox
import JumpCore

/// One jump: shortcut, labels, letters, action. Main thread only.
public final class Session {
    public enum Problem { case accessibility, secureInput, nothingFound }
    public struct Timing {
        public let mode: Mode, targets: Int, scan: Double, total: Double, usedOCR: Bool
    }

    public var onProblem: (Problem) -> Void = { _ in }
    public var onLabels: (Timing) -> Void = { _ in }
    /// Replaced in tests.
    public var act: (Target, Bool) -> Void = { target, right in
        DispatchQueue.global(qos: .userInteractive).async { Clicks.perform(target, right: right) }
    }
    public var placement = Overlay.Placement.onTop
    /// Tests feed keys by hand and never listen to the real keyboard.
    public var listens = true
    public var only: CGWindowID?
    /// Asks the hardware. The session state forgets a key as soon as our tap keeps it from the apps.
    public var isKeyDown: (UInt16) -> Bool = { CGEventSource.keyState(.hidSystemState, key: $0) }
    /// False when a password field took the keyboard or macOS took our tap away. Then the scroll mode ends.
    public lazy var keyboardWorks: () -> Bool = { [weak self] in
        guard let self, self.listens else { return true }
        return self.tap?.isAlive == true && !IsSecureEventInputEnabled()
    }
    public var picture: ((CGRect) -> CGImage?)?
    /// Our own shortcuts: they must reach the system also while the labels are up.
    public var isShortcut: (UInt16, NSEvent.ModifierFlags) -> Bool = { _, _ in false }

    private let overlay = Overlay()
    private var tap: KeyTap?
    private var matcher = Matcher(labels: [])
    private var targets: [Target] = []
    private var mode = Mode.controls
    private var run = 0
    private var keyGuard = KeyGuard()
    private var tapTimer: Timer?
    private var scroller: Scroller?
    private var desktop: Desktop?
    /// The panel that j and k move now.
    public var scrollingPanel: Target? { scroller?.panel }
    /// True while stray letters are kept out of the app after a jump.
    public var isGuarding: Bool { !isActive && tapTimer != nil }
    public private(set) var isActive = false
    public var isShowing: Bool { isActive && !targets.isEmpty }
    public var shownLabels: [String] { matcher.labels }
    public var shownTargets: [Target] { targets }
    public var overlayWindows: [CGWindowID] { overlay.windowNumbers }

    public init() {}

    /// The same shortcut again closes the labels. The other one changes the mode.
    public func toggle(_ mode: Mode) {
        let same = isActive && mode == self.mode
        cancel()
        if !same { start(mode) }
    }

    public func start(_ mode: Mode) {
        cancel()
        stopTap()
        keyGuard = KeyGuard()
        guard AXIsProcessTrusted() else { return onProblem(.accessibility) }
        // A password field keeps the keyboard to itself: the letters would go into it.
        if listens, IsSecureEventInputEnabled() { return onProblem(.secureInput) }
        let begin = CFAbsoluteTimeGetCurrent()
        self.mode = mode
        isActive = true
        run += 1
        let current = run
        if listens {
            tap = KeyTap { [weak self] in self?.handle($0) ?? false }
            if tap == nil { isActive = false; return onProblem(.accessibility) }
        }
        let desktop = Desktop.current(only: only)
        self.desktop = desktop
        let windowsOnly = only != nil, picture = picture
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let result = TargetFinder.find(mode, desktop: desktop, windowsOnly: windowsOnly, image: picture)
            let scanned = CFAbsoluteTimeGetCurrent()
            DispatchQueue.main.async {
                guard let self, self.isActive, self.run == current else { return }
                guard !result.targets.isEmpty else { self.cancel(); return self.onProblem(.nothingFound) }
                if mode == .scroll, result.targets.count == 1 {  // nothing to choose
                    self.scroll(result.targets[0])
                    return self.onLabels(Timing(mode: mode, targets: 1, scan: scanned - begin,
                                                total: CFAbsoluteTimeGetCurrent() - begin, usedOCR: false))
                }
                self.targets = result.targets
                let alphabet = mode == .scroll ? Labels.digits : Labels.homeRow
                self.matcher = Matcher(labels: Labels.make(result.targets.count, alphabet: alphabet))
                self.overlay.show(result.targets.map(\.rect), matcher: self.matcher, mode: mode,
                                  desktop: desktop, placement: self.placement)
                self.onLabels(Timing(mode: mode, targets: result.targets.count, scan: scanned - begin,
                                     total: CFAbsoluteTimeGetCurrent() - begin, usedOCR: result.usedOCR))
            }
        }
    }

    /// Closes the labels. A guard that runs after a jump goes on: the jump itself can bring another app
    /// forward, and that calls this.
    public func cancel() { close(pointerHome: true) }

    private func close(pointerHome: Bool) {
        if let scroller {
            // A key that is still down must not start to write in the app.
            if let key = scroller.keyDown { guardKeys(after: key, for: 0, at: ProcessInfo.processInfo.systemUptime) }
            scroller.stop(pointerHome: pointerHome)
            self.scroller = nil
        }
        isActive = false
        targets = []
        overlay.hide()
        if tapTimer == nil { stopTap() }
    }

    private func stopTap() {
        tapTimer?.invalidate()
        tapTimer = nil
        tap?.stop()
        tap = nil
    }

    /// Closes the labels, but keeps listening until the last key is up and the short pause is over.
    private func closeAfterJump(_ code: UInt16, at now: Double) {
        guardKeys(after: code, for: KeyGuard.afterJump, at: now)
        cancel()
    }

    private func guardKeys(after code: UInt16, for seconds: Double, at now: Double) {
        keyGuard.start(at: now, for: seconds, key: code)
        tapTimer?.invalidate()
        tapTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            // The key-up can get lost (another app, a sleep): ask the system too.
            if self.listens, let key = self.keyGuard.heldKey, !self.isKeyDown(key) {
                self.keyGuard.released(key)
            }
            if self.keyGuard.isOver(at: ProcessInfo.processInfo.systemUptime) { self.stopTap() }
        }
    }

    /// Starts to scroll one panel. Its own checks end it when it can no longer work.
    private func scroll(_ panel: Target) {
        targets = []
        overlay.hide()
        scroller = Scroller(panel: panel, isKeyDown: isKeyDown) { [weak self] in
            self?.keyboardWorks() ?? false
        }
        scroller?.onEnd = { [weak self] in self?.cancel() }
    }

    /// Our own wheel events come through our own tap too. They must not close the mode that sends them.
    public static func isOurWheel(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Scroller.tag
    }

    /// True when the event is ours and the app in front must not get it.
    func handle(_ event: NSEvent) -> Bool {
        if Session.isOurWheel(event) { return false }
        switch event.type {
        case .keyUp:
            let ours = scroller?.release(event.keyCode) ?? false
            release(event.keyCode)
            return ours
        case .scrollWheel where scroller != nil:
            return false  // the person may also use the wheel
        case .keyDown:
            return key(event.keyCode, event.charactersIgnoringModifiers ?? "", event.modifierFlags, isRepeat: event.isARepeat)
        default:
            // A click or a scroll: let it through. The pointer stays, or the click lands somewhere else.
            close(pointerHome: false)
            return false
        }
    }

    public func release(_ code: UInt16) {
        keyGuard.released(code)
        _ = scroller?.release(code)
    }

    public func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags, isRepeat: Bool = false,
                    at now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        if isShortcut(code, flags) { return false }
        guard isActive else {
            return isGuarding && keyGuard.swallows(code, isText: Session.isText(code, characters, flags), isRepeat: isRepeat, at: now)
        }
        if Int(code) == kVK_Escape { cancel(); return true }
        if flags.contains(.command) { cancel(); return false }  // ⌘Tab, ⌘C...
        if let scroller {
            // ⌃C and the like are shortcuts too. ⌃⌥ can still be down from our own shortcut.
            if flags.contains(.control), !flags.contains(.option) { cancel(); return false }
            if Int(code) == kVK_Tab { start(mode.next); return true }
            return scroller.key(code, characters, shift: flags.contains(.shift), isRepeat: isRepeat, at: now)
                || Session.isText(code, characters, flags.subtracting(.control))
        }
        // The labels are not up yet, or the key is held down: nobody wants that letter in the document.
        guard isShowing, !isRepeat else { return true }
        switch Int(code) {
        case kVK_Tab: start(mode.next); return true
        case kVK_Delete: matcher.deleteLast(); overlay.update(matcher); return true
        default: break
        }
        guard let character = characters.first, character.isLetter || character.isNumber else { return true }
        // The rest of a label that began with a mistake must not choose something else.
        if keyGuard.swallows(code, isText: true, isRepeat: false, at: now) { return true }
        switch matcher.type(character) {
        case .ignored: keyGuard.start(at: now, for: KeyGuard.afterMistake, key: code)
        case .partial: overlay.update(matcher)
        case .chosen(let index):
            let target = targets[index]
            if case .panel = target.kind { scroll(target); return true }
            closeAfterJump(code, at: now)
            act(target, flags.contains(.shift))
        }
        return true
    }

    /// Keys that write or delete in a document. Shortcuts, Escape, arrows and function keys are not text.
    static func isText(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) -> Bool {
        if flags.contains(.command) || flags.contains(.control) || Int(code) == kVK_Escape { return false }
        guard let scalar = characters.unicodeScalars.first else { return true }  // a dead key: ´ or ¨
        return !(0xF700...0xF8FF).contains(scalar.value) || Int(code) == kVK_ForwardDelete
    }
}
