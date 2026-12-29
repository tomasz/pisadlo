import AppKit
import PisadloEditorKit

// No NSApplicationMain and no nib: everything is built in code (docs/ARCHITECTURE.md,
// "Launch sequence"). This target must never import SwiftUI.

// Creating NSApplication takes some 45 ms. Before that: the background loads what the
// first window needs, and a CLI that launched us can connect and leave its request.
warmUp()
let delegate = AppDelegate()
delegate.listen()
let application = NSApplication.shared
application.delegate = delegate
application.run()
