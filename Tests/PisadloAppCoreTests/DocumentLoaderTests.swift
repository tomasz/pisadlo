import Foundation
import PisadloAppCore
import PisadloCore
import PisadloTestSupport
import Testing

@Suite struct DocumentLoaderTests {
    let fileSystem = InMemoryFileSystem()
    let settings = InMemorySettingsStore()
    var loader: DocumentLoader { DocumentLoader(fileSystem: fileSystem, settingsStore: settings) }

    func load(_ path: String, _ content: String? = nil, viewOnly: Bool = false) throws -> LoadedDocument {
        if let content { fileSystem.set(Data(content.utf8), at: path) }
        return try loader.load(URL(fileURLWithPath: path), viewOnly: viewOnly)
    }

    // MARK: Kinds and their furniture

    @Test func aCommitMessageGetsGuidesAndNoGutter() throws {
        let document = try load("/repo/.git/COMMIT_EDITMSG", "\n# Please enter the commit message\n")
        #expect(document.text == "\n# Please enter the commit message\n")
        let configuration = document.configuration
        #expect(configuration.guideColumn == 72)
        #expect(configuration.subjectColumn == 50)
        #expect(!configuration.showsLineNumbers)
        #expect(configuration.readOnly == nil)
        #expect(configuration.indentation == Indentation(style: .spaces, width: 4))
        #expect(configuration.lineEnding == .lf)
        #expect(configuration.encoding == TextEncoding())
    }

    @Test(arguments: ["/p/a.txt", "/repo/.git/rebase-merge/git-rebase-todo", "/repo/.git/addp-hunk-edit.diff", "/p/Makefile"])
    func otherKindsGetAGutterAndNoGuides(path: String) throws {
        let configuration = try load(path, "x\n").configuration
        #expect(configuration.showsLineNumbers)
        #expect(configuration.guideColumn == nil)
        #expect(configuration.subjectColumn == nil)
    }

    @Test func theFontSizeComesFromSettings() throws {
        var settings = Settings()
        settings.fontSize = 16
        fileSystem.set(Data("x\n".utf8), at: "/p/a.txt")
        let loader = DocumentLoader(fileSystem: fileSystem, settingsStore: InMemorySettingsStore(settings))
        #expect(try loader.load(URL(fileURLWithPath: "/p/a.txt")).configuration.fontSize == 16)
    }

    // MARK: Indentation precedence

    @Test(arguments: [
        ("plain\n", Indentation(style: .spaces, width: 4)),
        ("a:\n  b: 1\n", Indentation(style: .spaces, width: 2, tabWidth: 4)),
        ("a {\n\tb\n}\n", Indentation(style: .tabs, width: 4)),
    ])
    func indentation(content: String, expected: Indentation) throws {
        #expect(try load("/p/file.txt", content).configuration.indentation == expected)
    }

    @Test func makefilesUseTabsWhateverTheirContentSuggests() throws {
        let spaced = "VAR = 1\nifeq ($(VAR),1)\n  X = 2\n  Y = 3\nendif\n"
        #expect(try load("/p/Makefile", spaced).configuration.indentation == Indentation(style: .tabs, width: 4))
        #expect(try load("/p/new/Makefile").configuration.indentation.style == .tabs)
    }

    // MARK: Line endings and encodings

    @Test func theFilesOwnLineEndingsAndEncodingAreKept() throws {
        fileSystem.set(Data([0xEF, 0xBB, 0xBF] + Array("a\r\nb\r\n".utf8)), at: "/p/dos.txt")
        let document = try load("/p/dos.txt")
        #expect(Array(document.text.utf8) == Array("a\nb\n".utf8))
        #expect(document.configuration.lineEnding == .crlf)
        #expect(document.configuration.encoding == TextEncoding(hasByteOrderMark: true))
    }

    @Test func newAndEmptyFilesAreUTF8WithLF() throws {
        for document in [try load("/p/new.txt"), try load("/p/empty.txt", ""), try load("/p/one.txt", "one line")] {
            #expect(document.configuration.lineEnding == .lf)
            #expect(document.configuration.encoding == TextEncoding())
        }
    }

    // MARK: Read-only rules

