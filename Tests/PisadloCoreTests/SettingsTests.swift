import Foundation
import PisadloCore
import Testing

@Suite struct SettingsTests {
    @Test func sanitizingKeepsSensibleValuesAndReplacesNonsense() {
        var settings = Settings()
        settings.fontSize = 18
        #expect(settings.sanitized() == settings)
        settings.fontSize = 0
        #expect(settings.sanitized() == Settings())
        settings.fontSize = .nan
        #expect(settings.sanitized() == Settings())
    }

    @Test(arguments: [(13.0, 1, 14.0), (13.0, -1, 12.0), (72.0, 1, 72.0), (6.0, -1, 6.0), (13.0, 500, 72.0), (13.5, 2, 15.5)])
    func zoom(size: Double, steps: Int, expected: Double) {
        var settings = Settings()
        settings.fontSize = size
        #expect(settings.fontSize(zoomedBy: steps) == expected)
    }
}

/// UserDefaults with its storage swapped for a dictionary: Foundation's typed
/// accessors (and their string coercion) are the real ones, but nothing touches
/// the user's preferences on disk.
private final class EphemeralDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? { values[defaultName] }
    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
    override func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}

@Suite struct UserDefaultsSettingsStoreTests {
    func withStore(_ body: (UserDefaults, UserDefaultsSettingsStore) throws -> Void) throws {
        let defaults = try #require(EphemeralDefaults(suiteName: nil))
        try body(defaults, UserDefaultsSettingsStore(defaults: defaults))
    }

    @Test func anEmptyDomainGivesTheDefaults() throws {
        try withStore { _, store in #expect(store.load() == Settings()) }
    }

    /// `defaults write io.cudz.pisadlo FontSize 14` (no `-int`) stores a string.
    @Test func acceptsStringsAsWrittenByTheDefaultsCommand() throws {
        try withStore { defaults, store in
            defaults.set("14", forKey: "FontSize")
            #expect(store.load().fontSize == 14)
        }
    }

    @Test func garbageFallsBackToDefaults() throws {
        try withStore { defaults, store in
            for garbage in ["huge", "", ["not", "a", "number"], -3] as [Any] {
                defaults.set(garbage, forKey: "FontSize")
                #expect(store.load() == Settings())
            }
        }
    }

    @Test func persistsAndClearsTheFontSize() throws {
        try withStore { defaults, store in
            store.setFontSize(17)
            #expect(defaults.double(forKey: "FontSize") == 17)
            #expect(store.load().fontSize == 17)
            store.setFontSize(nil)
            #expect(defaults.object(forKey: "FontSize") == nil)
            #expect(store.load().fontSize == Settings().fontSize)
        }
    }
}
