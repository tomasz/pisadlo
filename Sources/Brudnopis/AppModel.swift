import PisadloAppCore
import PisadloCore
import PisadloEditorKit
import PisadloIPC
import PisadloWire
import SwiftUI

/// The composition root and the set of open documents (`DocumentPresenter`). One
/// shared instance: SwiftUI creates the `App` and the application delegate itself,
/// so nothing can be passed to their initializers.
@MainActor
@Observable
final class AppModel: DocumentPresenter {
    static let shared = AppModel()
    static let appName = "Brudnopis"

    private(set) var documents: [Document] = []
    private(set) var recentURLs: [URL] = []
    /// The CLI started the app, or it runs as a benchmark: no untitled window at launch.
    let opensUntitledAtLaunch: Bool

    @ObservationIgnored private let settingsStore = UserDefaultsSettingsStore()
    @ObservationIgnored private let loader: DocumentLoader
    @ObservationIgnored private lazy var coordinator = SessionCoordinator(presenter: self, activator: Activator())
    // Its own default socket, so both front ends can run side by side.
    @ObservationIgnored private let server = SocketServer(path: Wire.socketPath(fileName: Wire.brudnopisBundleIdentifier + ".sock"))
    @ObservationIgnored private let activates: Bool
    /// Windows can only be opened through SwiftUI's environment action, which exists
    /// once the `App` body has run; requests that arrive earlier wait here.
    @ObservationIgnored var openWindow: OpenWindowAction? {
        didSet {
            unopened.forEach { openWindow?(value: $0.rawValue) }
            unopened = []
        }
    }
    @ObservationIgnored private var unopened: [DocumentID] = []

    private init() {
        var activates = Benchmark.file == nil
        #if DEBUG
        if getenv("PISADLO_BACKGROUND") != nil { activates = false }
        #endif
        self.activates = activates
        loader = DocumentLoader(fileSystem: LocalFileSystem(), settingsStore: settingsStore)
        opensUntitledAtLaunch = Benchmark.file == nil
            && !UserDefaults.standard.bool(forKey: String(Wire.launchedByCLIArgument.dropFirst()))
    }

    /// Called before SwiftUI creates `NSApplication`, like the AppKit front end does.
    func listen() {
        do {
            try server.start(
                onRequest: { [coordinator] request, connection in coordinator.open(request, reply: connection) },
                onDisconnect: { [coordinator] connection in coordinator.clientDidDisconnect(connection) }
            )
        } catch {
            NSLog("brudnopis: not listening on %@: %@", server.path, String(describing: error))
        }
        #if DEBUG
        server.onAutomation = { [unowned self] fields in
            Automation.run(fields, documentCount: documents.count) { url in
                document(at: url).map { document in
                    let status = document.status
                    var automated = Automation.Document(
                        editor: document.editor, isEdited: document.isEdited, mode: "\(document.mode)",
                        status: [status.lock, status.position, status.indentation, status.lineEnding]
                            .compactMap(\.self).joined(separator: "     ")
                    )
                    automated.unbuiltMenuItems = ["cmd+s": document.save, "cmd+shift+s": document.saveAs]
                    return automated
                }
            }
        }
        #endif
    }

    func didFinishLaunching() {
        if let file = Benchmark.file {
            open(file.isEmpty ? nil : URL(fileURLWithPath: file))
            Benchmark.reportFirstWindow()
        } else if activates {
            // Off the launch path, like the AppKit front end's Open Recent.
            DispatchQueue.main.async { self.recentURLs = NSDocumentController.shared.recentDocumentURLs }
        }
    }

    func willTerminate() {
        coordinator.applicationWillTerminate()
        server.stop()
    }

    // MARK: DocumentPresenter

    @discardableResult
    func present(_ presentation: DocumentPresentation) -> DocumentID {
        defer { if activates { NSApp.activate() } }
        if let url = presentation.fileURL, let open = document(at: url) {
            // A wait request for an ordinary document. With unsaved changes it stays
            // ordinary, so that nothing typed under ordinary rules is discarded without
            // the dialog. Without, it is opened afresh: the file may have changed since.
            guard presentation.mode == .wait, open.mode == .normal, !open.hasUnsavedChanges else {
                show(open.id)
                open.reveal(line: presentation.line, column: presentation.column)
                return open.id
            }
            open.close()
        }
        do {
            let document = try add(presentation)
            document.reveal(line: presentation.line, column: presentation.column)
            show(document.id)
            // Not for wait documents: nobody reopens COMMIT_EDITMSG from Open Recent.
            if presentation.mode == .normal, let url = presentation.fileURL { noteRecent(url) }
        } catch {
            coordinator.documentDidClose(presentation.id, outcome: .aborted)
            // After returning, so that the reply to the CLI is not held up by the alert.
            if activates { RunLoop.main.perform { MainActor.assumeIsolated { _ = NSApp.presentError(error) } } }
        }
        return presentation.id
    }

    func setMode(_ mode: DocumentMode, for id: DocumentID) {
        document(id)?.mode = mode
    }

    // MARK: The front end's own ways of opening and closing

    /// Finder, Open…, Open Recent, the benchmark; `nil` is a new untitled document.
    @discardableResult
    func open(_ url: URL?) -> DocumentID {
        present(DocumentPresentation(id: coordinator.makeDocumentID(), fileURL: url))
    }

    /// An untitled document for a window SwiftUI opened itself (launch, New Window).
    func makeUntitled() -> DocumentID {
        let id = coordinator.makeDocumentID()
        do {
            try add(DocumentPresentation(id: id, fileURL: nil))
        } catch {
            NSLog("brudnopis: no untitled document: %@", String(describing: error))
        }
        return id
    }

    @discardableResult
    private func add(_ presentation: DocumentPresentation) throws -> Document {
        let document = try Document(presentation, loader: loader)
        document.onClose = { [unowned self, unowned document] in
            guard documents.contains(where: { $0 === document }) else { return }
            let (id, outcome) = (document.id, document.closeOutcome)
            documents.removeAll { $0 === document }
            unopened.removeAll { $0 == id }
            coordinator.documentDidClose(id, outcome: outcome)
        }
        documents.append(document)
        return document
    }

    func document(_ id: DocumentID?) -> Document? {
        documents.first { $0.id == id }
    }

    private func document(at url: URL) -> Document? {
        let path = url.standardizedFileURL.path
        return documents.first { $0.fileURL?.standardizedFileURL.path == path }
    }

    private func show(_ id: DocumentID) {
        if let openWindow { openWindow(value: id.rawValue) } else { unopened.append(id) }
    }

    // MARK: Open Recent (the list itself is AppKit's; SwiftUI has none outside DocumentGroup)

    func noteRecent(_ url: URL) {
        guard activates else { return }
        DispatchQueue.main.async {
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            self.recentURLs = NSDocumentController.shared.recentDocumentURLs
        }
    }

    func clearRecents() {
        NSDocumentController.shared.clearRecentDocuments(nil)
        recentURLs = []
    }

    // MARK: Zoom

    /// One size for every window, remembered. `steps` 0 returns to the default size.
    func zoom(by steps: Int) {
        settingsStore.setFontSize(steps == 0 ? nil : settingsStore.load().fontSize(zoomedBy: steps))
        let size = settingsStore.load().fontSize
        documents.forEach { $0.editor.fontSize = size }
    }

    /// What a quit has to ask about. Waiting documents are discarded without asking.
    var unsavedDocuments: [Document] {
        documents.filter { $0.mode == .normal && $0.isEdited }
    }
}

extension ClientConnection: RequestReplying {}
extension Activator: AppActivating {}
