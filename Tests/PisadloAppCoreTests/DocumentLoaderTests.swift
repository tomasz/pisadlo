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

    func store(_ change: (inout Settings) -> Void) -> InMemorySettingsStore {
        var settings = Settings()
        change(&settings)
        return InMemorySettingsStore(settings)
    }

    // MARK: Kinds and their furniture

    @Test func aCommitMessageGetsGuidesAndNoGutter() throws {
        let document = try load("/repo/.git/COMMIT_EDITMSG", "\n# Please enter the commit message\n")
        #expect(document.text == "\n# Please enter the commit message\n")
        let configuration = document.configuration
        #expect(configuration.guideColumn == 72)
        #expect(configuration.subjectColumn == 50)
        #expect(!configuration.showsLineNumbers)
        #expect(configuration.showsStatusBar)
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

    @Test func settingsFlowIntoTheConfiguration() throws {
        fileSystem.set(Data("x\n".utf8), at: "/repo/.git/COMMIT_EDITMSG")
        fileSystem.set(Data("x\n".utf8), at: "/p/a.txt")
        let loader = DocumentLoader(fileSystem: fileSystem, settingsStore: store {
            $0.fontName = "Menlo"
            $0.fontSize = 16
            $0.wrapLines = false
            $0.showLineNumbers = false
            $0.showStatusBar = false
            $0.commitGuideColumn = 80
            $0.subjectColumn = 60
            $0.indentWidth = 8
            $0.insertSpaces = false
        })
        let commit = try loader.load(URL(fileURLWithPath: "/repo/.git/COMMIT_EDITMSG")).configuration
        #expect(commit.fontName == "Menlo")
        #expect(commit.fontSize == 16)
        #expect(!commit.wrapsLines)
        #expect(!commit.showsStatusBar)
        #expect(commit.guideColumn == 80)
        #expect(commit.subjectColumn == 60)
        #expect(commit.indentation == Indentation(style: .tabs, width: 8))
        #expect(try !loader.load(URL(fileURLWithPath: "/p/a.txt")).configuration.showsLineNumbers)
    }

    // MARK: Indentation precedence

    @Test(arguments: [
        // content, .editorconfig body for [*], expected
        ("plain\n", nil, Indentation(style: .spaces, width: 4)),
        ("a:\n  b: 1\n", nil, Indentation(style: .spaces, width: 2, tabWidth: 4)),
        ("a {\n\tb\n}\n", nil, Indentation(style: .tabs, width: 4)),
        ("a:\n  b: 1\n", "indent_style = tab", Indentation(style: .tabs, width: 4)),
        ("a {\n\tb\n}\n", "indent_style = space\nindent_size = 3", Indentation(style: .spaces, width: 3)),
        ("a {\n\tb\n}\n", "indent_size = 2", Indentation(style: .tabs, width: 2)),
        ("plain\n", "indent_size = 2", Indentation(style: .spaces, width: 2)),
        ("plain\n", "indent_style = tab\ntab_width = 8", Indentation(style: .tabs, width: 8)),
        ("plain\n", "indent_style = space\nindent_size = 2\ntab_width = 8", Indentation(style: .spaces, width: 2, tabWidth: 8)),
        ("plain\n", "indent_style = tab\nindent_size = tab\ntab_width = 3", Indentation(style: .tabs, width: 3)),
        ("plain\n", "indent_size = tab", Indentation(style: .spaces, width: 4)),
        ("a:\n  b: 1\n", "tab_width = 8", Indentation(style: .spaces, width: 2, tabWidth: 8)),
    ] as [(String, String?, Indentation)])
    func indentation(content: String, editorConfig: String?, expected: Indentation) throws {
        if let editorConfig { fileSystem.set(Data("root = true\n[*]\n\(editorConfig)\n".utf8), at: "/p/.editorconfig") }
        #expect(try load("/p/file.txt", content).configuration.indentation == expected)
    }

    @Test func makefilesUseTabsWhateverTheirContentSuggests() throws {
        let spaced = "VAR = 1\nifeq ($(VAR),1)\n  X = 2\n  Y = 3\nendif\n"
        #expect(try load("/p/Makefile", spaced).configuration.indentation == Indentation(style: .tabs, width: 4))
        #expect(try load("/p/new/Makefile").configuration.indentation.style == .tabs)
        // …unless .editorconfig says otherwise.
        fileSystem.set(Data("[Makefile]\nindent_style = space\nindent_size = 2\n".utf8), at: "/p/.editorconfig")
        #expect(try load("/p/Makefile").configuration.indentation == Indentation(style: .spaces, width: 2))
    }

    // MARK: Save As

    @Test(arguments: [
        ("/p/two/file.txt", Indentation(style: .spaces, width: 2), true, false),
        ("/p/two/Makefile", Indentation(style: .spaces, width: 2), true, false),
        ("/p/two/a.patch", Indentation(style: .spaces, width: 2), false, false),
        ("/p/Makefile", Indentation(style: .tabs, width: 4), false, true),
        ("/p/file.txt", Indentation(style: .spaces, width: 3, tabWidth: 4), false, true),
    ])
    func saveAsTakesIndentationAndSaveRulesFromTheNewPath(
        path: String, indentation: Indentation, trims: Bool, insertsFinalNewline: Bool
    ) throws {
        let rules = "indent_style = space\nindent_size = 2\ntrim_trailing_whitespace = true\ninsert_final_newline = false\n"
        fileSystem.set(Data("[*]\n\(rules)end_of_line = lf\ncharset = utf-8\n".utf8), at: "/p/two/.editorconfig")
        let text = "a:\n   b: 1\n   c: 2\n"
        // Differs from what the new path gives in everything: only three things may change.
        let before = EditorConfiguration(
            indentation: Indentation(style: .tabs, width: 7), lineEnding: .crlf, encoding: TextEncoding(hasByteOrderMark: true),
            trimsTrailingWhitespace: !trims, insertsFinalNewline: !insertsFinalNewline, fontName: "Menlo", fontSize: 20,
            wrapsLines: false, showsLineNumbers: false, showsStatusBar: false, guideColumn: 72, subjectColumn: 50, readOnly: nil
        )
        var expected = before
        expected.indentation = indentation
        expected.trimsTrailingWhitespace = trims
        expected.insertsFinalNewline = insertsFinalNewline
        #expect(loader.configuration(before, for: text, movedTo: URL(fileURLWithPath: path)) == expected)

        let opened = try load(path, text).configuration
        #expect(opened.indentation == indentation)
        #expect(opened.trimsTrailingWhitespace == trims)
        #expect(opened.insertsFinalNewline == insertsFinalNewline)
    }

    // MARK: Line endings, encodings, save options

    @Test func theFilesOwnLineEndingsAndEncodingWinOverEditorConfig() throws {
        fileSystem.set(Data("[*]\nend_of_line = lf\ncharset = utf-8\n".utf8), at: "/p/.editorconfig")
        fileSystem.set(Data([0xEF, 0xBB, 0xBF] + Array("a\r\nb\r\n".utf8)), at: "/p/dos.txt")
        let document = try load("/p/dos.txt")
        #expect(Array(document.text.utf8) == Array("a\nb\n".utf8))
        #expect(document.configuration.lineEnding == .crlf)
        #expect(document.configuration.encoding == TextEncoding(hasByteOrderMark: true))
    }

    @Test func editorConfigDecidesForNewAndEmptyFiles() throws {
        fileSystem.set(Data("[*]\nend_of_line = crlf\ncharset = utf-8-bom\n".utf8), at: "/p/.editorconfig")
        for document in [try load("/p/new.txt"), try load("/p/empty.txt", "")] {
            #expect(document.text == "")
            #expect(document.configuration.lineEnding == .crlf)
            #expect(document.configuration.encoding == TextEncoding(hasByteOrderMark: true))
        }
        // One line without a terminator: nothing to preserve, so end_of_line applies; the encoding stays.
        let single = try load("/p/one.txt", "one line").configuration
        #expect(single.lineEnding == .crlf)
        #expect(single.encoding == TextEncoding())
    }

    /// `git commit --no-status` hands out an empty file.
    @Test func anEmptyCommitMessageIsNotTheProjectsToFormat() throws {
        fileSystem.set(Data("[*]\nend_of_line = crlf\ncharset = utf-8-bom\n".utf8), at: "/repo/.editorconfig")
        let configuration = try load("/repo/.git/COMMIT_EDITMSG", "").configuration
        #expect(configuration.lineEnding == .lf)
        #expect(configuration.encoding == TextEncoding())
    }

    /// `git commit -v` in a project with Latin 1 files: only the diff, which git drops, is not UTF-8.
    @Test func theDiffInACommitMessageDoesNotDecideItsEncoding() throws {
        let scissors = "# ------------------------ >8 ------------------------\n"
        let diff = Data("+caf".utf8) + [0xE9, 0x0A]
        fileSystem.set(Data("Zażółć\n\(scissors)".utf8) + diff, at: "/repo/.git/COMMIT_EDITMSG")
        let message = try load("/repo/.git/COMMIT_EDITMSG")
        #expect(message.configuration.encoding == TextEncoding())
        #expect(message.text == "Zażółć\n\(scissors)+caf\u{FFFD}\n")

        // A message that is not UTF-8 itself (i18n.commitEncoding) keeps every byte.
        fileSystem.set(Data([0xE9, 0x0A]) + Data(scissors.utf8) + diff, at: "/repo/.git/COMMIT_EDITMSG")
        #expect(try load("/repo/.git/COMMIT_EDITMSG").configuration.encoding == TextEncoding(encoding: .isoLatin1))
    }

    @Test func saveOptionsDefaultAndFollowEditorConfig() throws {
        var configuration = try load("/p/a.txt", "x\n").configuration
        #expect(!configuration.trimsTrailingWhitespace)
        #expect(configuration.insertsFinalNewline)

        fileSystem.set(Data("[*]\ntrim_trailing_whitespace = true\ninsert_final_newline = false\n".utf8), at: "/p/.editorconfig")
        configuration = try load("/p/a.txt").configuration
        #expect(configuration.trimsTrailingWhitespace)
        #expect(!configuration.insertsFinalNewline)
    }

    @Test func patchesAreNeverTrimmed() throws {
        fileSystem.set(Data("[*]\ntrim_trailing_whitespace = true\n".utf8), at: "/repo/.editorconfig")
        #expect(try !load("/repo/.git/addp-hunk-edit.diff", "@@\n \n+x\n").configuration.trimsTrailingWhitespace)
        #expect(try load("/repo/.git/COMMIT_EDITMSG", "x\n").configuration.trimsTrailingWhitespace)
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

    @Test func savingAppliesTheTransformsAndReturnsWhatWasWritten() throws {
        fileSystem.set(Data("[*]\ntrim_trailing_whitespace = true\n".utf8), at: "/p/.editorconfig")
        let configuration = try load("/p/a.txt", "x\n").configuration
        let saved = try loader.save("subject  \n\n  body\t\nlast ", to: URL(fileURLWithPath: "/p/a.txt"), configuration: configuration)
        #expect(saved == "subject\n\n  body\nlast\n")
        #expect(fileSystem.data(at: "/p/a.txt") == Data(saved.utf8))
    }

    @Test func savingLeavesTextAloneWhenAskedTo() throws {
        fileSystem.set(Data("[*]\ninsert_final_newline = false\n".utf8), at: "/p/.editorconfig")
        let configuration = try load("/p/a.txt", "x").configuration
        try loader.save("a  \nb", to: URL(fileURLWithPath: "/p/a.txt"), configuration: configuration)
        #expect(fileSystem.data(at: "/p/a.txt") == Data("a  \nb".utf8))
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
