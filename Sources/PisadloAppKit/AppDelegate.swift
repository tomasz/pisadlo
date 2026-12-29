import AppKit
import PisadloAppCore
import PisadloCore
import PisadloEditorKit
import PisadloIPC
import PisadloWire

/// The composition root: builds the adapters and use cases and connects them.
/// Launch sequence: docs/ARCHITECTURE.md.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore = UserDefaultsSettingsStore()
    private let documents: DocumentController
    private let coordinator: SessionCoordinator
    private let server = SocketServer()
    private let benchmarkFile = Benchmark.file
    /// The CLI started us and its request follows: no untitled window at launch.
    private var expectsRequest = UserDefaults.standard.bool(forKey: String(Wire.launchedByCLIArgument.dropFirst()))

    override init() {
        var activates = benchmarkFile == nil
        #if DEBUG
        if getenv("PISADLO_BACKGROUND") != nil { activates = false }
        #endif
        // Created before anything asks for `NSDocumentController.shared`, which makes it the shared one.
        documents = DocumentController(
            loader: DocumentLoader(fileSystem: LocalFileSystem(), settingsStore: settingsStore), activates: activates
        )
        coordinator = SessionCoordinator(presenter: documents, activator: Activator())
        documents.session = coordinator
        super.init()
    }

    /// Called before `NSApplication` exists, so that a CLI that started the app can
    /// connect as early as possible; requests are handled once the run loop runs.
    func listen() {
        do {
            try server.start(
                onRequest: { [coordinator] request, connection in coordinator.open(request, reply: connection) },
                onDisconnect: { [coordinator] connection in coordinator.clientDidDisconnect(connection) }
            )
        } catch {
            // Another instance owns the socket; this one still serves Finder and the Dock.
            NSLog("pisadlo: not listening on %@: %@", server.path, String(describing: error))
        }
        #if DEBUG
        server.onAutomation = { [documents] fields in
            Automation.run(fields, documentCount: documents.documents.count) { url in
                guard let document = documents.document(for: url) as? TextDocument, let editor = document.editor else { return nil }
                return .init(editor: editor, isEdited: document.isDocumentEdited, mode: "\(document.mode)") { url in
                    document.save(to: url, ofType: TextDocument.typeName, for: .saveAsOperation) { _ in }
                }
            }
        }
        #endif
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The menu costs about 5 ms and nobody can use it before the first window is up:
        // build it the first time the run loop has nothing else to do.
        let whenIdle = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            MainActor.assumeIsolated { NSApp.mainMenu = MainMenu.make() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), whenIdle, .commonModes)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let benchmarkFile else { return }
        documents.present(DocumentPresentation(
            id: coordinator.makeDocumentID(), fileURL: benchmarkFile.isEmpty ? nil : URL(fileURLWithPath: benchmarkFile)
        ))
        Benchmark.reportFirstWindow()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        defer { expectsRequest = false }
        return !expectsRequest && benchmarkFile == nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.applicationWillTerminate()
        server.stop()
    }

    /// View ▸ Zoom In / Zoom Out / Actual Size (tag +1 / −1 / 0): one size for every window, remembered.
    @objc func zoomText(_ sender: NSMenuItem) {
        settingsStore.setFontSize(sender.tag == 0 ? nil : settingsStore.load().fontSize(zoomedBy: sender.tag))
        let size = settingsStore.load().fontSize
        documents.textDocuments.forEach { $0.editor?.fontSize = size }
    }
}

extension ClientConnection: RequestReplying {}
extension Activator: AppActivating {}
