import AppKit
import PisadloAppCore

/// The set of open documents. Files arrive here two ways: from the CLI through
/// `present`, and from AppKit (Finder, Open panel, Open Recent, New) through the
/// `make…Document` factories; both build the same `TextDocument`.
final class DocumentController: NSDocumentController, DocumentPresenter {
    /// Set once by the composition root; the coordinator in turn holds this presenter.
    weak var session: SessionCoordinator?
    private let loader: DocumentLoader
    private let activates: Bool

    /// - Parameter activates: `false` keeps the app in the background (benchmarks, automation).
    init(loader: DocumentLoader, activates: Bool) {
        self.loader = loader
        self.activates = activates
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    // MARK: DocumentPresenter

    @discardableResult
    func present(_ presentation: DocumentPresentation) -> DocumentID {
        defer { if activates { NSApp.activate() } }
        if let url = presentation.fileURL, let open = document(for: url) as? TextDocument {
            // A wait request for an ordinary document. With unsaved changes it stays
            // ordinary, so that nothing typed under ordinary rules is discarded without
            // the sheet. Without, it is opened afresh: the file may have changed since.
            guard presentation.mode == .wait, open.mode == .normal, !open.isDocumentEdited else {
                open.showWindows()
                open.editor?.reveal(line: presentation.line, column: presentation.column)
                return open.id
            }
            open.close()
        }
        do {
            let document = try TextDocument(presentation, loader: loader, events: session)
            addDocument(document)
            document.makeWindowControllers()
            document.editor?.reveal(line: presentation.line, column: presentation.column)
            document.showWindows()
            // Not for wait documents: nobody reopens COMMIT_EDITMSG from Open Recent.
            if activates, presentation.mode == .normal, let url = presentation.fileURL {
                DispatchQueue.main.async { self.noteNewRecentDocumentURL(url) }
            }
        } catch {
            session?.documentDidClose(presentation.id, outcome: .aborted)
            // Shown after returning, from the run loop rather than the main queue: a modal
            // alert here would hold up the reply to the CLI and every later request.
            if activates { RunLoop.main.perform { MainActor.assumeIsolated { _ = self.presentError(error) } } }
        }
        return presentation.id
    }

    func setMode(_ mode: DocumentMode, for id: DocumentID) {
        textDocuments.first { $0.id == id }?.mode = mode
    }

    var textDocuments: [TextDocument] { documents.compactMap { $0 as? TextDocument } }

    // MARK: AppKit's own ways of opening

    override var defaultType: String? { TextDocument.typeName }

    override func typeForContents(of url: URL) throws -> String { TextDocument.typeName }

    override func documentClass(forType typeName: String) -> AnyClass? { TextDocument.self }

    override func makeUntitledDocument(ofType typeName: String) throws -> NSDocument {
        try TextDocument(DocumentPresentation(id: newID(), fileURL: nil), loader: loader, events: session)
    }

    override func makeDocument(withContentsOf url: URL, ofType typeName: String) throws -> NSDocument {
        try TextDocument(DocumentPresentation(id: newID(), fileURL: url), loader: loader, events: session)
    }

    private func newID() -> DocumentID { session?.makeDocumentID() ?? DocumentID(0) }

    // MARK: Quitting

    private struct QuitReview {
        var waiting: [TextDocument]
        var delegate: NSObject?
        var selector: Selector?
        var contextInfo: UnsafeMutableRawPointer?
    }

    private var quitReview: QuitReview?

    /// Quitting reviews the ordinary documents only. Waiting ones are off the list
    /// while the review runs, so they raise no sheet and are not closed before the
    /// quit is certain: when it is, `applicationWillTerminate` reports them aborted;
    /// when the user cancels, they are still there with their text.
    override func reviewUnsavedDocuments(
        withAlertTitle title: String?, cancellable: Bool, delegate: Any?,
        didReviewAllSelector: Selector?, contextInfo: UnsafeMutableRawPointer?
    ) {
        let waiting = textDocuments.filter { $0.mode == .wait }
        waiting.forEach(removeDocument)
        quitReview = QuitReview(
            waiting: waiting, delegate: delegate as? NSObject, selector: didReviewAllSelector, contextInfo: contextInfo
        )
        super.reviewUnsavedDocuments(
            withAlertTitle: title, cancellable: cancellable, delegate: self,
            didReviewAllSelector: #selector(documentController(_:didReviewAll:contextInfo:)), contextInfo: nil
        )
    }

    @objc private func documentController(
        _ controller: NSDocumentController, didReviewAll: Bool, contextInfo: UnsafeMutableRawPointer?
    ) {
        guard let review = quitReview else { return }
        quitReview = nil
        review.waiting.filter { !$0.isClosed }.forEach(addDocument)
        // Passed on to whoever asked (NSApplication), as AppKit would have called it.
        guard let delegate = review.delegate, let selector = review.selector else { return }
        typealias Callback = @convention(c) (NSObject, Selector, NSDocumentController, Bool, UnsafeMutableRawPointer?) -> Void
        unsafeBitCast(delegate.method(for: selector), to: Callback.self)(delegate, selector, self, didReviewAll, review.contextInfo)
    }
}
