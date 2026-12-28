import Foundation
import PisadloCore
import PisadloWire

/// Identifies one open document across the use-case layer and a front end.
public struct DocumentID: Hashable, Sendable {
    public var rawValue: Int

    public init(_ rawValue: Int) {
        self.rawValue = rawValue
    }
}

/// How a document's close/save keys behave.
public enum DocumentMode: Equatable, Sendable {
    /// Ordinary macOS document rules (native unsaved-changes sheet).
    case normal
    /// Opened by `pisadlo --wait`: Cmd+Return saves and closes, Esc and Cmd+W on
    /// unsaved changes discard without asking. See the state machine in docs/ARCHITECTURE.md.
    case wait
}

/// A request to show one document.
public struct DocumentPresentation: Equatable, Sendable {
    /// The id the document gets if the front end has to open a new one.
    public var id: DocumentID
    /// `nil` for an untitled document. The file need not exist yet; it is created on save.
    public var fileURL: URL?
    public var mode: DocumentMode
    /// `--view`. `DocumentLoader` may find further reasons (unwritable, too large, binary).
    public var viewOnly: Bool
    /// 1-based position to place the insertion point at, if any (`TextPosition.utf16Offset`).
    public var line: Int?
    public var column: Int?

    public init(
        id: DocumentID,
        fileURL: URL?,
        mode: DocumentMode = .normal,
        viewOnly: Bool = false,
        line: Int? = nil,
        column: Int? = nil
    ) {
        self.id = id
        self.fileURL = fileURL
        self.mode = mode
        self.viewOnly = viewOnly
        self.line = line
        self.column = column
    }
}

/// Port implemented by a front end: how the use-case layer drives the UI.
///
/// The front end owns the set of open documents (it also opens files on its
/// own: Finder, drag and drop, Open Recent) and gives every document a
/// `DocumentID` from `SessionCoordinator.makeDocumentID()`. It loads and saves
/// through `DocumentLoader`.
@MainActor
public protocol DocumentPresenter: AnyObject {
    /// Shows the document and brings the app forward.
    ///
    /// If the file is already open, that document comes forward, moves to the
    /// requested position, and its existing id is returned; its mode does not change.
    /// The exception is a `.wait` request for an ordinary document without unsaved
    /// changes: that one is closed and the file opened afresh, because it may have
    /// changed on disk since (git rewrites its files). Otherwise a document is
    /// opened under `presentation.id`, which is returned. A file that cannot be
    /// opened is reported like any other close: `documentDidClose(id, .aborted)`.
    @discardableResult
    func present(_ presentation: DocumentPresentation) -> DocumentID
    /// The waiting client went away: the document stays open under ordinary rules.
    func setMode(_ mode: DocumentMode, for id: DocumentID)
}

/// Port implemented by the use-case layer: how a front end reports what happened
/// to its documents.
@MainActor
public protocol DocumentEvents: AnyObject {
    /// The window is gone. `outcome` is `CloseOutcome(aborted:hasUnsavedChanges:)`, or
    /// `.aborted` when the file could not be opened. Reporting documents nobody waits for is harmless.
    func documentDidClose(_ id: DocumentID, outcome: CloseOutcome)
    /// The app is quitting; every still-waiting client is told `.aborted`.
    func applicationWillTerminate()
}

extension CloseOutcome {
    /// What a close is reported as, the same rule in both front ends: `aborted`
    /// after Esc, and whenever unsaved changes went with the window (Cmd+W on a
    /// waiting document, "Don't Save" on an ordinary one).
    public init(aborted: Bool, hasUnsavedChanges: Bool) {
        self = aborted || hasUnsavedChanges ? .aborted : .finished
    }
}

/// Port implemented by the IPC adapter: the reply channel of one CLI connection.
@MainActor
public protocol RequestReplying: AnyObject {
    func send(_ message: ServerMessage)
    /// Closes the connection. After a wait request's last `closed` message, or at once otherwise.
    func finish()
}

/// Port implemented by a front end: returning focus to the terminal after a wait
/// request completes (BBEdit's "resume").
@MainActor
public protocol AppActivating: AnyObject {
    /// Process id of the frontmost application, unless that is this app.
    func frontmostApplication() -> Int32?
    func activate(processID: Int32)
}
