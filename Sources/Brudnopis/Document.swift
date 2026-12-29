import AppKit
import Observation
import PisadloAppCore
import PisadloCore
import PisadloEditorKit
import PisadloWire

/// One open file: what `NSDocument` is to the AppKit front end, as far as this
/// one needs it. It owns the editor view, so the text and its place survive
/// whatever SwiftUI does with the window's view tree. Loading and saving are
/// `DocumentLoader`'s; the wait-mode rules are at the bottom.
@MainActor
@Observable
final class Document {
    let id: DocumentID
    let editor: EditorView
    private(set) var fileURL: URL? { didSet { syncWindow() } }
    private(set) var isEdited = false { didSet { syncWindow() } }
    var mode: DocumentMode { didSet { bindWaitKeys(); syncWindow() } }

    @ObservationIgnored private let loader: DocumentLoader
    /// The text as loaded or last saved.
    @ObservationIgnored private var savedText: String
    @ObservationIgnored private var isAborted = false
    @ObservationIgnored private var closeQuestion: CloseQuestion?
    @ObservationIgnored private var closeObserver: (any NSObjectProtocol)?
    /// The window is gone. Set by the owner of the documents.
    @ObservationIgnored var onClose: (() -> Void)?

    init(_ presentation: DocumentPresentation, loader: DocumentLoader) throws {
        let loaded = try loader.load(presentation.fileURL, viewOnly: presentation.viewOnly)
        id = presentation.id
        fileURL = presentation.fileURL
        mode = presentation.mode
        self.loader = loader
        savedText = loaded.text
        editor = EditorView(text: loaded.text, configuration: loaded.configuration)
        // Weak: SwiftUI may keep the view a moment longer than the app keeps the document.
        editor.onTextChange = { [weak self] in if self?.isEdited == false { self?.isEdited = true } }
        editor.onMoveToWindow = { [weak self] in self?.didMoveToWindow() }
        bindWaitKeys()
    }

    var configuration: EditorConfiguration { editor.configuration }
    var title: String { fileURL?.lastPathComponent ?? "Untitled" }

    private func didMoveToWindow() {
        closeObserver.map(NotificationCenter.default.removeObserver)
        closeObserver = nil
        guard let window = editor.window else { return }
        syncWindow()
        if getenv("PISADLO_VARIANT").map({ String(cString: $0) }) == "delegate" {
            closeQuestion = CloseQuestion(document: self, next: window.delegate)
            window.delegate = closeQuestion
        }
        // The window's own word that it closes. `onDisappear` is about the view, which
        // also goes away when its window is merely hidden.
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: nil
        ) { [weak self] _ in MainActor.assumeIsolated { self?.onClose?() } }
    }

    /// The window state SwiftUI has no modifier for: the "Edited" dot and the proxy icon.
    private func syncWindow() {
        editor.window?.isDocumentEdited = isEdited
        editor.window?.representedURL = fileURL
        if getenv("PISADLO_VARIANT").map({ String(cString: $0) }) == "flush" { editor.window?.contentView?.layoutSubtreeIfNeeded() }
    }

    // MARK: Saving

    /// Cmd+S. An untitled document asks where to go first.
    func save() {
        guard configuration.readOnly == nil else { return }
        if fileURL == nil { saveAs() } else { write() }
    }

    /// Not for a waiting document: its client waits for the file it named.
    func saveAs() {
        guard configuration.readOnly == nil, mode == .normal, let window = editor.window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = title
        panel.directoryURL = fileURL?.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            write(to: url)
        }
    }

    /// Saves in place through `DocumentLoader`, or as `newURL`. A failure is shown and reported as `false`.
    @discardableResult
    func write(to newURL: URL? = nil) -> Bool {
        guard let url = newURL ?? fileURL else { return false }
        let saved = newURL.map { loader.configuration(configuration, for: editor.text, movedTo: $0) } ?? configuration
        do {
            savedText = try loader.save(editor.text, to: url, configuration: saved)
            editor.adopt(savedText: savedText)
            editor.configuration = saved
            fileURL = url
            isEdited = false
            return true
        } catch {
            if let window = editor.window {
                NSApp.presentError(error, modalFor: window, delegate: nil, didPresent: nil, contextInfo: nil)
            }
            return false
        }
    }

    // MARK: Wait mode (state machine: docs/ARCHITECTURE.md)

    private func bindWaitKeys() {
        let waiting = mode == .wait
        editor.textView.onFinish = waiting ? { [weak self] in self?.finish() } : nil
        editor.textView.onAbort = waiting ? { [weak self] in self?.abort() } : nil
    }

    /// Cmd+Return: save and close. A failed save is shown and leaves the document open.
    func finish() {
        if configuration.readOnly == nil, fileURL != nil, !write() { return }
        close()
    }

    /// Esc: discard and close.
    func abort() {
        isAborted = true
        close()
    }

    /// Past the unsaved-changes dialog: whoever calls this has decided. A document
    /// whose window is not up yet has only its owner to tell.
    func close() {
        editor.window?.close()
        onClose?()
    }

    /// Unlike `isEdited` (the dot, the question before closing), false again once
    /// every change is undone. Compared literally, and only when asked: not while typing.
    var hasUnsavedChanges: Bool {
        isEdited && !(editor.text as NSString).isEqual(to: savedText)
    }

    /// What a waiting client is told once the window is gone. Cmd+W on a waiting
    /// document closes without asking, and unsaved changes then mean "aborted".
    var closeOutcome: CloseOutcome {
        CloseOutcome(aborted: isAborted, hasUnsavedChanges: hasUnsavedChanges)
    }
}

/// Experiment: the window's delegate, in front of SwiftUI's own.
private final class CloseQuestion: NSObject, NSWindowDelegate {
    private weak var document: Document?
    nonisolated(unsafe) private weak var next: (any NSWindowDelegate)?

    init(document: Document, next: (any NSWindowDelegate)?) {
        self.document = document
        self.next = next
    }

    func windowShouldClose(_ window: NSWindow) -> Bool {
        guard let document, document.mode == .normal, document.isEdited else { return next?.windowShouldClose?(window) ?? true }
        let alert = NSAlert()
        alert.messageText = "Do you want to discard the changes made to “\(document.title)”?"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { if $0 == .alertSecondButtonReturn { document.close() } }
        return false
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || next?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? { next }
}
