import Foundation
import PisadloCore
import PisadloTestSupport
import Testing

@Suite struct SettingsTests {
    @Test func sanitizingKeepsSensibleValues() {
        var settings = Settings()
        settings.fontName = "Menlo"
        settings.fontSize = 18
        settings.indentWidth = 2
        settings.commitGuideColumn = 80
        #expect(settings.sanitized() == settings)
    }

    @Test func sanitizingReplacesNonsenseWithDefaults() {
        var settings = Settings()
        settings.fontName = ""
        settings.fontSize = 0
        settings.indentWidth = -1
        settings.commitGuideColumn = 0
        settings.subjectColumn = 100_000
        #expect(settings.sanitized() == Settings())
        settings.fontSize = .nan
        settings.indentWidth = 99
        #expect(settings.sanitized() == Settings())
    }

    @Test(arguments: [(13.0, 1, 14.0), (13.0, -1, 12.0), (72.0, 1, 72.0), (6.0, -1, 6.0), (13.0, 500, 72.0), (13.5, 2, 15.5)])
    func zoom(size: Double, steps: Int, expected: Double) {
        var settings = Settings()
        settings.fontSize = size
        #expect(settings.fontSize(zoomedBy: steps) == expected)
    }

    @Test func inMemoryStoreBehavesLikeTheRealOne() {
        let store = InMemorySettingsStore()
        #expect(store.load() == Settings())
        store.setFontSize(20)
        #expect(store.load().fontSize == 20)
        store.setFontSize(nil)
        #expect(store.load() == Settings())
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

    @Test func readsEveryKey() throws {
        try withStore { defaults, store in
            defaults.set("Menlo", forKey: "FontName")
            defaults.set(15.5, forKey: "FontSize")
            defaults.set(2, forKey: "IndentWidth")
            defaults.set(false, forKey: "InsertSpaces")
            defaults.set(false, forKey: "WrapLines")
            defaults.set(false, forKey: "ShowLineNumbers")
            defaults.set(false, forKey: "ShowStatusBar")
            defaults.set(80, forKey: "CommitGuideColumn")
            defaults.set(60, forKey: "SubjectColumn")

            var expected = Settings()
            expected.fontName = "Menlo"
            expected.fontSize = 15.5
            expected.indentWidth = 2
            expected.insertSpaces = false
            expected.wrapLines = false
            expected.showLineNumbers = false
            expected.showStatusBar = false
            expected.commitGuideColumn = 80
            expected.subjectColumn = 60
            #expect(store.load() == expected)
            #expect(Settings.Key.allCases.allSatisfy { defaults.object(forKey: $0.rawValue) != nil })
        }
    }

    /// `defaults write io.cudz.pisadlo FontSize 14` (no `-int`) stores a string.
    @Test func acceptsStringsAsWrittenByTheDefaultsCommand() throws {
        try withStore { defaults, store in
            defaults.set("14", forKey: "FontSize")
            defaults.set("2", forKey: "IndentWidth")
            defaults.set("NO", forKey: "InsertSpaces")
            defaults.set("false", forKey: "WrapLines")
            let settings = store.load()
            #expect(settings.fontSize == 14)
            #expect(settings.indentWidth == 2)
            #expect(!settings.insertSpaces)
            #expect(!settings.wrapLines)
        }
    }

    @Test func garbageFallsBackToDefaults() throws {
        try withStore { defaults, store in
            defaults.set("huge", forKey: "FontSize")
            defaults.set(-3, forKey: "IndentWidth")
            defaults.set(["not", "a", "number"], forKey: "CommitGuideColumn")
            defaults.set("", forKey: "SubjectColumn")
            #expect(store.load() == Settings())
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