    @Test func readOnlyReasons() throws {
        #expect(try load("/p/a.txt", "x").configuration.readOnly == nil)
        #expect(try load("/p/a.txt", viewOnly: true).configuration.readOnly == .viewOnly)

        fileSystem.makeUnwritable("/p/a.txt")
        #expect(try load("/p/a.txt").configuration.readOnly == .unwritable)

        #expect(try load("/p/image.png", "\u{89}PNG\r\n\u{1A}\n\u{0}\u{0}").configuration.readOnly == .binary)
        #expect(try load("/p/image.png", viewOnly: true).configuration.readOnly == .binary)

        fileSystem.set(Data(repeating: 0x61, count: TextCodec.largeFileSize), at: "/p/big.txt")
        #expect(try load("/p/big.txt").configuration.readOnly == nil)
        fileSystem.set(Data(repeating: 0x61, count: TextCodec.largeFileSize + 1), at: "/p/big.txt")
        #expect(try load("/p/big.txt").configuration.readOnly == .tooLarge)
    }

    @Test func aMissingFileIsAnEmptyEditableDocument() throws {
        fileSystem.set(Data(), at: "/p/sibling")
        let document = try load("/p/new.txt")
        #expect(document.text == "")
        #expect(document.configuration.readOnly == nil)
        #expect(try load("/p/new.txt", viewOnly: true).configuration.readOnly == .viewOnly)
    }

    @Test func aMissingFileInAnUnwritableOrMissingDirectoryIsReadOnly() throws {
        fileSystem.set(Data(), at: "/locked/sibling")
        fileSystem.makeUnwritable("/locked")
        #expect(try load("/locked/new.txt").configuration.readOnly == .unwritable)
        #expect(try load("/no/such/dir/new.txt").configuration.readOnly == .unwritable)
    }

    /// Devices are told from files by `LocalFileSystem`; see `LocalFileSystemTests`.
    @Test func directoriesAreRefused() throws {
        fileSystem.set(Data(), at: "/p/dir/file")
        #expect(throws: DocumentError.notAFile(URL(fileURLWithPath: "/p/dir"))) { try load("/p/dir") }
    }

    @Test func anUntitledDocumentUsesTheDefaults() throws {
        let document = try loader.load(nil)
        #expect(document.text == "")
        #expect(document.configuration.readOnly == nil)
        #expect(document.configuration.showsLineNumbers)
        #expect(try loader.load(nil, viewOnly: true).configuration.readOnly == .viewOnly)
    }

    // MARK: Saving

    @Test func savingRestoresLineEndingsEncodingAndByteOrderMark() throws {
        let original = Data([0xEF, 0xBB, 0xBF] + Array("zażółć\r\ngęślą\r\n".utf8))
        fileSystem.set(original, at: "/p/dos.txt")
        let document = try load("/p/dos.txt")
        try loader.save(document.text, to: URL(fileURLWithPath: "/p/dos.txt"), configuration: document.configuration)
        #expect(fileSystem.data(at: "/p/dos.txt") == original)

        try loader.save(document.text + "jaźń", to: URL(fileURLWithPath: "/p/dos.txt"), configuration: document.configuration)
        #expect(fileSystem.data(at: "/p/dos.txt") == original + Data("jaźń\r\n".utf8))
    }

    @Test func savingAddsAFinalNewlineAndReturnsWhatWasWritten() throws {
        let configuration = try load("/p/a.txt", "x\n").configuration
        let saved = try loader.save("subject  \n\n  body\t\nlast ", to: URL(fileURLWithPath: "/p/a.txt"), configuration: configuration)
        #expect(saved == "subject  \n\n  body\t\nlast \n")
        #expect(fileSystem.data(at: "/p/a.txt") == Data(saved.utf8))
    }

    @Test func savingAnEmptyDocumentWritesAnEmptyFile() throws {
        let document = try load("/p/new.txt")
        try loader.save("", to: URL(fileURLWithPath: "/p/new.txt"), configuration: document.configuration)
        #expect(fileSystem.data(at: "/p/new.txt") == Data())
    }

    @Test func aFailedSaveLeavesTheFileUntouched() throws {
        fileSystem.set(Data([0x63, 0x61, 0x66, 0xE9, 0x0A]), at: "/p/latin.txt")  // "café\n" in Latin 1
        let document = try load("/p/latin.txt")
        #expect(document.text == "café\n")
        #expect(throws: TextCodecError.self) {
            try loader.save("Pisadło\n", to: URL(fileURLWithPath: "/p/latin.txt"), configuration: document.configuration)
        }
        #expect(fileSystem.data(at: "/p/latin.txt") == Data([0x63, 0x61, 0x66, 0xE9, 0x0A]))

        fileSystem.makeUnwritable("/p/latin.txt")
        #expect(throws: (any Error).self) {
            try loader.save("cafe\n", to: URL(fileURLWithPath: "/p/latin.txt"), configuration: document.configuration)
        }
    }
}
