import Foundation

/// Line numbers for UTF-16 offsets. Remembers the last answer and counts from
/// there, so numbering the visible lines while scrolling does not rescan the text.
public struct LineIndex: Sendable {
    private var offset = 0
    private var line = 1

    public init() {}

    /// The 1-based number of the line containing `target`.
    public mutating func lineNumber(at target: Int, in text: NSString) -> Int {
        let target = min(max(0, target), text.length)
        if offset > text.length { invalidate(from: 0) }
        if target >= offset {
            line += Self.lineBreaks(in: text, range: NSRange(location: offset, length: target - offset))
        } else {
            line -= Self.lineBreaks(in: text, range: NSRange(location: target, length: offset - target))
        }
        offset = target
        return line
    }

    /// The text changed at `location`: forget an answer that lies after it.
    public mutating func invalidate(from location: Int) {
        if location < offset { (offset, line) = (0, 1) }
    }

    public static func lineCount(in text: NSString) -> Int {
        lineBreaks(in: text, range: NSRange(location: 0, length: text.length)) + 1
    }

    static func lineBreaks(in text: NSString, range: NSRange) -> Int {
        var count = 0
        var buffer = [unichar](repeating: 0, count: 4096)
        var location = range.location
        let end = NSMaxRange(range)
        while location < end {
            let length = min(buffer.count, end - location)
            text.getCharacters(&buffer, range: NSRange(location: location, length: length))
            for index in 0..<length where buffer[index] == 0x0A { count += 1 }
            location += length
        }
        return count
    }
}
