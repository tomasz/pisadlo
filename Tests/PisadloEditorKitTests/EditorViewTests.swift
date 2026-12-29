import AppKit
import PisadloCore
import Testing
@testable import PisadloEditorKit

/// The editor in a window that is never shown: a window supplies the undo manager.
@MainActor
private struct Harness {
    let editor: EditorView
    let window: NSWindow
    var textView: EditorTextView { editor.textView }

    init(
        _ text: String, selection: Int? = nil, commit: Bool = false, readOnly: ReadOnlyReason? = nil,
        indentation: Indentation = Indentation(style: .spaces, width: 4),
        configure: (inout EditorConfiguration) -> Void = { _ in }
    ) {
        var configuration = EditorConfiguration(
            indentation: indentation, lineEnding: .lf,
            fontName: nil, fontSize: 13, wrapsLines: true, showsLineNumbers: !commit, showsStatusBar: true,
            guideColumn: commit ? 72 : nil, subjectColumn: commit ? 50 : nil, readOnly: readOnly
        )
        configure(&configuration)
        editor = EditorView(text: text, configuration: configuration)
        window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = editor
        textView.setSelectedRange(NSRange(location: selection ?? (text as NSString).length, length: 0))
    }

    func key(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: keyCode
        ))
    }
}

@MainActor @Suite struct IndentKeyTests {
    @Test func tabInsertsSpacesToTheNextStopAsOneUndoStep() {
        let harness = Harness("ab")
        harness.textView.insertTab(nil)
        #expect(harness.editor.text == "ab  ")
        harness.textView.undoManager?.undo()
        #expect(harness.editor.text == "ab")
    }

    @Test func tabInsertsATabWhenIndentingWithTabs() {
        let harness = Harness("", indentation: Indentation(style: .tabs, width: 4))
        harness.textView.insertTab(nil)
        #expect(harness.editor.text == "\t")
    }

    @Test func returnKeepsTheIndentAndUndoesInOneStep() {
        let harness = Harness("    if x {")
        harness.textView.insertNewline(nil)
        #expect(harness.editor.text == "    if x {\n    ")
        #expect(harness.textView.selectedRange() == NSRange(location: 15, length: 0))
        harness.textView.undoManager?.undo()
        #expect(harness.editor.text == "    if x {")
    }

    @Test func tabAndBacktabShiftSelectedLines() {
        let harness = Harness("a\nb\n")
        harness.textView.setSelectedRange(NSRange(location: 0, length: 3))
        harness.textView.insertTab(nil)
        #expect(harness.editor.text == "    a\n    b\n")
        harness.textView.insertBacktab(nil)
        #expect(harness.editor.text == "a\nb\n")
        harness.textView.insertBacktab(nil)
        #expect(harness.editor.text == "a\nb\n")
    }

    @Test func backspaceDeletesToThePreviousIndentStop() {
        let harness = Harness("      x", selection: 6)
        harness.textView.deleteBackward(nil)
        #expect(harness.editor.text == "    x")
        harness.textView.setSelectedRange(NSRange(location: 5, length: 0))
        harness.textView.deleteBackward(nil)
        #expect(harness.editor.text == "    ")
    }

    @Test func readOnlyIgnoresTheIndentKeys() {
        let harness = Harness("ab", readOnly: .viewOnly)
        harness.textView.insertTab(nil)
        harness.textView.insertNewline(nil)
        #expect(harness.editor.text == "ab")
        #expect(!harness.textView.isEditable)
    }
}

@MainActor @Suite struct WaitKeyTests {
    @Test func escapeAborts() {
        let harness = Harness("message")
        var aborted = 0
        harness.textView.onAbort = { aborted += 1 }
        harness.textView.cancelOperation(nil)
        #expect(aborted == 1)
    }

