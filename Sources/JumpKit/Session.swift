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
            if tap == nil { cancel(); return onProblem(.accessibility) }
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

    public func cancel() {
        isActive = false
        targets = []
        overlay.hide()
        tap?.stop()
        tap = nil
    }

    /// True when the event is ours and the app in front must not get it.
    func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { cancel(); return false }  // a click or a scroll: let it through
        return key(event.keyCode, event.charactersIgnoringModifiers ?? "", event.modifierFlags)
    }

    public func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) -> Bool {
        if Int(code) == kVK_Escape { cancel(); return true }
        guard isShowing else { return false }  // still scanning: the user types in the app
        if isShortcut(code, flags) { return false }
        if flags.contains(.command) { cancel(); return false }  // ⌘Tab, ⌘C...
        switch Int(code) {
        case kVK_Tab: start(mode == .controls ? .words : .controls); return true
        case kVK_Delete: matcher.deleteLast(); overlay.update(matcher); return true
        default: break
        }
        guard let letter = characters.first, letter.isLetter else { return true }
        switch matcher.type(letter) {
        case .ignored: break
        case .partial: overlay.update(matcher)
        case .chosen(let index):
            let target = targets[index]
            cancel()
            act(target, flags.contains(.shift))
        }
        return true
    }
}
