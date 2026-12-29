import Foundation

extension Settings {
    public static let fontSizeRange = 6.0...72.0

    /// A size out of range (including what an unparsable `defaults write` reads back
    /// as) falls back to the default.
    public func sanitized() -> Settings {
        Self.fontSizeRange.contains(fontSize) ? self : Settings()
    }

    /// The font size after Cmd-plus / Cmd-minus, one point per step, kept in range.
    public func fontSize(zoomedBy steps: Int) -> Double {
        min(max(fontSize + Double(steps), Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
    }
}

/// `SettingsStore` over UserDefaults. The typed accessors are used on purpose:
/// they also accept the strings a plain `defaults write io.cudz.pisadlo FontSize 14` stores.
public struct UserDefaultsSettingsStore: SettingsStore, @unchecked Sendable {
    // UserDefaults is documented as thread-safe but is not marked Sendable.
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> Settings {
        var settings = Settings()
        if defaults.object(forKey: "FontSize") != nil { settings.fontSize = defaults.double(forKey: "FontSize") }
        return settings.sanitized()
    }

    /// Persists the zoom level (Cmd +/−), the only setting the app itself writes;
    /// `nil` removes it (Cmd+0), restoring the default.
    public func setFontSize(_ size: Double?) {
        if let size {
            defaults.set(size, forKey: "FontSize")
        } else {
            defaults.removeObject(forKey: "FontSize")
        }
    }
}