    @Test func escapeDoesNotAbortWhileTheInputMethodComposes() {
        let harness = Harness("")
        var aborted = 0
        harness.textView.onAbort = { aborted += 1 }
        harness.textView.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 0))
        #expect(harness.textView.hasMarkedText())
        harness.textView.cancelOperation(nil)
        #expect(aborted == 0)
    }

    @Test func escapeReachesAReadOnlyDocument() throws {
        let harness = Harness("log", readOnly: .viewOnly)
        var aborted = 0
        harness.textView.onAbort = { aborted += 1 }
        harness.textView.keyDown(with: try harness.key(53))
        #expect(aborted == 1)
    }

    @Test func commandReturnFinishesOnlyInWaitMode() throws {
        let harness = Harness("message")
        let commandReturn = try harness.key(36, .command)
        #expect(!harness.textView.performKeyEquivalent(with: commandReturn))

        var finished = 0
        harness.textView.onFinish = { finished += 1 }
        #expect(harness.textView.performKeyEquivalent(with: commandReturn))
        #expect(!harness.textView.performKeyEquivalent(with: try harness.key(36, [.command, .shift])))
        #expect(finished == 1)
        #expect(harness.editor.text == "message")
    }

    @Test func commandReturnFinishesWithCapsLockAndOnTheKeypad() throws {
        let harness = Harness("message")
        var finished = 0
        harness.textView.onFinish = { finished += 1 }
        #expect(harness.textView.performKeyEquivalent(with: try harness.key(36, [.command, .capsLock])))
        #expect(harness.textView.performKeyEquivalent(with: try harness.key(76, [.command, .numericPad])))
        #expect(harness.textView.performKeyEquivalent(with: try harness.key(76, [.command, .function])))
        #expect(!harness.textView.performKeyEquivalent(with: try harness.key(36, [.command, .control, .capsLock])))
        #expect(finished == 3)
    }

    @Test func commandReturnDoesNotFinishWhileTheInputMethodComposes() throws {
        let harness = Harness("")
        var finished = 0
        harness.textView.onFinish = { finished += 1 }
        harness.textView.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 0))
        #expect(!harness.textView.performKeyEquivalent(with: try harness.key(36, .command)))
        #expect(finished == 0)
    }

    @Test func escapeClosesTheFindBarInsteadOfAborting() throws {
        let harness = Harness("message")
        var aborted = 0
        harness.textView.onAbort = { aborted += 1 }
        try #require(harness.textView.enclosingScrollView).isFindBarVisible = true
        harness.textView.cancelOperation(nil)
        #expect(aborted == 0)
    }
}

@MainActor @Suite struct EditorViewTests {
    @Test func regularFilesGetAGutterThatGrowsWithTheLineCount() throws {
        let short = try #require(Harness("a\nb").textView.enclosingScrollView?.verticalRulerView)
        let long = try #require(Harness(String(repeating: "\n", count: 1000)).textView.enclosingScrollView?.verticalRulerView)
        #expect(short.ruleThickness > 0)
        #expect(long.ruleThickness > short.ruleThickness)
    }

    @Test func commitMessagesGetGuidesAndNoGutter() {
        let harness = Harness("Subject", commit: true)
        #expect(harness.textView.enclosingScrollView?.hasVerticalRuler == false)
        #expect(harness.textView.guideColumn == 72)
        #expect(harness.textView.subjectColumn == 50)
        #expect(harness.textView.metrics.advance > 0)
    }

    @Test func editsAreReportedAndRevealMovesTheInsertionPointAndTheStatus() {
        let harness = Harness("ab\ncd")
        var edits = 0
        harness.editor.onTextChange = { edits += 1 }
        harness.textView.insertTab(nil)
        #expect(edits == 1)
        harness.editor.reveal(line: 2, column: 2)
        #expect(harness.textView.selectedRange() == NSRange(location: 4, length: 0))
        #expect(harness.editor.statusBar.text == "2:2     Spaces: 4     LF")
        harness.editor.reveal(line: nil, column: 1)
        #expect(harness.textView.selectedRange() == NSRange(location: 4, length: 0))
    }

