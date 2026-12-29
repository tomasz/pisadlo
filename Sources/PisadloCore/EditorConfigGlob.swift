/// EditorConfig section globs: `*` (not across `/`), `**`, `?`, `[seq]`, `[!seq]`,
/// `{a,b}` (nestable), `{n1..n2}`, with `\` escaping the next character.
public enum EditorConfigGlob {
    /// - Parameter path: the file's path relative to the directory of the
    ///   `.editorconfig`, `/`-separated, without a leading slash.
    ///
    /// A glob without `/` matches the file name in any subdirectory; one with `/`
    /// is anchored at the `.editorconfig`'s directory.
    public static func matches(_ glob: String, path: String) -> Bool {
        var pattern = Array(glob)[...]
        guard glob.contains("/") else {
            return match(pattern, Array(path.split(separator: "/").last ?? "")[...])
        }
        if pattern.first == "/" { pattern.removeFirst() }
        return match(pattern, Array(path)[...])
    }

    // shortcut: plain backtracking, exponential for globs with many `*`,
    // upgrade (memoize) if a real .editorconfig ever makes it slow.
    private static func match(_ pattern: ArraySlice<Character>, _ text: ArraySlice<Character>) -> Bool {
        guard let first = pattern.first else { return text.isEmpty }
        let rest = pattern.dropFirst()
        switch first {
        case "\\":
            guard let literal = rest.first else { break }
            return text.first == literal && match(rest.dropFirst(), text.dropFirst())
        case "*":
            if rest.first == "*" {
                let after = rest.dropFirst()
                // `**/` also matches no directory at all: `a/**/b` matches `a/b`.
                if after.first == "/", match(after.dropFirst(), text) { return true }
                return (text.startIndex...text.endIndex).contains { match(after, text[$0...]) }
            }
            let limit = text.firstIndex(of: "/") ?? text.endIndex
            return (text.startIndex...limit).contains { match(rest, text[$0...]) }
        case "?":
            guard let character = text.first, character != "/" else { return false }
            return match(rest, text.dropFirst())
        case "[":
            guard let (ranges, negated, after) = characterClass(rest) else { break }
            guard let character = text.first, character != "/",
                  ranges.contains(where: { $0.contains(character) }) != negated
            else { return false }
            return match(after, text.dropFirst())
        case "{":
            guard let (alternatives, after) = braces(rest) else { break }
            if alternatives.count == 1 {
                // `{single}` is literal; `{1..3}` is a number range.
                guard let bounds = numberRange(alternatives[0]) else { break }
                return numberPrefixes(of: text).contains { bounds.contains($0.value) && match(after, $0.rest) }
            }
            return alternatives.contains { match(($0 + after)[...], text) }
        default:
            break
        }
        return text.first == first && match(rest, text.dropFirst())
    }

    /// Parses `seq]` or `!seq]`; `nil` (so `[` is literal) when there is no closing bracket.
    private static func characterClass(
        _ pattern: ArraySlice<Character>
    ) -> (ranges: [ClosedRange<Character>], negated: Bool, after: ArraySlice<Character>)? {
        var body = pattern
        let negated = body.first == "!"
        if negated { body.removeFirst() }
        guard let close = body.firstIndex(of: "]"), close > body.startIndex else { return nil }
        var ranges: [ClosedRange<Character>] = []
        var index = body.startIndex
        while index < close {
            if index + 2 < close, body[index + 1] == "-", body[index] <= body[index + 2] {
                ranges.append(body[index]...body[index + 2])
                index += 3
            } else {
                ranges.append(body[index]...body[index])
                index += 1
            }
        }
        return (ranges, negated, body[(close + 1)...])
    }

    /// Parses `a,b}` into its top-level alternatives; `nil` when the brace is never closed.
    private static func braces(
        _ pattern: ArraySlice<Character>
    ) -> (alternatives: [[Character]], after: ArraySlice<Character>)? {
        var alternatives: [[Character]] = [[]]
        var depth = 0
        var index = pattern.startIndex
        while index < pattern.endIndex {
            let character = pattern[index]
            switch character {
            case "\\" where index + 1 < pattern.endIndex:
                alternatives[alternatives.count - 1] += [character, pattern[index + 1]]
                index += 2
                continue
            case "}" where depth == 0:
                return (alternatives, pattern[(index + 1)...])
            case "," where depth == 0:
                alternatives.append([])
                index += 1
                continue
            case "{": depth += 1
            case "}": depth -= 1
            default: break
            }
            alternatives[alternatives.count - 1].append(character)
            index += 1
        }
        return nil
    }

    private static func numberRange(_ body: [Character]) -> ClosedRange<Int>? {
        let text = String(body)
        guard let dots = text.range(of: ".."),
              let low = Int(text[..<dots.lowerBound]), let high = Int(text[dots.upperBound...])
        else { return nil }
        return min(low, high)...max(low, high)
    }

    /// Every integer the text starts with (`12x` starts with 1 and with 12), and what follows it.
    private static func numberPrefixes(of text: ArraySlice<Character>) -> [(value: Int, rest: ArraySlice<Character>)] {
        var result: [(Int, ArraySlice<Character>)] = []
        var end = text.startIndex
        if let sign = text.first, sign == "-" || sign == "+" { end += 1 }
        while end < text.endIndex, text[end].isASCII, text[end].isNumber {
            end += 1
            if let value = Int(String(text[text.startIndex..<end])) { result.append((value, text[end...])) }
        }
        return result
    }
}
