import AppKit
import PisadloAppCore
import SwiftUI

@main
enum Main {
    @MainActor
    static func main() {
        // Listening comes first, as in the AppKit front end: a CLI that launched the
        // app can connect while SwiftUI is still creating NSApplication.
        AppModel.shared.listen()
        BrudnopisApp.main()
    }
}

/// One window per document, keyed by the document's id; native window tabbing comes
/// with `WindowGroup`. Why not `DocumentGroup`: docs/ARCHITECTURE.md, "Brudnopis, the SwiftUI front end".
struct BrudnopisApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow
    private let model = AppModel.shared

    var body: some Scene {
        // The only place the action can be read outside a window.
        let _ = model.openWindow = openWindow
        WindowGroup(for: Int.self) { $id in
            let _ = model.note("content\(id ?? -1)")
            if let id {
                if let document = model.document(DocumentID(id)) { DocumentWindow(document: document) }
            } else {
                // A window SwiftUI opened itself (launch, New Window) becomes an untitled
                // document. Not `defaultValue:`, which SwiftUI also calls without opening one.
                Color.clear.onAppear { id = model.makeUntitled().rawValue }
            }
        }
        .defaultSize(width: 720, height: 600)
        // Files from Finder go to the application delegate; without this SwiftUI
        // also opens an empty window for each such event.
        .handlesExternalEvents(matching: [])
        .defaultLaunchBehavior(model.opensUntitledAtLaunch ? .automatic : .suppressed)
        // Ids mean nothing to the next launch.
        .restorationBehavior(.disabled)
        .commands { MenuCommands(model: model) }
    }
}

/// What SwiftUI has no scene or modifier for: files from Finder, and quitting.
@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) { AppModel.shared.note("willFinish") }
    func applicationDidFinishLaunching(_ notification: Notification) { AppModel.shared.note("didFinish") }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { AppModel.shared.open($0) }
    }

    /// SwiftUI quits without asking. One question for all ordinary documents with unsaved
    /// changes; waiting documents are discarded without asking, as when they are closed.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let unsaved = AppModel.shared.unsavedDocuments
        guard let window = unsaved.first?.editor.window else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = unsaved.count == 1
            ? "Do you want to discard the changes made to “\(unsaved[0].title)”?"
            : "You have \(unsaved.count) documents with unsaved changes. Do you want to discard them?"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { NSApp.reply(toApplicationShouldTerminate: $0 == .alertSecondButtonReturn) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.willTerminate()
    }
}
