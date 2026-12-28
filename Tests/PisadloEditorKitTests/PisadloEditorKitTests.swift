import AppKit
import PisadloEditorKit
import Testing

@MainActor @Test func systemThemeUsesSemanticColors() {
    #expect(Theme.system.text == NSColor.textColor)
    #expect(Theme.system.background == NSColor.textBackgroundColor)
}
