import AppKit

/// The main menu, built in code. Actions go to the responder chain (text view,
/// window, document, document controller, app delegate).
@MainActor
enum MainMenu {
    static let appName = "Pisadło"

    static func make() -> NSMenu {
        let main = NSMenu()

        main.submenu(appName) { menu in
            menu.item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
            menu.addItem(.separator())
            NSApp.servicesMenu = menu.submenu("Services") { _ in }
            menu.addItem(.separator())
            menu.item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h")
            menu.item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
            menu.item("Show All", #selector(NSApplication.unhideAllApplications(_:)))
            menu.addItem(.separator())
            menu.item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q")
        }

        main.submenu("File") { menu in
            menu.item("New", #selector(NSDocumentController.newDocument(_:)), "n")
            menu.item("Open…", #selector(NSDocumentController.openDocument(_:)), "o")
            menu.submenu("Open Recent") { recent in
                recent.delegate = RecentDocumentsMenu.shared
            }
            menu.addItem(.separator())
            menu.item("Close", #selector(NSWindow.performClose(_:)), "w")
            menu.item("Save", #selector(NSDocument.save(_:)), "s")
            menu.item("Save As…", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift])
        }

        main.submenu("Edit") { menu in
            menu.item("Undo", Selector(("undo:")), "z")
            menu.item("Redo", Selector(("redo:")), "z", [.command, .shift])
            menu.addItem(.separator())
            menu.item("Cut", #selector(NSText.cut(_:)), "x")
            menu.item("Copy", #selector(NSText.copy(_:)), "c")
            menu.item("Paste", #selector(NSText.paste(_:)), "v")
            menu.item("Delete", #selector(NSText.delete(_:)))
            menu.item("Select All", #selector(NSText.selectAll(_:)), "a")
            menu.addItem(.separator())
            menu.submenu("Find") { find in
                let action = #selector(NSTextView.performTextFinderAction(_:))
                find.item("Find…", action, "f").tag = NSTextFinder.Action.showFindInterface.rawValue
                find.item("Find and Replace…", action, "f", [.command, .option]).tag = NSTextFinder.Action.showReplaceInterface.rawValue
                find.item("Find Next", action, "g").tag = NSTextFinder.Action.nextMatch.rawValue
                find.item("Find Previous", action, "g", [.command, .shift]).tag = NSTextFinder.Action.previousMatch.rawValue
                find.item("Use Selection for Find", action, "e").tag = NSTextFinder.Action.setSearchString.rawValue
                find.item("Jump to Selection", #selector(NSTextView.centerSelectionInVisibleArea(_:)), "j")
            }
        }

        main.submenu("View") { menu in
            let zoom = #selector(AppDelegate.zoomText(_:))
            menu.item("Zoom In", zoom, "+").tag = 1
            menu.item("Zoom Out", zoom, "-").tag = -1
            menu.item("Actual Size", zoom, "0").tag = 0
        }

        NSApp.windowsMenu = main.submenu("Window") { menu in
            menu.item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
            menu.item("Zoom", #selector(NSWindow.performZoom(_:)))
            menu.addItem(.separator())
            menu.item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        }

        NSApp.helpMenu = main.submenu("Help") { _ in }
        return main
    }
}

/// Open Recent, filled from `NSDocumentController` each time it opens.
@MainActor
private final class RecentDocumentsMenu: NSObject, NSMenuDelegate {
    static let shared = RecentDocumentsMenu()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for url in NSDocumentController.shared.recentDocumentURLs {
            let item = menu.item(url.lastPathComponent, #selector(open(_:)))
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
        }
        menu.addItem(.separator())
        menu.item("Clear Menu", #selector(NSDocumentController.clearRecentDocuments(_:)))
    }

    @objc private func open(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }
}

private extension NSMenu {
    @discardableResult
    func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    @discardableResult
    func submenu(_ title: String, build: (NSMenu) -> Void) -> NSMenu {
        let menu = NSMenu(title: title)
        build(menu)
        addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        return menu
    }
}
