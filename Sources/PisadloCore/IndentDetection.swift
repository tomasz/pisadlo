extension Indentation {
    public enum Detected: Equatable, Sendable {
        case tabs
        case spaces(Int)
    }

    /// Guesses the indent unit from the first `maxLines` lines, or `nil` when the
    /// text gives no evidence.
    ///
    /// Tabs win when more lines start with a tab than with spaces. Otherwise the
    /// width is the most common change (2...8) in leading spaces between
    /// consecutive lines; changes of 1 are ignored because they come from aligned
    /// comment blocks (` * …`), not from indentation.
    public static func detect(in text: String, maxLines: Int = 2000) -> Detected? {
        var tabLines = 0, spaceLines = 0
        var changes = [Int](repeating: 0, count: 9)
        var previous = 0

        for line in text.utf8.split(separator: UInt8(ascii: "\n"), maxSplits: maxLines).prefix(maxLines) {
            let spaces = line.prefix { $0 == UInt8(ascii: " ") }.count
            guard let first = line.dropFirst(spaces).first, first != UInt8(ascii: "\r") else { continue }  // blank
            if spaces == 0, first == UInt8(ascii: "\t") {
                tabLines += 1
                previous = 0
                continue
            }
            if spaces > 0 { spaceLines += 1 }
            let change = abs(spaces - previous)
            if (2...8).contains(change) { changes[change] += 1 }
            previous = spaces
        }

        if tabLines > spaceLines { return .tabs }
        // On a tie the smaller width wins: a 2-space file also has changes of 4, never the reverse.
        guard let most = changes.max(), most > 0, let width = changes.firstIndex(of: most) else { return nil }
        return .spaces(width)
    }
}
