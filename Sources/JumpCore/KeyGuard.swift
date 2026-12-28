/// Keeps stray letters out of the app after the labels close: the extra key of a fast typist, or a key held down.
/// Without it, those letters go into the document where the jump landed.
public struct KeyGuard {
    public static let afterJump = 0.25
    /// After a letter that no label has, the rest of that label must not start another one.
    public static let afterMistake = 0.7

    private var until = 0.0
    private var held: UInt16?

    public init() {}

    /// `key` is the one that is down at this moment.
    public mutating func start(at now: Double, for seconds: Double, key: UInt16) {
        until = now + seconds
        held = key
    }

    /// True when the key must go nowhere. `isText` is false for Escape, arrows and shortcuts: they always pass.
    public mutating func swallows(_ key: UInt16, isText: Bool, isRepeat: Bool, at now: Double) -> Bool {
        guard isText else { return false }
        // A held key has no time limit: it stays swallowed until it goes up.
        if isRepeat, key == held { return true }
        guard now < until else { return false }
        held = key
        return true
    }

    public mutating func released(_ key: UInt16) { if key == held { held = nil } }

    /// The key that is still down, if any.
    public var heldKey: UInt16? { held }
    public func isOver(at now: Double) -> Bool { now >= until && held == nil }
}