    @Test func adoptingSavedTextEditsOnlyTheDifferenceAndCanBeUndone() {
        let harness = Harness("one  \ntwo", selection: 2)
        harness.editor.adopt(savedText: "one\ntwo\n")
        #expect(harness.editor.text == "one\ntwo\n")
        #expect(harness.textView.selectedRange() == NSRange(location: 2, length: 0))
        harness.textView.undoManager?.undo()
        #expect(harness.editor.text == "one  \ntwo")
        #expect(!harness.editor.adopt(savedText: "one  \ntwo"))
    }

    @Test func adoptingSavedTextKeepsTheSelectionOnItsText() {
        // "xy" selected, after a line of spaces that the save trims.
        let harness = Harness("a\n    \nxyz")
        harness.textView.setSelectedRange(NSRange(location: 7, length: 2))
        #expect(harness.editor.adopt(savedText: "a\n\nxyz\n"))
        #expect(harness.textView.selectedRange() == NSRange(location: 3, length: 2))
        // The insertion point at the very end stays before the added line break; one
        // in trimmed spaces lands where they were.
        let end = Harness("a  \nb  ")
        end.editor.adopt(savedText: "a\nb\n")
        #expect(end.textView.selectedRange() == NSRange(location: 3, length: 0))
    }

    @Test func zoomKeepsTheGuideOnTheColumn() {
        let harness = Harness("Subject", commit: true)
        let before = harness.textView.metrics
        harness.editor.fontSize = 26
        #expect(abs(harness.textView.metrics.advance - 2 * before.advance) < 0.01)
        #expect(harness.textView.undoManager?.canUndo == false)
    }

    @Test func newIndentationLeavesTheTextTheSelectionAndUndoAlone() {
        let harness = Harness("ab")
        harness.textView.insertTab(nil)
        harness.textView.setSelectedRange(NSRange(location: 1, length: 2))
        var edits = 0
        harness.editor.onTextChange = { edits += 1 }
        harness.editor.configuration.indentation = Indentation(style: .tabs, width: 8)
        #expect(edits == 0)
        #expect(harness.editor.text == "ab  ")
        #expect(harness.textView.selectedRange() == NSRange(location: 1, length: 2))
        #expect(harness.editor.statusBar.text == "1:2     Tabs: 8     LF")
        #expect(harness.textView.defaultParagraphStyle?.defaultTabInterval == 8 * harness.textView.metrics.advance)

        harness.textView.undoManager?.undo()
        #expect(harness.editor.text == "ab")
        harness.textView.setSelectedRange(NSRange(location: 2, length: 0))
        harness.textView.insertTab(nil)
        #expect(harness.editor.text == "ab\t")
    }

    @Test func statusBarShowsTheLockAndTheItems() {
        let bar = StatusBarView()
        bar.update(items: ["3:7", "Spaces: 4", "LF"], lock: "Read-only")
        #expect(bar.text == "Read-only     3:7     Spaces: 4     LF")
        bar.update(items: ["1:1"], lock: nil)
        #expect(bar.text == "1:1")
    }

    @Test func typingGoesToTheTextOnceTheEditorIsInAWindow() {
        let harness = Harness("text")
        #expect(harness.window.firstResponder === harness.textView)
    }
}

/// The settings that only `defaults write` reaches, as the window shows them.
@MainActor @Suite struct HiddenSettingsTests {
    /// Several times wider than the window.
    private let longLine = String(repeating: "word ", count: 200)

    private func font(of harness: Harness, at index: Int) -> NSFont? {
        harness.textView.textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont
    }

    /// Whether the first line on screen holds all of the text.
    private func isOnOneLine(_ harness: Harness) throws -> Bool {
        let layoutManager = try #require(harness.textView.layoutManager)
        layoutManager.ensureLayout(for: try #require(harness.textView.textContainer))
        var line = NSRange()
        layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &line)
        return line.length == layoutManager.numberOfGlyphs
    }

    /// How far the view scrolls sideways to show the end of the first line.
    private func scrollToTheEnd(_ harness: Harness) throws -> CGFloat {
        let scrollView = try #require(harness.textView.enclosingScrollView)
        let start = scrollView.documentVisibleRect.minX
        harness.editor.reveal(line: 1, column: longLine.count)
        return scrollView.documentVisibleRect.minX - start
    }

