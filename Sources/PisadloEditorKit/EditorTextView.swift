import AppKit
import PisadloCore

/// `NSTextView` plus the few things it does not do itself: the indent keys
/// (through `IndentEngine`), the column guides, and the wait-mode keys.
public final class EditorTextView: NSTextView {
    public var indentation = Indentation(style: .spaces, width: 4)
    /// Cmd+Return. `nil` (ordinary documents) leaves the key to AppKit.
    public var onFinish: (() -> Void)?
    /// Esc. `nil` (ordinary documents) leaves the key to AppKit.
    public var onAbort: (() -> Void)?

    var guideColumn: Int?
    var subjectColumn: Int?
    var guideColor = NSColor.separatorColor
    var metrics = EditorMetrics(advance: 0, lineHeight: 0)

    // MARK: Indent keys

    public override func insertTab(_ sender: Any?) {
        apply(IndentEngine.tab(in: content, selection: selectedRange(), indentation: indentation))
    }

    public override func insertBacktab(_ sender: Any?) {
        // Nothing to outdent: do nothing rather than the default, which moves focus away.
        guard let edit = IndentEngine.backtab(in: content, selection: selectedRange(), indentation: indentation) else { return }
        apply(edit)
    }

    public override func insertNewline(_ sender: Any?) {
        apply(IndentEngine.newline(in: content, selection: selectedRange()))
    }

    public override func deleteBackward(_ sender: Any?) {
        guard let edit = IndentEngine.backspace(in: content, selection: selectedRange(), indentation: indentation) else {
            return super.deleteBackward(sender)
        }
        apply(edit)
    }

    private var content: NSString { textStorage?.mutableString ?? "" }

    /// One replacement between `shouldChangeText` and `didChangeText` is one undo step.
    func apply(_ edit: TextEdit, scrolls: Bool = true) {
        guard isEditable, shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        setSelectedRange(edit.selection)
        if scrolls { scrollRangeToVisible(edit.selection) }
    }

    // MARK: Wait-mode keys

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        // Only these four count: Caps Lock, and the keypad and fn flags that Enter carries, do not.
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // Not while an input method composes: the text would be saved with the unconfirmed composition.
        if let onFinish, isReturn, modifiers == .command, !hasMarkedText() {
            onFinish()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        // A read-only text view does not interpret keys, so Esc would never arrive as cancelOperation.
        if !isEditable, event.keyCode == 53 {
            cancelOperation(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    /// Esc. With marked text the input method takes the key before it gets here, and an
    /// open completion list takes it in its own window; both are checked or noted anyway
    /// because aborting a commit by accident is the worst outcome.
    public override func cancelOperation(_ sender: Any?) {
        if enclosingScrollView?.isFindBarVisible == true {
            let hide = NSMenuItem()
            hide.tag = NSTextFinder.Action.hideFindInterface.rawValue
            return performTextFinderAction(hide)
        }
        guard !hasMarkedText() else { return }
        // NSTextView itself has no cancelOperation: unhandled, Esc means "complete".
        if let onAbort { onAbort() } else { complete(sender) }
    }

    // MARK: Column guides

    public override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard guideColumn != nil || subjectColumn != nil else { return }
        let textOrigin = textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0)
        guideColor.setFill()
        if let guideColumn {
            let x = metrics.guideX(column: guideColumn, textOrigin: textOrigin)
            NSRect(x: x, y: rect.minY, width: 1, height: rect.height).fill(using: .sourceOver)
        }
        if let subjectColumn {
            let x = metrics.guideX(column: subjectColumn, textOrigin: textOrigin)
            NSRect(x: x, y: textContainerOrigin.y, width: 1, height: metrics.lineHeight).fill(using: .sourceOver)
        }
    }
}
