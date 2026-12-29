import Foundation

/// One replacement in a text view's storage, in UTF-16 offsets (`NSRange`), and
/// the selection to set afterwards. Applying it as a single replacement keeps
/// it a single undo step.
public struct TextEdit: Equatable, Sendable {
    public var range: NSRange
    public var replacement: String
    public var selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }
}

/// The indent keys as pure functions of (text, selection). Text is taken as
/// `NSString` so a text view's storage can be passed without copying. Lines are
/// separated by LF (documents are normalized on load). A `nil` result means
/// "let the text view do its default".
public enum IndentEngine {
    private static let lineFeed = unichar(UInt8(ascii: "\n"))
    private static let space = unichar(UInt8(ascii: " "))
    private static let tab = unichar(UInt8(ascii: "\t"))

    /// Return: a line break followed by the current line's leading whitespace
    /// (only the part before the insertion point).
    public static func newline(in text: NSString, selection: NSRange) -> TextEdit {
        let selection = clamp(selection, to: text)
        let start = lineStart(in: text, at: selection.location)
        var end = start
        while end < selection.location, [space, tab].contains(text.character(at: end)) { end += 1 }
        let replacement = "\n" + text.substring(with: NSRange(location: start, length: end - start))
        return TextEdit(
            range: selection,
            replacement: replacement,
            selection: NSRange(location: selection.location + replacement.utf16.count, length: 0)
        )
    }

    /// Tab: with a selection spanning several lines, indents those lines one level
    /// and selects them; otherwise replaces the selection with a tab, or with
    /// spaces up to the next indent stop.
    public static func tab(in text: NSString, selection: NSRange, indentation: Indentation) -> TextEdit {
        let selection = clamp(selection, to: text)
        if spansLines(text, selection) {
            let unit = indentation.style == .tabs ? "\t" : String(repeating: " ", count: max(1, indentation.width))
            return shiftLines(in: text, selection: selection) { $0.isEmpty ? $0 : unit + $0 }
        }
        let replacement: String
        switch indentation.style {
        case .tabs:
            replacement = "\t"
        case .spaces:
            let width = max(1, indentation.width)
            let column = column(in: text, at: selection.location, tabWidth: max(1, indentation.tabWidth))
            replacement = String(repeating: " ", count: width - column % width)
        }
        return TextEdit(
            range: selection,
            replacement: replacement,
            selection: NSRange(location: selection.location + replacement.utf16.count, length: 0)
        )
    }

    /// Shift-Tab: removes one indent level (a tab, or up to `width` spaces) from the
    /// start of every line the selection touches. `nil` when there is nothing to remove.
    public static func backtab(in text: NSString, selection: NSRange, indentation: Indentation) -> TextEdit? {
        let selection = clamp(selection, to: text)
        let width = max(1, indentation.width)
        func outdented(_ line: String) -> String {
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            return String(line.dropFirst(min(width, line.prefix { $0 == " " }.count)))
        }
        if spansLines(text, selection) {
            let edit = shiftLines(in: text, selection: selection, outdented)
            return edit.replacement == text.substring(with: edit.range) ? nil : edit
        }
        let start = lineStart(in: text, at: selection.location)
        let line = text.substring(with: NSRange(location: start, length: lineEnd(in: text, at: start) - start))
        let removed = line.utf16.count - outdented(line).utf16.count
        guard removed > 0 else { return nil }
        let location = max(start, selection.location - removed)
        return TextEdit(
            range: NSRange(location: start, length: removed),
            replacement: "",
            selection: NSRange(location: location, length: max(start, NSMaxRange(selection) - removed) - location)
        )
    }

    /// Backspace inside leading soft-tab whitespace deletes back to the previous
    /// indent stop. `nil` anywhere else (and when that is a single character anyway).
    public static func backspace(in text: NSString, selection: NSRange, indentation: Indentation) -> TextEdit? {
        guard indentation.style == .spaces, selection.length == 0, selection.location <= text.length else { return nil }
        let start = lineStart(in: text, at: selection.location)
        let count = selection.location - start
        guard count > 1, (start..<selection.location).allSatisfy({ text.character(at: $0) == space }) else { return nil }
        let width = max(1, indentation.width)
        let removed = count % width == 0 ? width : count % width
        guard removed > 1 else { return nil }
        let location = selection.location - removed
        return TextEdit(
            range: NSRange(location: location, length: removed),
            replacement: "",
            selection: NSRange(location: location, length: 0)
        )
    }

    // MARK: - Helpers

    private static func clamp(_ range: NSRange, to text: NSString) -> NSRange {
        let location = min(max(0, range.location), text.length)
        return NSRange(location: location, length: min(max(0, range.length), text.length - location))
    }

    private static func lineStart(in text: NSString, at location: Int) -> Int {
        var index = location
        while index > 0, text.character(at: index - 1) != lineFeed { index -= 1 }
        return index
    }

    /// Offset of the line feed ending the line at `location`, or the end of the text.
    private static func lineEnd(in text: NSString, at location: Int) -> Int {
        var index = location
        while index < text.length, text.character(at: index) != lineFeed { index += 1 }
        return index
    }

    private static func spansLines(_ text: NSString, _ selection: NSRange) -> Bool {
        (selection.location..<NSMaxRange(selection)).contains { text.character(at: $0) == lineFeed }
    }

    /// Visual column (0-based) of `location`, expanding tabs.
    // shortcut: every UTF-16 unit counts as one column (wrong for wide and combining
    // characters), upgrade if tab stops after such text ever matter.
    private static func column(in text: NSString, at location: Int, tabWidth: Int) -> Int {
        var column = 0
        for index in lineStart(in: text, at: location)..<location {
            column = text.character(at: index) == tab ? (column / tabWidth + 1) * tabWidth : column + 1
        }
        return column
    }

    /// Rewrites every line the selection touches (not a last line it merely ends
    /// at the start of) and selects the rewritten block.
    private static func shiftLines(in text: NSString, selection: NSRange, _ transform: (String) -> String) -> TextEdit {
        var last = NSMaxRange(selection)
        if selection.length > 0, text.character(at: last - 1) == lineFeed { last -= 1 }
        let start = lineStart(in: text, at: selection.location)
        let block = NSRange(location: start, length: lineEnd(in: text, at: last) - start)
        let replacement = text.substring(with: block)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { transform(String($0)) }
            .joined(separator: "\n")
        return TextEdit(
            range: block,
            replacement: replacement,
            selection: NSRange(location: start, length: replacement.utf16.count)
        )
    }
}
