import PisadloEditorKit
import SwiftUI

/// The content of one document window: the shared editor.
struct DocumentWindow: View {
    let document: Document

    var body: some View {
        Editor(document: document)
            .navigationTitle(document.title)
        .focusedSceneValue(\.document, document)
        // Ordinary documents ask before closing with unsaved changes; waiting ones never do.
        // No Save button: the window closes after any action, also when the save failed.
        .dismissalConfirmationDialog(
            "Do you want to discard the changes made to “\(document.title)”?",
            shouldPresent: document.mode == .normal && document.isEdited
        ) {
            Button("Discard Changes", role: .destructive) {}
        }
    }
}

/// `EditorView` as SwiftUI sees it. The document made the view; this only hands it over.
private struct Editor: NSViewRepresentable {
    let document: Document

    func makeNSView(context: Context) -> EditorView { document.editor }
    func updateNSView(_ editor: EditorView, context: Context) {}
}

extension FocusedValues {
    /// The document of the window the menu commands act on.
    @Entry var document: Document?
}
