import Foundation

extension Settings {
    public static let fontSizeRange = 6.0...72.0

    /// Values outside their sensible range (including what an unparsable
    /// `defaults write` reads back as) fall back to the defaults.
    public func sanitized() -> Settings {
        let defaults = Settings()
        var settings = self
        if fontName?.isEmpty == true { settings.fontName = nil }
        if !Self.fontSizeRange.contains(fontSize) { settings.fontSize = defaults.fontSize }
        if !(1...16).contains(indentWidth) { settings.indentWidth = defaults.indentWidth }
        if !(1...1000).contains(commitGuideColumn) { settings.commitGuideColumn = defaults.commitGuideColumn }
        if !(1...1000).contains(subjectColumn) { settings.subjectColumn = defaults.subjectColumn }
        return settings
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
        func isSet(_ key: Settings.Key) -> Bool { defaults.object(forKey: key.rawValue) != nil }

        settings.fontName = defaults.string(forKey: Settings.Key.fontName.rawValue)
        if isSet(.fontSize) { settings.fontSize = defaults.double(forKey: Settings.Key.fontSize.rawValue) }
        if isSet(.indentWidth) { settings.indentWidth = defaults.integer(forKey: Settings.Key.indentWidth.rawValue) }
        if isSet(.insertSpaces) { settings.insertSpaces = defaults.bool(forKey: Settings.Key.insertSpaces.rawValue) }
        if isSet(.wrapLines) { settings.wrapLines = defaults.bool(forKey: Settings.Key.wrapLines.rawValue) }
        if isSet(.showLineNumbers) { settings.showLineNumbers = defaults.bool(forKey: Settings.Key.showLineNumbers.rawValue) }
        if isSet(.showStatusBar) { settings.showStatusBar = defaults.bool(forKey: Settings.Key.showStatusBar.rawValue) }
        if isSet(.commitGuideColumn) { settings.commitGuideColumn = defaults.integer(forKey: Settings.Key.commitGuideColumn.rawValue) }
        if isSet(.subjectColumn) { settings.subjectColumn = defaults.integer(forKey: Settings.Key.subjectColumn.rawValue) }
        return settings.sanitized()
    }

    /// Persists the zoom level (Cmd +/−), the only setting the app itself writes;
    /// `nil` removes it (Cmd+0), restoring the default.
    public func setFontSize(_ size: Double?) {
        if let size {
            defaults.set(size, forKey: Settings.Key.fontSize.rawValue)
        } else {
            defaults.removeObject(forKey: Settings.Key.fontSize.rawValue)
        }
    }
}
