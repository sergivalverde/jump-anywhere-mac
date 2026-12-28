/// Short, prefix-free labels made of home-row letters.
public enum Labels {
    public static let homeRow: [Character] = Array("asdfghjkl")
    public static let digits: [Character] = Array("123456789")

    /// `count` labels, shortest first. No label is the start of another one, so a
    /// label acts as soon as its last letter is typed, without Return.
    public static func make(_ count: Int, alphabet: [Character] = homeRow) -> [String] {
        precondition(alphabet.count > 1 && Set(alphabet).count == alphabet.count)
        guard count > 0 else { return [] }
        // Grow a tree breadth first. A leaf that gets children stops being a label.
        var queue = alphabet.map { String($0) }
        var head = 0
        while queue.count - head < count {
            let parent = queue[head]
            head += 1
            for letter in alphabet { queue.append(parent + String(letter)) }
        }
        return Array(queue[head..<(head + count)])
    }
}

/// What the user typed so far against the labels on screen.
public struct Matcher {
    public enum Result: Equatable { case ignored, partial, chosen(Int) }

    public let labels: [String]
    public private(set) var typed = ""

    public init(labels: [String]) { self.labels = labels }

    /// A letter that leads to no label is ignored: a typo does not lose the labels.
    public mutating func type(_ character: Character) -> Result {
        let next = typed + String(character).lowercased()
        if let index = labels.firstIndex(of: next) {
            typed = next
            return .chosen(index)
        }
        guard labels.contains(where: { $0.hasPrefix(next) }) else { return .ignored }
        typed = next
        return .partial
    }

    public mutating func deleteLast() { if !typed.isEmpty { typed.removeLast() } }

    public func isAlive(_ index: Int) -> Bool { labels[index].hasPrefix(typed) }
}
