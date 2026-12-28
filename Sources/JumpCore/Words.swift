import Foundation

public enum Words {
    /// UTF-16 ranges (what Accessibility uses) of the words worth a label.
    /// Punctuation around a word is left out. One-letter words are skipped.
    public static func ranges(in text: String, minimumLength: Int = 2) -> [NSRange] {
        let ns = text as NSString
        var result: [NSRange] = []
        var start = -1
        func close(_ end: Int) {
            if start >= 0, end - start >= minimumLength { result.append(NSRange(location: start, length: end - start)) }
            start = -1
        }
        for i in 0..<ns.length {
            let unit = ns.character(at: i)
            // Half of an emoji is not a letter. Accents and ñ are.
            let isWord = Unicode.Scalar(unit).map { CharacterSet.alphanumerics.contains($0) || $0 == "_" } ?? false
            if isWord { if start < 0 { start = i } } else { close(i) }
        }
        close(ns.length)
        return result
    }
}
