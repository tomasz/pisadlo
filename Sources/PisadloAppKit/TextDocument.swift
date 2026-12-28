import AppKit
import PisadloAppCore
import PisadloCore
import PisadloEditorKit
import PisadloWire

/// One open file. `NSDocument` supplies the window title, proxy icon, "Edited"
/// state, save panel and unsaved-changes sheet; loading and saving are
/// `DocumentLoader`'s; the wait-mode rules are at the bottom.
final class TextDocument: NSDocument {
    /// Every file is this one type: what to do with the bytes is `DocumentLoader`'s call.
    static let typeName = "public.data"

    // Declared here rather than through NSDocumentClass entries in Info.plist; without
    // them NSDocument considers nothing writable and disables Save.
    override class var readableTypes: [String] { [typeName] }
    override class var writableTypes: [String] { [typeName] }
    override class func isNativeType(_ type: String) -> Bool { true }

    let id: DocumentID
    let configuration: EditorConfiguration
    var mode: DocumentMode { didSet { bindWaitKeys() } }
    private(set) var editor: EditorView?

    private let loader: DocumentLoader
    private weak var events: (any DocumentEvents)?
    /// Held only until the window is made; after that the text view owns the text.
    private var initialText: String?
    private var isAborted = false
    /// A waiting document had unsaved changes at Cmd+W; `canClose` clears them to get past the sheet.
    private var discardsChanges = false
    private(set) var isClosed = false
    /// Where the next window goes, so that it does not exactly cover the one before.
    private static var cascadePoint = NSPoint.zero

    init(_ presentation: DocumentPresentation, loader: DocumentLoader, events: (any DocumentEvents)?) throws {
        let loaded = try loader.load(presentation.fileURL, viewOnly: presentation.viewOnly)
        id = presentation.id
        mode = presentation.mode
        configuration = loaded.configuration
        initialText = loaded.text
        self.loader = loader
        self.events = events
        super.init()
        fileType = Self.typeName
        fileURL = presentation.fileURL
        // What NSDocument compares on save to notice that someone else changed the file.
        fileModificationDate = try? presentation.fileURL?.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate
    }

    override func makeWindowControllers() {
        let editor = EditorView(text: initialText ?? "", configuration: configuration)
        initialText = nil
        self.editor = editor
        // Nothing to compute for a bar that is not shown.
        if editor.statusBar.superview != nil {
            editor.onSelectionChange = { [unowned self] in updateStatus() }
            updateStatus()
        }
        bindWaitKeys()

        let window = NSWindow(
            contentRect: editor.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: true
        )
        window.contentView = editor
        window.makeFirstResponder(editor.textView)
        window.isRestorable = false
        window.center()
        let controller = NSWindowController(window: window)
        controller.windowFrameAutosaveName = "Document"
        addWindowController(controller)
        // By hand: a window controller only cascades windows it loads from a nib.
        Self.cascadePoint = window.cascadeTopLeft(from: Self.cascadePoint)
    }

    /// Places the insertion point at a 1-based position, as given on the command line.
    func reveal(line: Int?, column: Int?) {
        guard let line, let editor, let text = editor.textView.textStorage?.mutableString else { return }
        editor.select(utf16Offset: TextPosition.utf16Offset(in: text, line: line, column: column))
    }

    private func updateStatus() {
        guard let editor, let text = editor.textView.textStorage?.mutableString else { return }
        let status = StatusText(text: text, utf16Offset: editor.textView.selectedRange().location, configuration: configuration)
        editor.statusBar.update(items: [status.position, status.indentation, status.lineEnding], lock: status.lock)
    }

    // MARK: Saving

    /// Written in place by `DocumentLoader` instead of NSDocument's write-then-rename, so
    /// links and permissions survive and git finds its file changed under the same path.
    override func writeSafely(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) throws {
        // NSDocument declares this nonisolated for asynchronous saving, which is not enabled here.
        try MainActor.assumeIsolated {
            guard let editor else { return }
            guard editor.adopt(savedText: try loader.save(editor.text, to: url, configuration: configuration)) else { return }
            // The adopted edit counts as a change when its undo group closes, which is
            // after the save has cleared the change count: clear it once more then.
            NotificationCenter.default.addObserver(
                self, selector: #selector(adoptedEditWasCounted), name: .NSUndoManagerDidCloseUndoGroup, object: undoManager
            )
        }
    }

    @objc private func adoptedEditWasCounted() {
        NotificationCenter.default.removeObserver(self, name: .NSUndoManagerDidCloseUndoGroup, object: undoManager)
        if !isClosed { updateChangeCount(.changeCleared) }
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        let saves = [#selector(save(_:)), #selector(saveAs(_:))]
        if let action = item.action, saves.contains(action), configuration.readOnly != nil { return false }
        // A waiting client waits for the file it named: Save As would move the document off it.
        if item.action == #selector(saveAs(_:)), mode == .wait { return false }
        return super.validateUserInterfaceItem(item)
    }

    // MARK: Wait mode (state machine: docs/ARCHITECTURE.md)

    private func bindWaitKeys() {
        let waiting = mode == .wait
        editor?.textView.onFinish = waiting ? { [unowned self] in finish() } : nil
        editor?.textView.onAbort = waiting ? { [unowned self] in abort() } : nil
    }

    /// Cmd+Return: save and close. A failed save is shown and leaves the document open.
    func finish() {
        guard configuration.readOnly == nil, let fileURL else { return close() }
        save(to: fileURL, ofType: Self.typeName, for: .saveOperation) { [self] error in
            guard error == nil else { return _ = presentError(error!) }
            // Saved, whatever the edit adopted from the save still has to tell the change count.
            updateChangeCount(.changeCleared)
            close()
        }
    }

    /// Esc: discard and close.
    func abort() {
        isAborted = true
        close()
    }

    /// Cmd+W. A waiting document never asks: unsaved changes are discarded and
    /// reported as aborted.
    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        if mode == .wait {
            discardsChanges = isDocumentEdited
            updateChangeCount(.changeCleared)
        }
        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }

    override func close() {
        // An ordinary document still counts as edited here after "Don't Save".
        let outcome = CloseOutcome(aborted: isAborted, hasUnsavedChanges: discardsChanges || isDocumentEdited)
        super.close()
        guard !isClosed else { return }
        isClosed = true
        events?.documentDidClose(id, outcome: outcome)
    }
}
