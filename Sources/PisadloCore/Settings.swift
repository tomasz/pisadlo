/// User preferences. There is no settings window: the app writes the zoom level itself,
/// and `defaults write io.cudz.pisadlo FontSize <points>` does the same by hand.
public struct Settings: Equatable, Sendable {
    public var fontSize: Double = 13

    public init() {}
}

/// Port to wherever preferences are stored (UserDefaults in the apps, a fake in tests).
public protocol SettingsStore: Sendable {
    func load() -> Settings
    /// Persists the zoom level (Cmd +/−); `nil` removes it (Cmd+0), restoring the default.
    func setFontSize(_ size: Double?)
}
