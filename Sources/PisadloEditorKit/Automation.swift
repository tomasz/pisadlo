#if DEBUG
import AppKit
import PisadloWire

/// The end-to-end automation hook, compiled into DEBUG builds only. It stands in
/// for the keyboard: commands arrive over the app's socket and call what the key
/// would call. Protocol and command list: docs/ARCHITECTURE.md, "Automation hook".
@MainActor
public enum Automation {
    /// What the hook needs to know about one open document; each front end keeps
    /// its documents in its own way.
    public struct Document {
        public var editor: EditorView
        public var isEdited: Bool
        public var mode: String
        /// What the front end does with the location chosen in the Save As panel, which runs
        /// in another process where the hook cannot press its button.
        public var saveAs: (URL) -> Void
        /// What a menu command does, by chord, for commands whose menu items SwiftUI
        /// builds only for a key window; an inactive app (how tests run it) has none.
        public var unbuiltMenuItems: [String: () -> Void] = [:]

        public init(editor: EditorView, isEdited: Bool, mode: String, saveAs: @escaping (URL) -> Void) {
            self.editor = editor
            self.isEdited = isEdited
            self.mode = mode
            self.saveAs = saveAs
        }
    }

    /// - Parameters:
    ///   - documentCount: how many documents are open.
    ///   - document: the open document showing the file at a path, if any.
    public static func run(_ fields: [String], documentCount: Int, document find: (URL) -> Document?) -> String {
        switch fields.first {
        case "app":
            return "ok pid=\(getpid()) documents=\(documentCount)"
        case "quit":
            later { NSApp.terminate(nil) }
            return "ok"
        default:
            break
        }
        guard fields.count >= 2,
              let document = find(URL(fileURLWithPath: fields[1])), let window = document.editor.window
        else { return "error not%20open" }
        let editor = document.editor
        let textView = editor.textView
        let argument = fields.count > 2 ? fields[2] : ""

        switch fields[0] {
        case "state":
            let scrollView = textView.enclosingScrollView
            return [
                "ok", "edited=\(flag(document.isEdited))", "mode=\(document.mode)",
                "readonly=\(editor.configuration.readOnly.map { "\($0)" } ?? "none")",
                "gutter=\(flag(scrollView?.hasVerticalRuler == true))",
                "guide=\(editor.configuration.guideColumn ?? 0)",
                "sheet=\(flag(window.attachedSheet != nil))",
                "selection=\(textView.selectedRange().location)",
                "origin=\(Int(window.frame.minX)),\(Int(window.frame.maxY))", "tabs=\(window.tabbedWindows?.count ?? 1)",
                "status=\(Wire.percentEncode(editor.statusBar.text))",
            ].joined(separator: " ")
        case "text":
            // shortcut: one unqueued write, so only for texts that fit the socket buffer (8 KB).
            return "ok \(Wire.percentEncode(editor.text))"
        case "type":
            for character in argument {
                if character == "\n" { post(36, "\r", [], to: window) } else { post(0, String(character), [], to: window) }
            }
        case "key":
            guard press(argument, window: window, unbuilt: document.unbuiltMenuItems[argument]) else { return "error unknown%20key" }
        case "saveas":
            document.saveAs(URL(fileURLWithPath: argument))
        case "button":
            // A button of the sheet on the window, by title: stands in for the click.
            guard let button = window.attachedSheet?.contentView.flatMap({ Self.button(titled: argument, in: $0) })
            else { return "error no%20such%20button" }
            later { button.performClick(nil) }
        default:
            return "error unknown%20command"
        }
        return "ok"
    }

    /// Delivers a key the way AppKit would: Command chords as key equivalents (the
    /// window's views first, then the main menu), everything else as a keyDown to the
    /// window. `chord` is `[cmd+][shift+]<return|escape|character>`.
    private static func press(_ chord: String, window: NSWindow, unbuilt: (() -> Void)?) -> Bool {
        var parts = chord.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let name = parts.popLast(), !name.isEmpty else { return false }
        var modifiers: NSEvent.ModifierFlags = []
        for part in parts {
            switch part {
            case "cmd": modifiers.insert(.command)
            case "shift": modifiers.insert(.shift)
            default: return false
            }
        }
        let (keyCode, characters): (UInt16, String) = switch name {
        case "return": (36, "\r")
        case "escape": (53, "\u{1B}")
        default: (0, name)
        }
        post(keyCode, characters, modifiers, to: window, unbuilt: unbuilt)
        return true
    }

    /// Plain keys go through the application's event queue, like real ones. Either way
    /// the key is handled after the reply is sent, so a client polls `state` for the effect.
    private static func post(
        _ keyCode: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags, to window: NSWindow,
        unbuilt: (() -> Void)? = nil
    ) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ) else { return }
        guard modifiers.contains(.command) else {
            // The application sends a key to its key window, whatever window the event names.
            window.makeKey()
            return NSApp.postEvent(event, atStart: false)
        }
        // An inactive app has no key or main window to route a key equivalent through,
        // so do by hand what NSApplication does: the window's views first, then the menu
        // item with that key, validated by and sent to this window's responder chain.
        later {
            guard !window.performKeyEquivalent(with: event) else { return }
            guard let item = NSApp.mainMenu.flatMap({ menuItem(in: $0, key: characters, modifiers) }),
                  let action = item.action
            else {
                // SwiftUI builds the items that act on a window (Close, and commands reading
                // a focused value) only for a key window, which an inactive app does not have.
                if characters == "w", modifiers == .command { window.performClose(nil) } else { unbuilt?() }
                return
            }
            // SwiftUI's own items carry their target.
            if let target = item.target {
                NSApp.sendAction(action, to: target, from: item)
                return
            }
            var chain: [AnyObject] = []
            var responder: NSResponder? = window.firstResponder
            while let next = responder {
                chain.append(next)
                responder = next.nextResponder
            }
            chain += [window.windowController?.document as AnyObject?, NSApp, NSApp.delegate, NSDocumentController.shared].compactMap { $0 }
            guard let target = chain.first(where: { $0.responds(to: action) }),
                  (target as? any NSUserInterfaceValidations)?.validateUserInterfaceItem(item) != false
            else { return }
            NSApp.sendAction(action, to: target, from: item)
        }
    }

    /// After the reply is sent. From a timer, not the main queue: what runs may start
    /// a modal session (a quit that asks), and the main queue would stand still under
    /// it, taking the socket with it.
    private static func later(_ work: @escaping @MainActor () -> Void) {
        RunLoop.main.add(Timer(timeInterval: 0, repeats: false) { _ in MainActor.assumeIsolated(work) }, forMode: .common)
    }

    private static func menuItem(in menu: NSMenu, key: String, _ modifiers: NSEvent.ModifierFlags) -> NSMenuItem? {
        for item in menu.items {
            if item.keyEquivalent == key, item.keyEquivalentModifierMask == modifiers { return item }
            if let found = item.submenu.flatMap({ menuItem(in: $0, key: key, modifiers) }) { return found }
        }
        return nil
    }

    private static func button(titled title: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.title == title { return button }
        return view.subviews.lazy.compactMap { button(titled: title, in: $0) }.first
    }

    private static func flag(_ value: Bool) -> Int { value ? 1 : 0 }
}
#endif
