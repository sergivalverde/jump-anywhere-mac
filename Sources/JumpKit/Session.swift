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
        let windowsOnly = only != nil, picture = picture
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let result = TargetFinder.find(mode, desktop: desktop, windowsOnly: windowsOnly, image: picture)
            let scanned = CFAbsoluteTimeGetCurrent()
            DispatchQueue.main.async {
                guard let self, self.isActive, self.run == current else { return }
                guard !result.targets.isEmpty else { self.cancel(); return self.onProblem(.nothingFound) }
                self.targets = result.targets
                self.matcher = Matcher(labels: Labels.make(result.targets.count))
                self.overlay.show(result.targets.map(\.rect), matcher: self.matcher, mode: mode,
                                  desktop: desktop, placement: self.placement)
                self.onLabels(Timing(mode: mode, targets: result.targets.count, scan: scanned - begin,
                                     total: CFAbsoluteTimeGetCurrent() - begin, usedOCR: result.usedOCR))
            }
        }
    }

    /// Closes the labels. A guard that runs after a jump goes on: the jump itself can bring another app
    /// forward, and that calls this.
    public func cancel() {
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
        keyGuard.start(at: now, for: KeyGuard.afterJump, key: code)
        tapTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            // The key-up can get lost (another app, a sleep): ask the system too.
            if self.listens, let key = self.keyGuard.heldKey, !CGEventSource.keyState(.combinedSessionState, key: key) {
                self.keyGuard.released(key)
            }
            if self.keyGuard.isOver(at: ProcessInfo.processInfo.systemUptime) { self.stopTap() }
        }
        cancel()
    }

    /// True when the event is ours and the app in front must not get it.
    func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyUp:
            release(event.keyCode)
            return false
        case .keyDown:
            return key(event.keyCode, event.charactersIgnoringModifiers ?? "", event.modifierFlags, isRepeat: event.isARepeat)
        default:
            cancel()  // a click or a scroll: let it through
            return false
        }
    }

    public func release(_ code: UInt16) { keyGuard.released(code) }

    public func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags, isRepeat: Bool = false,
                    at now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        if isShortcut(code, flags) { return false }
        guard isActive else {
            return isGuarding && keyGuard.swallows(code, isText: Session.isText(code, characters, flags), isRepeat: isRepeat, at: now)
        }
        if Int(code) == kVK_Escape { cancel(); return true }
        if flags.contains(.command) { cancel(); return false }  // ⌘Tab, ⌘C...
        // The labels are not up yet, or the key is held down: nobody wants that letter in the document.
        guard isShowing, !isRepeat else { return true }
        switch Int(code) {
        case kVK_Tab: start(mode == .controls ? .words : .controls); return true
        case kVK_Delete: matcher.deleteLast(); overlay.update(matcher); return true
        default: break
        }
        guard let letter = characters.first, letter.isLetter else { return true }
        // The rest of a label that began with a mistake must not choose something else.
        if keyGuard.swallows(code, isText: true, isRepeat: false, at: now) { return true }
        switch matcher.type(letter) {
        case .ignored: keyGuard.start(at: now, for: KeyGuard.afterMistake, key: code)
        case .partial: overlay.update(matcher)
        case .chosen(let index):
            let target = targets[index]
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
