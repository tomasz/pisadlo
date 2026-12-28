/// User preferences. There is no settings window: values come from
/// `defaults write io.cudz.pisadlo <key> <value>`; absent keys use these defaults.
public struct Settings: Equatable, Sendable {
    /// `nil` means the system monospaced font.
    public var fontName: String? = nil
    public var fontSize: Double = 13
    /// Used when neither `.editorconfig` nor the file's content decides.
    public var indentWidth: Int = 4
    /// Default tabs-vs-spaces, with the same precedence as `indentWidth`.
    public var insertSpaces: Bool = true
    public var wrapLines: Bool = true
    public var showLineNumbers: Bool = true
    public var showStatusBar: Bool = true
    public var commitGuideColumn: Int = 72
    public var subjectColumn: Int = 50

    public init() {}

    /// The UserDefaults keys, one per property.
    public enum Key: String, CaseIterable, Sendable {
        case fontName = "FontName"
        case fontSize = "FontSize"
        case indentWidth = "IndentWidth"
        case insertSpaces = "InsertSpaces"
        case wrapLines = "WrapLines"
        case showLineNumbers = "ShowLineNumbers"
        case showStatusBar = "ShowStatusBar"
        case commitGuideColumn = "CommitGuideColumn"
        case subjectColumn = "SubjectColumn"
    }
}

/// Port to wherever preferences are stored (UserDefaults in the apps, a fake in tests).
public protocol SettingsStore: Sendable {
    func load() -> Settings
    /// Persists the zoom level (Cmd +/−); `nil` removes it (Cmd+0), restoring the default.
    /// The only setting the app itself writes.
    func setFontSize(_ size: Double?)
}
