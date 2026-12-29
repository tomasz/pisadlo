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
/// the use-case layer from `Settings`, the document kind and the
/// file's content, so that front ends contain no such policy.
public struct EditorConfiguration: Equatable, Sendable {
    public var indentation: Indentation
    public var lineEnding: LineEnding
    public var encoding: TextEncoding
    public var fontSize: Double
    public var showsLineNumbers: Bool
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
        fontSize: Double,
        showsLineNumbers: Bool,
        guideColumn: Int?,
        subjectColumn: Int?,
        readOnly: ReadOnlyReason?
    ) {
        self.indentation = indentation
        self.lineEnding = lineEnding
        self.encoding = encoding
        self.fontSize = fontSize
        self.showsLineNumbers = showsLineNumbers
        self.guideColumn = guideColumn
        self.subjectColumn = subjectColumn
        self.readOnly = readOnly
    }
}
