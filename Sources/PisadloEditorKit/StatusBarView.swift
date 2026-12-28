import AppKit

/// The slim bar under the text: a lock and the reason when the document is
/// read-only on the left; position, indentation and line endings on the right.
public final class StatusBarView: NSView {
    public static let height: CGFloat = 22
    private static let margin: CGFloat = 8

    private let theme = Theme.system
    private let lockIcon = NSImageView()
    private let lockLabel = NSTextField(labelWithString: "")
    private let details = NSTextField(labelWithString: "")

    public init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: Self.height))
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        let labelHeight = ceil(font.ascender - font.descender)
        let y = ((Self.height - labelHeight) / 2).rounded()

        lockIcon.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Read-only")
        lockIcon.contentTintColor = theme.secondaryText
        lockIcon.symbolConfiguration = .init(pointSize: NSFont.smallSystemFontSize, weight: .regular)
        lockIcon.frame = NSRect(x: Self.margin, y: y, width: 14, height: labelHeight)
        lockIcon.isHidden = true

        for label in [lockLabel, details] {
            label.font = font
            label.textColor = theme.secondaryText
            label.lineBreakMode = .byTruncatingTail
        }
        lockLabel.frame = NSRect(x: lockIcon.frame.maxX + 4, y: y, width: 0, height: labelHeight)
        details.alignment = .right
        details.frame = NSRect(x: Self.margin, y: y, width: bounds.width - 2 * Self.margin, height: labelHeight)
        details.autoresizingMask = .width
        subviews = [details, lockIcon, lockLabel]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    /// - Parameters:
    ///   - items: shown right-aligned, in order (position, indentation, line endings).
    ///   - lock: why the document is read-only, `nil` when it is editable.
    public func update(items: [String], lock: String?) {
        details.stringValue = items.joined(separator: "     ")
        lockIcon.isHidden = lock == nil
        lockLabel.stringValue = lock ?? ""
        lockLabel.sizeToFit()
    }

    /// What the bar currently says, left to right.
    public var text: String {
        [lockLabel.stringValue, details.stringValue].filter { !$0.isEmpty }.joined(separator: "     ")
    }

    public override func draw(_ dirtyRect: NSRect) {
        // Not dirtyRect: since macOS 14 it can reach beyond the bounds, over the text.
        theme.background.setFill()
        bounds.fill()
        theme.guide.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
    }
}
