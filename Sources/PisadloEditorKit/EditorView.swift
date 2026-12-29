import AppKit
import PisadloCore

/// The editor both front ends embed: a scroll view with the text view and its
/// line-number gutter, and the status bar underneath. Everything it shows comes
/// from an `EditorConfiguration`; the colors are the semantic system colors.
public final class EditorView: NSView, NSTextViewDelegate {
    public let textView: EditorTextView
    public let statusBar: StatusBarView
    public let configuration: EditorConfiguration
    /// The text was edited (typing, paste, undo).
    public var onTextChange: (() -> Void)?
    /// The view arrived in its window: the moment for whatever needs the window itself.
    public var onMoveToWindow: (() -> Void)?
    public var fontSize: Double { didSet { applyFont() } }

    private let scrollView = NSScrollView()
    // TextKit 1 is assembled by hand, and then nothing else retains the storage.
    private let storage = NSTextStorage()
    private var gutter: LineNumberGutter?

    public init(text: String, configuration: EditorConfiguration) {
        self.configuration = configuration
        fontSize = configuration.fontSize
        statusBar = StatusBarView()

        // The text goes in before anything observes the storage, so there is nothing to
        // lay out, select or undo yet.
        storage.mutableString.setString(text)
        let layoutManager = NSLayoutManager()
        // Lay out only what is visible: opening a large file must not wait for all of it.
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layoutManager.addTextContainer(container)
        textView = EditorTextView(frame: .zero, textContainer: container)
        super.init(frame: NSRect(x: 0, y: 0, width: 720, height: 600))

        configureTextView(container: container)
        configureScrollView()
        applyFont()
        updateStatus()
        textView.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    public var text: String { textView.string }

    public override func viewDidMoveToWindow() {
        // Typing goes to the text, unless whoever made the window has decided otherwise.
        if let window, window.firstResponder === window { window.makeFirstResponder(textView) }
        onMoveToWindow?()
    }

    /// Places the insertion point at a 1-based position, as given on the command line
    /// (clamped to the text), and scrolls it into view. No line: nothing to do.
    public func reveal(line: Int?, column: Int?) {
        guard let line else { return }
        let range = NSRange(location: TextPosition.utf16Offset(in: storage.mutableString, line: line, column: column), length: 0)
        layoutSubtreeIfNeeded()
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }

    // MARK: Setup

    private func configureTextView(container: NSTextContainer) {
        textView.indentation = configuration.indentation
        textView.guideColumn = configuration.guideColumn
        textView.subjectColumn = configuration.subjectColumn
        textView.isEditable = configuration.readOnly == nil
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        // Plain text is taken literally: no curly quotes, dashes or replacements.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.backgroundColor = .textBackgroundColor
        textView.insertionPointColor = .controlAccentColor
        textView.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        textView.textContainerInset = NSSize(width: 3, height: 4)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        container.widthTracksTextView = true
        textView.autoresizingMask = .width
    }

    private func configureScrollView() {
        let barHeight = StatusBarView.height
        scrollView.frame = NSRect(x: 0, y: barHeight, width: bounds.width, height: bounds.height - barHeight)
        scrollView.autoresizingMask = [.width, .height]
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.backgroundColor = .textBackgroundColor
        textView.frame.size = scrollView.contentSize
        scrollView.documentView = textView
        addSubview(scrollView)

        statusBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        statusBar.autoresizingMask = [.width, .maxYMargin]
        addSubview(statusBar)
        if configuration.showsLineNumbers {
            let gutter = LineNumberGutter(scrollView: scrollView, textView: textView, font: gutterFont)
            scrollView.verticalRulerView = gutter
            scrollView.hasVerticalRuler = true
            scrollView.rulersVisible = true
            self.gutter = gutter
        }
    }

    private var gutterFont: NSFont {
        .monospacedSystemFont(ofSize: (CGFloat(fontSize) * 0.85).rounded(), weight: .regular)
    }

    private func applyFont() {
        let size = CGFloat(fontSize)
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        let metrics = EditorMetrics(font: font)
        let style = NSMutableParagraphStyle()
        style.tabStops = []
        style.defaultTabInterval = CGFloat(max(1, configuration.indentation.tabWidth)) * metrics.advance

        textView.metrics = metrics
        textView.defaultParagraphStyle = style
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: style]
        // Set directly: the text view's own font setter would register with undo.
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        textView.typingAttributes = attributes
        textView.needsDisplay = true
        gutter?.font = gutterFont
        updateGutter()
    }

    private func updateGutter() {
        // shortcut: recounts every line on each edit (about 1 ms per MB); keep a running
        // count if typing in multi-megabyte files ever shows up in a profile.
        gutter?.textDidChange(lineCount: LineIndex.lineCount(in: storage.mutableString))
    }

    private func updateStatus() {
        let status = StatusText(text: storage.mutableString, utf16Offset: textView.selectedRange().location, configuration: configuration)
        statusBar.update(items: [status.position, status.indentation, status.lineEnding], lock: status.lock)
    }

    // MARK: Delegate

    public func textDidChange(_ notification: Notification) {
        updateGutter()
        onTextChange?()
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        updateStatus()
    }
}
