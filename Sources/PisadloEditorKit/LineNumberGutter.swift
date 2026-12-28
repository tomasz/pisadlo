import AppKit

/// Line numbers beside the text: the stock ruler slot of `NSScrollView`, drawing
/// one number per line (not per wrapped fragment).
final class LineNumberGutter: NSRulerView {
    private static let padding: CGFloat = 6

    private let theme = Theme.system
    var font: NSFont { didSet { needsDisplay = true } }
    private var index = LineIndex()

    init(scrollView: NSScrollView, textView: NSTextView, font: NSFont) {
        self.font = font
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        // Since macOS 14 views draw outside their bounds unless told not to; a ruler would paint over the text.
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("not used")
    }

    /// The text changed at `location` and now has `lineCount` lines.
    func textDidChange(at location: Int, lineCount: Int, metrics: EditorMetrics) {
        index.invalidate(from: location)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        let width = metrics.gutterWidth(lineCount: lineCount, digitWidth: digitWidth, padding: Self.padding)
        if width != ruleThickness { ruleThickness = width }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        dirtyRect.fill()
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView = clientView as? NSTextView,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer,
              let text = textView.textStorage?.mutableString
        else { return }
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: theme.secondaryText]
        let originY = convert(NSPoint(x: 0, y: textView.textContainerOrigin.y), from: textView).y

        func draw(_ number: Int, at fragment: NSRect) {
            let label = String(number) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(
                at: NSPoint(x: bounds.maxX - Self.padding - size.width, y: originY + fragment.midY - size.height / 2),
                withAttributes: attributes
            )
        }

        let glyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: container)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, glyphRange, _ in
            let character = layoutManager.characterIndexForGlyph(at: glyphRange.location)
            // A fragment that does not follow a line break is the continuation of a wrapped line.
            guard character == 0 || text.character(at: character - 1) == 0x0A else { return }
            draw(self.index.lineNumber(at: character, in: text), at: fragment)
        }
        // The empty last line (after a final line break, or in an empty document) has no glyphs.
        // Only when it is on screen: numbering it counts lines to the end of the text.
        let extra = layoutManager.extraLineFragmentRect
        let visible = textView.visibleRect.offsetBy(dx: 0, dy: -textView.textContainerOrigin.y)
        if extra.height > 0, extra.maxY >= visible.minY, extra.minY <= visible.maxY {
            draw(index.lineNumber(at: text.length, in: text), at: extra)
        }
    }
}
