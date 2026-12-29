import Foundation
import PisadloCore
import PisadloWire

/// Turns open requests into presented documents and keeps the books for
/// `--wait`: which client waits for which documents, and what to tell it when
/// they close. State machine: docs/ARCHITECTURE.md.
@MainActor
public final class SessionCoordinator {
    private struct WaitRequest {
        let reply: any RequestReplying
        /// Open documents of the request → their indexes in the request's file list
        /// (several when the same file was named more than once).
        var remaining: [DocumentID: [Int]]
        /// The application to return to when the request completes.
        let previousApplication: Int32?
    }

    private let presenter: any DocumentPresenter
    private let activator: any AppActivating
    private var waitRequests: [WaitRequest] = []
    private var lastID = 0

    public init(presenter: any DocumentPresenter, activator: any AppActivating) {
        self.presenter = presenter
        self.activator = activator
    }

    /// The single source of document ids, also for documents the front end opens on its own.
    public func makeDocumentID() -> DocumentID {
        lastID += 1
        return DocumentID(lastID)
    }

    /// Handles one request from the CLI. `reply` is told `.accepted` at once and,
    /// for a wait request, `.closed` per file as the documents close.
    public func open(_ request: OpenRequest, reply: any RequestReplying) {
        guard !request.files.isEmpty else {
            presenter.present(DocumentPresentation(id: makeDocumentID(), fileURL: nil))
            reply.send(.accepted)
            reply.finish()
            return
        }
        // Asked before presenting, which makes this app frontmost.
        let previousApplication = request.wait ? activator.frontmostApplication() : nil
        reply.send(.accepted)

        let presentations = request.files.map { file in
            DocumentPresentation(
                id: makeDocumentID(),
                fileURL: URL(fileURLWithPath: file.path).standardizedFileURL,
                mode: request.wait ? .wait : .normal,
                viewOnly: request.readOnly,
                line: file.line,
                column: file.column
            )
        }
        guard request.wait else {
            presentations.forEach { presenter.present($0) }
            reply.finish()
            return
        }

        // Registered before presenting, so that a document the presenter closes
        // at once (unreadable file) is still reported to the client.
        var remaining: [DocumentID: [Int]] = [:]
        for (index, presentation) in presentations.enumerated() { remaining[presentation.id] = [index] }
        waitRequests.append(WaitRequest(reply: reply, remaining: remaining, previousApplication: previousApplication))

        for (index, presentation) in presentations.enumerated() {
            let actual = presenter.present(presentation)
            // The file was already open under another id: wait for that document instead.
            guard actual != presentation.id,
                  let position = waitRequests.firstIndex(where: { $0.reply === reply }),
                  waitRequests[position].remaining.removeValue(forKey: presentation.id) != nil
            else { continue }
            waitRequests[position].remaining[actual, default: []].append(index)
        }
    }

    /// The client's connection dropped (Ctrl-C, killed): nobody is left to
    /// tell, and its documents go back to ordinary rules unless another client
    /// waits for them too.
    public func clientDidDisconnect(_ reply: any RequestReplying) {
        guard let position = waitRequests.firstIndex(where: { $0.reply === reply }) else { return }
        let request = waitRequests.remove(at: position)
        for id in request.remaining.keys.sorted(by: { $0.rawValue < $1.rawValue })
        where !waitRequests.contains(where: { $0.remaining[id] != nil }) {
            presenter.setMode(.normal, for: id)
        }
    }

    /// A front end reports that the window is gone. `outcome` is
    /// `CloseOutcome(aborted:hasUnsavedChanges:)`, or `.aborted` when the file could
    /// not be opened. Reporting documents nobody waits for is harmless.
    public func documentDidClose(_ id: DocumentID, outcome: CloseOutcome) {
        var completed: [WaitRequest] = []
        waitRequests.removeAll { request in
            guard let indexes = request.remaining[id] else { return false }
            indexes.forEach { request.reply.send(.closed(index: $0, outcome: outcome)) }
            guard request.remaining.count == 1 else { return false }
            completed.append(request)
            return true
        }
        for index in waitRequests.indices { waitRequests[index].remaining[id] = nil }
        for request in completed {
            request.reply.finish()
            if let application = request.previousApplication { activator.activate(processID: application) }
        }
    }

    /// The app is quitting; every still-waiting client is told `.aborted`.
    public func applicationWillTerminate() {
        for request in waitRequests {
            for index in request.remaining.values.joined().sorted() {
                request.reply.send(.closed(index: index, outcome: .aborted))
            }
            request.reply.finish()
        }
        waitRequests = []
    }
}
