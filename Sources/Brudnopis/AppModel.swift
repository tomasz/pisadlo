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

    private(set) var documents: [Document] = []
    /// The CLI started the app and its request follows: no untitled window at launch.
    let opensUntitledAtLaunch: Bool

    @ObservationIgnored private let settingsStore = UserDefaultsSettingsStore()
    @ObservationIgnored private let loader: DocumentLoader
    @ObservationIgnored private lazy var coordinator = SessionCoordinator(presenter: self, activator: Activator())
    // Its own default socket, so both front ends can run side by side.
    @ObservationIgnored private let server = SocketServer(path: Wire.socketPath(bundleIdentifier: Wire.brudnopisBundleIdentifier))
    @ObservationIgnored private let activates: Bool
    /// Windows can only be opened through SwiftUI's environment action, which exists
    /// once the `App` body has run; requests that arrive earlier wait here.
    @ObservationIgnored var openWindow: OpenWindowAction? {
        didSet {
            note("body(\(unopened.map(\.rawValue)))")
            unopened.forEach { openWindow?(value: $0.rawValue) }
            unopened = []
        }
    }
    @ObservationIgnored private var unopened: [DocumentID] = []

    private init() {
        var activates = true
        #if DEBUG
        if getenv("PISADLO_BACKGROUND") != nil { activates = false }
        #endif
        self.activates = activates
        loader = DocumentLoader(fileSystem: LocalFileSystem(), settingsStore: settingsStore)
        opensUntitledAtLaunch = !UserDefaults.standard.bool(forKey: String(Wire.launchedByCLIArgument.dropFirst()))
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
            if fields.first == "trace" { return "ok trace=\(Wire.percentEncode(trace + "| documents \(documents.count) without window \(documents.filter { $0.editor.window == nil }.map(\.id.rawValue)) windows \(NSApp.windows.count)"))" }
            return Automation.run(fields, documentCount: documents.count) { url in
                document(at: url).map { document in
                    var automated = Automation.Document(
                        editor: document.editor, isEdited: document.isEdited, mode: "\(document.mode)", saveAs: { document.write(to: $0) }
                    )
                    automated.unbuiltMenuItems = ["cmd+s": document.save, "cmd+shift+s": document.saveAs]
                    return automated
                }
            }
        }
        #endif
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
                open.editor.reveal(line: presentation.line, column: presentation.column)
                return open.id
            }
            open.close()
        }
        do {
            let document = try add(presentation)
            document.editor.reveal(line: presentation.line, column: presentation.column)
            show(document.id)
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

    /// Finder, Open….
    func open(_ url: URL) {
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

    /// Experiment, not to be merged.
    @ObservationIgnored private(set) var trace = ""
    private static let start = DispatchTime.now().uptimeNanoseconds
    func note(_ event: String) {
        let start = Self.start // before now: the first call sets it
        trace += "\((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000):\(event) "
    }

    private func show(_ id: DocumentID) {
        note("show\(id.rawValue)\(openWindow == nil ? "early" : "")")
        if let openWindow { openWindow(value: id.rawValue) } else { unopened.append(id) }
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
