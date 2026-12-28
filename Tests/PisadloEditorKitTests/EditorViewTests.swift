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
        indentation: Indentation = Indentation(style: .spaces, width: 4)
    ) {
        let configuration = EditorConfiguration(
            indentation: indentation, lineEnding: .lf,
            fontName: nil, fontSize: 13, wrapsLines: true, showsLineNumbers: !commit, showsStatusBar: true,
            guideColumn: commit ? 72 : nil, subjectColumn: commit ? 50 : nil, readOnly: readOnly
        )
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

    @Test func callbacksReportEditsAndSelection() {
        let harness = Harness("ab")
        var edits = 0, selections = 0
        harness.editor.onTextChange = { edits += 1 }
        harness.editor.onSelectionChange = { selections += 1 }
        harness.textView.insertTab(nil)
        #expect(edits == 1)
        #expect(selections >= 1)
        harness.editor.select(utf16Offset: 1)
        #expect(harness.textView.selectedRange() == NSRange(location: 1, length: 0))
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

    @Test func aFrontEndWithItsOwnStatusBarGetsNone() {
        let harness = Harness("text")
        #expect(harness.editor.statusBar.superview === harness.editor)
        let bare = EditorView(text: "text", configuration: harness.editor.configuration, embedsStatusBar: false)
        #expect(bare.statusBar.superview == nil)
        #expect(bare.textView.enclosingScrollView?.frame == bare.bounds)
    }
}

@Suite struct EditorMetricsTests {
    let metrics = EditorMetrics(advance: 7.8, lineHeight: 16)

    @Test func guideSitsAfterTheColumnOnAWholePoint() {
        #expect(metrics.guideX(column: 72, textOrigin: 8) == 570)
        #expect(metrics.guideX(column: 50, textOrigin: 8) == 398)
        #expect(metrics.guideX(column: 0, textOrigin: 8) == 8)
    }

    @Test func tabStopsFollowTheAdvance() {
        #expect(metrics.tabInterval(tabWidth: 4) == 31.2)
        #expect(metrics.tabInterval(tabWidth: 0) == 7.8)
    }

    @Test func gutterFitsTheLargestLineNumber() {
        #expect(metrics.gutterWidth(lineCount: 1, digitWidth: 7, padding: 6) == 26)
        #expect(metrics.gutterWidth(lineCount: 99, digitWidth: 7, padding: 6) == 26)
        #expect(metrics.gutterWidth(lineCount: 12345, digitWidth: 7, padding: 6) == 47)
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
    }

    @Test func forgetsAnAnswerAfterAnEditBeforeIt() {
        var index = LineIndex()
        #expect(index.lineNumber(at: 8, in: "one\ntwo\nthree") == 3)
        index.invalidate(from: 2)
        #expect(index.lineNumber(at: 6, in: "onetwo\nthree") == 1)
        #expect(index.lineNumber(at: 7, in: "onetwo\nthree") == 2)
        // An edit after the remembered offset leaves it valid.
        index.invalidate(from: 9)
        #expect(index.lineNumber(at: 7, in: "onetwo\nthree") == 2)
    }
}
