import AppKit

/// The colors of the editor, in one place: semantic system colors, so light/dark
/// and accent changes need no code.
@MainActor
public struct Theme {
    public var text: NSColor
    public var background: NSColor
    /// Line numbers and status bar text.
    public var secondaryText: NSColor
    /// Column guides and the gutter/status bar hairlines.
    public var guide: NSColor
    public var selection: NSColor
    public var insertionPoint: NSColor

    public static let system = Theme(
        text: .textColor,
        background: .textBackgroundColor,
        secondaryText: .secondaryLabelColor,
        guide: .separatorColor,
        selection: .selectedTextBackgroundColor,
        insertionPoint: .controlAccentColor
    )
}
