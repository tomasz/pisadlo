import Foundation

/// The indent unit of a document.
public struct Indentation: Equatable, Sendable {
    public enum Style: Equatable, Sendable {
        case tabs
        case spaces
    }

    public var style: Style
    /// Columns per indent level (the number of spaces when `style` is `.spaces`).
    public var width: Int
    /// Columns a tab character advances to.
    public var tabWidth: Int

    public init(style: Style, width: Int, tabWidth: Int? = nil) {
        self.style = style
        self.width = width
        self.tabWidth = tabWidth ?? width
    }
}

/// Line terminator of a document, preserved from load to save.
public enum LineEnding: String, Equatable, Sendable {
    case lf = "\n"
    case crlf = "\r\n"
}

/// Encoding of a document on disk, preserved from load to save.
public struct TextEncoding: Equatable, Sendable {
    public var encoding: String.Encoding
    /// Whether the file starts with a byte order mark (kept on save).
    public var hasByteOrderMark: Bool

    public init(encoding: String.Encoding = .utf8, hasByteOrderMark: Bool = false) {
        self.encoding = encoding
        self.hasByteOrderMark = hasByteOrderMark
    }
}
