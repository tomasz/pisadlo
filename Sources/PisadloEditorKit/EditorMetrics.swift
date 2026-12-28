import AppKit

/// Geometry that depends only on the font: the monospaced advance, from which
/// the column guides and tab stops are placed.
public struct EditorMetrics: Equatable, Sendable {
    /// Width of one column.
    public var advance: CGFloat
    public var lineHeight: CGFloat

    public init(advance: CGFloat, lineHeight: CGFloat) {
        self.advance = advance
        self.lineHeight = lineHeight
    }

    @MainActor public init(font: NSFont) {
        advance = (" " as NSString).size(withAttributes: [.font: font]).width
        lineHeight = ceil(font.ascender - font.descender + font.leading)
    }

    /// The x position just after `column` characters, snapped to a whole point so a
    /// one-point line stays sharp. `textOrigin` is where column 0 starts in the view.
    public func guideX(column: Int, textOrigin: CGFloat) -> CGFloat {
        (textOrigin + CGFloat(column) * advance).rounded()
    }

    public func tabInterval(tabWidth: Int) -> CGFloat {
        CGFloat(max(1, tabWidth)) * advance
    }

    /// Thickness of a gutter wide enough for `lineCount` (at least two digits).
    public func gutterWidth(lineCount: Int, digitWidth: CGFloat, padding: CGFloat) -> CGFloat {
        ceil(CGFloat(max(2, String(max(1, lineCount)).count)) * digitWidth + 2 * padding)
    }
}
