import PisadloCore
import Testing

@Test func settingsDefaultsMatchTheSpec() {
    let settings = Settings()
    #expect(settings.commitGuideColumn == 72)
    #expect(settings.subjectColumn == 50)
    #expect(settings.fontName == nil)
    #expect(Settings.Key.allCases.count == 9)
}

@Test func tabWidthDefaultsToIndentWidth() {
    #expect(Indentation(style: .spaces, width: 2).tabWidth == 2)
    #expect(Indentation(style: .tabs, width: 4, tabWidth: 8).tabWidth == 8)
}
