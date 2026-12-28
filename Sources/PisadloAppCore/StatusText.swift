import Foundation
import PisadloCore

/// Conversions between UTF-16 offsets (what a text view's selection is in) and
/// 1-based line:column positions (what the CLI and the status bar speak).
/// Lines are separated by LF; a column counts user-perceived characters.
public enum TextPosition {
    /// Past this many UTF-16 units into a line the column is that distance, not a count
    /// of characters: counting them costs about 100 ms in a line of a few megabytes.
    static let longLine = 10_000

    // shortcut: scans from the start of the text on every call (about 0.6 ms per MB),
    // upgrade to a cached line index if the status bar shows up in a profile.
    public static func lineAndColumn(in text: NSString, utf16Offset: Int) -> (line: Int, column: Int) {
        let offset = min(max(0, utf16Offset), text.length)
        var line = 1
        var lineStart = 0
        // In chunks: far faster on a text storage than one search per line.
        var buffer = [unichar](repeating: 0, count: 4096)
        var location = 0
        while location < offset {
            let length = min(buffer.count, offset - location)
            text.getCharacters(&buffer, range: NSRange(location: location, length: length))
            for index in 0..<length where buffer[index] == 0x0A {
                line += 1
                lineStart = location + index + 1
            }
            location += length
        }
        let distance = offset - lineStart
        let column = distance > longLine
            ? distance + 1
            : text.substring(with: NSRange(location: lineStart, length: distance)).count + 1
        return (line, column)
    }

    /// The offset of `line`:`column`, clamped to the last line and to the end of the line.
    public static func utf16Offset(in text: NSString, line: Int, column: Int? = nil) -> Int {
        var lineStart = 0
        for _ in 1..<max(1, line) {
            let found = text.range(of: "\n", options: .literal, range: NSRange(location: lineStart, length: text.length - lineStart))
            if found.location == NSNotFound { break }
            lineStart = found.location + 1
        }
        guard let column, column > 1 else { return lineStart }
        let rest = NSRange(location: lineStart, length: text.length - lineStart)
        let lineEnd = text.range(of: "\n", options: .literal, range: rest)
        let length = (lineEnd.location == NSNotFound ? text.length : lineEnd.location) - lineStart
        let content = text.substring(with: NSRange(location: lineStart, length: length))
        return lineStart + content.prefix(column - 1).utf16.count
    }
}

/// What the status bar shows.
public struct StatusText: Equatable, Sendable {
    /// `line:column` of the insertion point (the start of a selection).
    public var position: String
    public var indentation: String
    public var lineEnding: String
    /// Why the document is read-only (shown next to the lock), `nil` when it is editable.
    public var lock: String?

    public init(text: NSString, utf16Offset: Int, configuration: EditorConfiguration) {
        let (line, column) = TextPosition.lineAndColumn(in: text, utf16Offset: utf16Offset)
        position = "\(line):\(column)"
        indentation = switch configuration.indentation.style {
        case .tabs: "Tabs: \(configuration.indentation.tabWidth)"
        case .spaces: "Spaces: \(configuration.indentation.width)"
        }
        lineEnding = switch configuration.lineEnding {
        case .lf: "LF"
        case .crlf: "CRLF"
        }
        lock = switch configuration.readOnly {
        case nil: nil
        case .viewOnly: "Read-only"
        case .unwritable: "Read-only: no write permission"
        case .tooLarge: "Read-only: large file"
        case .binary: "Read-only: binary file"
        }
    }
}
