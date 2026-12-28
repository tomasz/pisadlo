import AppKit

// No NSApplicationMain and no nib: everything is built in code (docs/ARCHITECTURE.md,
// "Launch sequence"). This target must never import SwiftUI.

// Listening comes first: creating NSApplication takes some 45 ms, during which a
// CLI that launched us can already connect and leave its request.
let delegate = AppDelegate()
delegate.listen()
let application = NSApplication.shared
application.delegate = delegate
application.run()
