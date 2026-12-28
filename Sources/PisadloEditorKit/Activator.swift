import AppKit

/// Returns focus to where the user came from (the terminal) after a wait request.
/// A front end adopts AppCore's `AppActivating` on it with an empty extension.
@MainActor
public final class Activator {
    public init() {}

    public func frontmostApplication() -> Int32? {
        guard let application = NSWorkspace.shared.frontmostApplication, application != .current else { return nil }
        return application.processIdentifier
    }

    public func activate(processID: Int32) {
        // Only hand focus back if the user is still here.
        guard NSApp.isActive, let application = NSRunningApplication(processIdentifier: processID) else { return }
        NSApp.yieldActivation(to: application)
        application.activate(from: .current)
    }
}
