/// Turns key presses into smooth movement. Pure: the caller owns the clock.
/// Positive points move down the text (j), negative ones move up (k).
public struct ScrollMotion {
    /// A short press moves this much, about three lines.
    public static let tap = 54.0
    static let slow = 800.0, fast = 2200.0, rampSeconds = 0.9  // points per second

    private var direction = 0.0
    private var heldFor = 0.0
    private var owed = 0.0   // what a short press still has to move
    private var glide = 0.0  // half pages
    private var carry = 0.0  // wheel events take whole points only

    public init() {}

    public var isIdle: Bool { direction == 0 && owed == 0 && glide == 0 }

    public mutating func press(down: Bool) {
        let new = down ? 1.0 : -1.0
        if new != direction { heldFor = 0 }
        direction = new
        owed = new * ScrollMotion.tap
        glide = 0
    }

    public mutating func release() { direction = 0 }

    public mutating func move(by points: Double) {
        direction = 0
        owed = 0
        glide += points
    }

    public mutating func stop() { self = ScrollMotion() }

    /// The points to scroll for the next `dt` seconds.
    public mutating func step(_ dt: Double) -> Int {
        var move = 0.0
        if direction != 0 {
            heldFor += dt
            let ramp = min(1, heldFor / ScrollMotion.rampSeconds)
            move = direction * (ScrollMotion.slow + (ScrollMotion.fast - ScrollMotion.slow) * ramp) * dt
            owed = direction > 0 ? max(0, owed - move) : min(0, owed - move)
        } else if owed != 0 {
            move = clamp(owed, ScrollMotion.slow * dt)
            owed -= move
        }
        if glide != 0 {
            let part = clamp(glide, max(abs(glide) * 14, 400) * dt)
            glide -= part
            move += part
        }
        carry += move
        // At the end, give the last fraction too: a short press always moves the same.
        let whole = isIdle ? carry.rounded() : carry.rounded(.towardZero)
        carry = isIdle ? 0 : carry - whole
        return Int(whole)
    }

    private func clamp(_ value: Double, _ limit: Double) -> Double { max(-limit, min(limit, value)) }
}