    @Test func theNamedFontIsUsedForLoadedAndTypedTextAtAnySize() throws {
        let harness = Harness("a") { $0.fontName = "Menlo-Regular" }
        harness.textView.insertText("b", replacementRange: NSRange(location: 1, length: 0))
        let menlo = try #require(NSFont(name: "Menlo-Regular", size: 13))
        #expect(font(of: harness, at: 0) == menlo)
        #expect(font(of: harness, at: 1) == menlo)
        #expect(harness.textView.metrics == EditorMetrics(font: menlo))
        harness.editor.fontSize = 26
        #expect(font(of: harness, at: 0) == NSFont(name: "Menlo-Regular", size: 26))
    }

    @Test func anUnknownFontNameFallsBackToTheSystemMonospacedFont() {
        let harness = Harness("a") { $0.fontName = "NoSuchFont-Regular" }
        #expect(font(of: harness, at: 0) == .monospacedSystemFont(ofSize: 13, weight: .regular))
    }

    @Test func longLinesWrapByDefault() throws {
        let harness = Harness(longLine)
        #expect(try !isOnOneLine(harness))
        #expect(try scrollToTheEnd(harness) == 0)
    }

    @Test func longLinesScrollSidewaysWithoutWrapping() throws {
        let harness = Harness(longLine) { $0.wrapsLines = false }
        #expect(try isOnOneLine(harness))
        #expect(try scrollToTheEnd(harness) > 0)
        #expect(harness.textView.enclosingScrollView?.hasHorizontalScroller == true)
    }

    @Test(arguments: [true, false])
    func theTextTakesTheSpaceOfAHiddenStatusBar(isShown: Bool) throws {
        let harness = Harness("a") { $0.showsStatusBar = isShown }
        harness.window.setContentSize(NSSize(width: 900, height: 700))
        let editor = harness.editor
        #expect((editor.statusBar.window != nil) == isShown)
        var expected = editor.bounds
        if isShown {
            expected.origin.y += StatusBarView.height
            expected.size.height -= StatusBarView.height
        }
        #expect(try #require(harness.textView.enclosingScrollView).frame == expected)
    }

    @Test func aReadOnlyDocumentShowsTheStatusBarWhateverTheSetting() {
        let harness = Harness("a", readOnly: .viewOnly) { $0.showsStatusBar = false }
        #expect(harness.editor.statusBar.window != nil)
        #expect(harness.editor.statusBar.text.hasPrefix("Read-only"))
    }
}

@Suite struct EditorMetricsTests {
    let metrics = EditorMetrics(advance: 7.8, lineHeight: 16)

    @Test func guideSitsAfterTheColumnOnAWholePoint() {
        #expect(metrics.guideX(column: 72, textOrigin: 8) == 570)
        #expect(metrics.guideX(column: 50, textOrigin: 8) == 398)
        #expect(metrics.guideX(column: 0, textOrigin: 8) == 8)
    }
}

@Suite struct LineIndexTests {
    @Test func countsLines() {
        #expect(LineIndex.lineCount(in: "") == 1)
        #expect(LineIndex.lineCount(in: "a\nb") == 2)
        #expect(LineIndex.lineCount(in: "a\nb\n") == 3)
        // Longer than one scan buffer.
        #expect(LineIndex.lineCount(in: String(repeating: "abc\n", count: 5000) as NSString) == 5001)
    }

    @Test func numbersLinesForwardsAndBackwards() {
        let text: NSString = "one\ntwo\nthree\n"
        var index = LineIndex()
        #expect(index.lineNumber(at: 0, in: text) == 1)
        #expect(index.lineNumber(at: 4, in: text) == 2)
        #expect(index.lineNumber(at: 14, in: text) == 4)
        #expect(index.lineNumber(at: 8, in: text) == 3)
        #expect(index.lineNumber(at: 3, in: text) == 1)
        #expect(index.lineNumber(at: 99, in: text) == 4)
        // A remembered offset past the end of a shorter text is forgotten.
        #expect(index.lineNumber(at: 2, in: "a\nb") == 2)
    }
}
