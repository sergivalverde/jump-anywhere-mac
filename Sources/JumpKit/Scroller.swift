import AppKit
import Carbon.HIToolbox
import JumpCore

/// Moves one panel with j and k. Main thread only.
final class Scroller {
    /// On our own wheel events, so that our key tap lets them through.
    static let tag: Int64 = 0x4A41_5343

    let panel: Target
    var onEnd: () -> Void = {}
    /// The last of our keys that is still down.
    private(set) var keyDown: UInt16?

    private let keyboardWorks: () -> Bool
    private let isKeyDown: (UInt16) -> Bool
    private var lastPress = 0.0
    private let source = CGEventSource(stateID: .privateState)
    private let home: CGPoint
    private var pointerMoved = false
    private var motion = ScrollMotion()
    private var ticker: DispatchSourceTimer?
    private var lastTick = 0.0
    private var watch: Timer?
    private var burst = 0
    private lazy var isTerminal = PanelFinder.isTerminal(panel.pid)
    private var lastG = -10.0

    init(panel: Target, isKeyDown: @escaping (UInt16) -> Bool, keyboardWorks: @escaping () -> Bool) {
        self.panel = panel
        self.isKeyDown = isKeyDown
        self.keyboardWorks = keyboardWorks
        home = CGEvent(source: nil)?.location ?? .zero
        watch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.check() }
    }

    /// True when the key does something here.
    func key(_ code: UInt16, _ characters: String, shift: Bool, isRepeat: Bool, at now: Double) -> Bool {
        let letter = characters.lowercased()
        let known = ["j", "k", "d", "u", "g"].contains(letter) || [kVK_DownArrow, kVK_UpArrow].contains(Int(code))
        guard known else { return false }
        if code == keyDown || !isRepeat { lastPress = ProcessInfo.processInfo.systemUptime }
        guard !isRepeat else { return true }  // our own clock repeats
        keyDown = code
        burst = 0
        switch (Int(code), letter) {
        case (kVK_DownArrow, _), (_, "j"): motion.press(down: true)
        case (kVK_UpArrow, _), (_, "k"): motion.press(down: false)
        case (_, "d"): motion.move(by: panel.rect.height / 2)
        case (_, "u"): motion.move(by: -panel.rect.height / 2)
        default:
            if shift { toEnd(1) } else if now - lastG < 0.7 { toEnd(-1); lastG = -10 } else { lastG = now }
        }
        startTicking()
        return true
    }

    /// True when the key was ours.
    func release(_ code: UInt16) -> Bool {
        guard code == keyDown else { return false }
        keyDown = nil
        motion.release()
        return true
    }

    func stop(pointerHome: Bool) {
        watch?.invalidate()
        ticker?.cancel()
        ticker = nil
        // Only when it is still where the wheel left it: the person can have moved it.
        if pointerHome, pointerMoved, let now = CGEvent(source: nil)?.location, hypot(now.x - panel.point.x, now.y - panel.point.y) < 3 {
            CGWarpMouseCursorPosition(home)
        }
    }

    // MARK: Movement

    /// macOS has no "to the end" for every app, so this is a row of long turns of the wheel.
    /// Shorter in terminals: a program in there can get one report for each line.
    private func toEnd(_ direction: Int) {
        motion.stop()
        burst = (isTerminal ? 2 : 12) * direction
    }

    private func startTicking() {
        guard ticker == nil else { return }
        guard panelIsReachable else { return onEnd() }  // never turn the wheel over another window
        lastTick = ProcessInfo.processInfo.systemUptime
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        t.schedule(deadline: .now(), repeating: 1.0 / 120, leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.tick() }
        ticker = t
        t.resume()
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.05, now - lastTick)
        lastTick = now
        if burst != 0 {
            turn(burst > 0 ? 20_000 : -20_000)
            burst -= burst.signum()
        } else {
            let points = motion.step(dt)
            if points != 0 { turn(points) }
        }
        if burst == 0, motion.isIdle {
            ticker?.cancel()
            ticker = nil
        }
    }

    /// The window server sends a wheel event to what lies under the event, and takes the pointer there.
    /// No scroll phases: with them AppKit adds its own momentum, and a short press moves twice as far.
    private func turn(_ points: Int) {
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                                  wheel1: Int32(-points), wheel2: 0, wheel3: 0) else { return }
        event.location = panel.point
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: Scroller.tag)
        event.post(tap: .cgSessionEventTap)
        pointerMoved = true
    }

    // MARK: Reasons to end

    private func check() {
        // Without the key-up the panel would never stop: ask the system too. Not in the first second and not
        // while the key repeats, because a wrong answer here stops a panel that must go on.
        if let key = keyDown, ProcessInfo.processInfo.systemUptime - lastPress > 1, !isKeyDown(key) { _ = release(key) }
        if !keyboardWorks() || !panelIsReachable { onEnd() }
    }

    /// False when the window went away or moved, or when something covers the place.
    private var panelIsReachable: Bool {
        let top = Desktop.current().windows.first { $0.frame.contains(panel.point) }
        return top?.pid == panel.pid && top?.frame == panel.windowFrame
    }
}
