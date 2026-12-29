/// Why a document cannot be edited. Shown next to the lock in the status bar.
public enum ReadOnlyReason: Equatable, Sendable {
    /// Opened with `--view`.
    case viewOnly
    /// The file (or, for a new file, its directory) is not writable.
    case unwritable
    case tooLarge
    case binary
}

/// Everything an editor view needs to set itself up for one document. Resolved by
/// the use-case layer from `Settings`, `.editorconfig`, the document kind and the
/// file's content, so that front ends contain no such policy.
public struct EditorConfiguration: Equatable, Sendable {
    public var indentation: Indentation
    public var lineEnding: LineEnding
    public var encoding: TextEncoding
    /// Applied to the text when it is saved.
    public var trimsTrailingWhitespace: Bool
    public var insertsFinalNewline: Bool
    /// `nil` means the system monospaced font.
    public var fontName: String?
    public var fontSize: Double
    public var wrapsLines: Bool
    public var showsLineNumbers: Bool
    public var showsStatusBar: Bool
    /// Column of the vertical guide (72 for commit messages), `nil` for none.
    public var guideColumn: Int?
    /// Column of the mark on the first line (50 for commit messages), `nil` for none.
    public var subjectColumn: Int?
    /// `nil` means editable.
    public var readOnly: ReadOnlyReason?

    public init(
        indentation: Indentation,
        lineEnding: LineEnding,
        encoding: TextEncoding = TextEncoding(),
        trimsTrailingWhitespace: Bool = false,
        insertsFinalNewline: Bool = true,
        fontName: String?,
        fontSize: Double,
        wrapsLines: Bool,
        showsLineNumbers: Bool,
        showsStatusBar: Bool,
        guideColumn: Int?,
        subjectColumn: Int?,
        readOnly: ReadOnlyReason?
    ) {
        self.indentation = indentation
        self.lineEnding = lineEnding
        self.encoding = encoding
        self.trimsTrailingWhitespace = trimsTrailingWhitespace
        self.insertsFinalNewline = insertsFinalNewline
        self.fontName = fontName
        self.fontSize = fontSize
        self.wrapsLines = wrapsLines
        self.showsLineNumbers = showsLineNumbers
        self.showsStatusBar = showsStatusBar
        self.guideColumn = guideColumn
        self.subjectColumn = subjectColumn
        self.readOnly = readOnly
    }
}
