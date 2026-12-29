import AppKit
import Metal

/// Loads, on another thread, what the first window is going to need: the graphics
/// driver, the symbol catalog and the font. Called first thing in `main`, because
/// creating `NSApplication` leaves the main thread waiting for the window server.
/// Nothing is kept: the frameworks cache it all. Numbers: docs/ARCHITECTURE.md, "Launch time".
public func warmUp() {
    DispatchQueue.global(qos: .userInteractive).async {
        _ = MTLCreateSystemDefaultDevice()
        _ = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        _ = ("0" as NSString).size(withAttributes: [.font: font])
    }
}
