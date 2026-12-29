import AppKit
import SwiftUI

/// What the standard SwiftUI menus lack: Open, Open Recent, Save and zoom. The rest
/// (App, Edit, Window, Help, New Window, Close) is SwiftUI's own; Find comes with
/// `TextEditingCommands` and reaches the text view through the responder chain.
struct MenuCommands: Commands {
    let model: AppModel
    @FocusedValue(\.document) private var document

    var body: some Commands {
        TextEditingCommands()

        CommandGroup(after: .newItem) {
            Button("Open…", action: open).keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(model.recentURLs, id: \.self) { url in
                    Button(url.lastPathComponent) { model.open(url) }.help(url.path)
                }
                Divider()
                Button("Clear Menu") { model.clearRecents() }
            }
        }

        CommandGroup(replacing: .saveItem) {
            let writable = document.map { $0.configuration.readOnly == nil } ?? false
            Button("Save") { document?.save() }.keyboardShortcut("s").disabled(!writable)
            Button("Save As…") { document?.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!writable || document?.mode == .wait)
        }

        CommandGroup(before: .toolbar) {
            Button("Zoom In") { model.zoom(by: 1) }.keyboardShortcut("+")
            Button("Zoom Out") { model.zoom(by: -1) }.keyboardShortcut("-")
            Button("Actual Size") { model.zoom(by: 0) }.keyboardShortcut("0")
            Divider()
        }
    }

    /// The system's open panel. `fileImporter` needs a window to attach to, and
    /// Open must work with none.
    private func open() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { model.open($0) }
    }
}
