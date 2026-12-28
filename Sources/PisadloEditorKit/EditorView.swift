import AppKit
import PisadloCore

/// The editor both front ends embed: a scroll view with the text view and its
/// line-number gutter, and the status bar underneath. Everything it shows comes
/// from an `EditorConfiguration`; the colors are `Theme.system`.
public final class EditorView: NSView, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
    public let textView: EditorTextView
    public let statusBar: StatusBarView
    public let configuration: EditorConfiguration
    /// The text was edited (typing, paste, undo).
    public var onTextChange: (() -> Void)?
    public var onSelectionChange: (() -> Void)?
    /// The view arrived in its window: the moment for whatever needs the window itself.
    public var onMoveToWindow: (() -> Void)?
    public var fontSize: Double { didSet { applyFont() } }

    private let theme = Theme.system
    private let scrollView = NSScrollView()
    // TextKit 1 is assembled by hand, and then nothing else retains the storage.
    private let storage = NSTextStorage()
    private var gutter: LineNumberGutter?
    private var editedFrom = 0

    /// - Parameter embedsStatusBar: `false` when the front end draws its own bar.
    public init(text: String, configuration: EditorConfiguration, embedsStatusBar: Bool = true) {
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
        configureScrollView(embedsStatusBar: embedsStatusBar)
        applyFont()
        storage.delegate = self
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

    /// Moves the insertion point and scrolls it into view.
    public func select(utf16Offset: Int) {
        let range = NSRange(location: min(max(0, utf16Offset), storage.length), length: 0)
        layoutSubtreeIfNeeded()
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }

    /// Takes over what a save wrote (trimmed whitespace, final newline) as one
    /// undoable edit of just the part that differs. The selection stays on the text
    /// it was on and the view does not scroll. Returns whether anything changed.
    @discardableResult
    public func adopt(savedText: String) -> Bool {
        let old = storage.mutableString
        let new = savedText as NSString
        guard !old.isEqual(to: savedText) else { return false }
        let limit = min(old.length, new.length)
        var prefix = 0
        while prefix < limit, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix,
              old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        // Where an offset of the old text is in the new one. A save only removes
        // characters (never one equal to the character kept after it) and appends
        // at the end, so walking both texts and skipping what is gone is exact.
        func moved(_ offset: Int) -> Int {
            guard offset > prefix else { return offset }
            var result = prefix
            for index in prefix..<min(offset, old.length)
            where result < new.length && old.character(at: index) == new.character(at: result) { result += 1 }
            return result
        }
        let selected = textView.selectedRange()
        let start = moved(selected.location)
        textView.apply(
            TextEdit(
                range: NSRange(location: prefix, length: old.length - prefix - suffix),
                replacement: new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix)),
                selection: NSRange(location: start, length: moved(NSMaxRange(selected)) - start)
            ),
            scrolls: false
        )
        return true
    }

    // MARK: Setup

    private func configureTextView(container: NSTextContainer) {
        textView.indentation = configuration.indentation
        textView.guideColumn = configuration.guideColumn
        textView.subjectColumn = configuration.subjectColumn
        textView.guideColor = theme.guide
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
        textView.backgroundColor = theme.background
        textView.insertionPointColor = theme.insertionPoint
        textView.selectedTextAttributes = [.backgroundColor: theme.selection]
        textView.textContainerInset = NSSize(width: 3, height: 4)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        if configuration.wrapsLines {
            container.widthTracksTextView = true
            textView.autoresizingMask = .width
        } else {
            container.size.width = CGFloat.greatestFiniteMagnitude
            textView.isHorizontallyResizable = true
        }
    }

    private func configureScrollView(embedsStatusBar: Bool) {
        let showsStatusBar = embedsStatusBar && (configuration.showsStatusBar || configuration.readOnly != nil)
        let barHeight = showsStatusBar ? StatusBarView.height : 0
        scrollView.frame = NSRect(x: 0, y: barHeight, width: bounds.width, height: bounds.height - barHeight)
        scrollView.autoresizingMask = [.width, .height]
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = !configuration.wrapsLines
        scrollView.backgroundColor = theme.background
        textView.frame.size = scrollView.contentSize
        scrollView.documentView = textView
        addSubview(scrollView)

        if showsStatusBar {
            statusBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
            statusBar.autoresizingMask = [.width, .maxYMargin]
            addSubview(statusBar)
        }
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
        let font = configuration.fontName.flatMap { NSFont(name: $0, size: size) }
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        let metrics = EditorMetrics(font: font)
        let style = NSMutableParagraphStyle()
        style.tabStops = []
        style.defaultTabInterval = metrics.tabInterval(tabWidth: configuration.indentation.tabWidth)

        textView.metrics = metrics
        textView.defaultParagraphStyle = style
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: theme.text, .paragraphStyle: style]
        // Set directly: the text view's own font setter would register with undo.
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        textView.typingAttributes = attributes
        textView.needsDisplay = true
        gutter?.font = gutterFont
        updateGutter()
    }

    private func updateGutter() {
        guard let gutter else { return }
        // shortcut: recounts every line on each edit (about 1 ms per MB); keep a running
        // count if typing in multi-megabyte files ever shows up in a profile.
        gutter.textDidChange(at: editedFrom, lineCount: LineIndex.lineCount(in: storage.mutableString), metrics: textView.metrics)
        editedFrom = storage.length
    }

    // MARK: Delegates

    public func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange, changeInLength delta: Int
    ) {
        if editedMask.contains(.editedCharacters) { editedFrom = min(editedFrom, editedRange.location) }
    }

    public func textDidChange(_ notification: Notification) {
        updateGutter()
        onTextChange?()
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        onSelectionChange?()
    }
}
