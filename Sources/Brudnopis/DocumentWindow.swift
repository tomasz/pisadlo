import PisadloEditorKit
import SwiftUI

/// The content of one document window: the shared editor over a status bar.
struct DocumentWindow: View {
    let document: Document

    var body: some View {
        VStack(spacing: 0) {
            Editor(document: document)
            if document.showsStatusBar { StatusBar(document: document) }
        }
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

/// The slim bar under the text, in SwiftUI: a lock and the reason when the document
/// is read-only on the left; position, indentation and line endings on the right.
private struct StatusBar: View {
    let document: Document
    private let theme = Theme.system

    var body: some View {
        let status = document.status
        HStack(spacing: 16) {
            if let lock = status.lock { Label(lock, systemImage: "lock.fill") }
            Spacer()
            Text(status.position)
            Text(status.indentation)
            Text(status.lineEnding)
        }
        .font(.system(size: NSFont.smallSystemFontSize).monospacedDigit())
        .foregroundStyle(Color(nsColor: theme.secondaryText))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: StatusBarView.height)
        .background(Color(nsColor: theme.background))
        .overlay(alignment: .top) { Color(nsColor: theme.guide).frame(height: 1) }
    }
}

extension FocusedValues {
    /// The document of the window the menu commands act on.
    @Entry var document: Document?
}
