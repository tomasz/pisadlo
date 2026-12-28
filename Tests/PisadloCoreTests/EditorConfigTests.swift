import Foundation
import PisadloCore
import PisadloTestSupport
import Testing

@Suite struct EditorConfigParserTests {
    @Test func parsesPreambleSectionsAndComments() {
        let file = EditorConfigFile(parsing: """
            # top comment
            ; another
            root = TRUE
            indent_style = tab

            [*]
            Indent_Style = Space
              indent_size=2  \t
            not a pair
            = no key
            empty =

            [*.{js,py}]
            indent_size = 4
            indent_size = 8
            [Makefile]
            # comment in section
            indent_style = tab
            """)
        #expect(file.isRoot)
        #expect(file.sections.map(\.glob) == ["*", "*.{js,py}", "Makefile"])
        #expect(file.sections.map(\.properties) == [
            ["indent_style": "space", "indent_size": "2", "empty": ""],
            ["indent_size": "8"],
            ["indent_style": "tab"],
        ])
    }

    @Test(arguments: [
        ("", false, 0),
        ("root = false\n", false, 0),
        ("root=true", true, 0),
        ("\u{FEFF}root = true\r\n[*]\r\nindent_size = 2\r\n", true, 1),
        ("[*]\nroot = true\n", false, 1),  // root only counts in the preamble
        ("[]\n[\n]\n", false, 0),
        ("[[a]]\nx = 1\n", false, 1),
        ("[a=b]\n", false, 1),
    ] as [(String, Bool, Int)])
    func edgeCases(text: String, isRoot: Bool, sections: Int) {
        let file = EditorConfigFile(parsing: text)
        #expect(file.isRoot == isRoot)
        #expect(file.sections.count == sections)
    }
}

@Suite struct EditorConfigGlobTests {
    @Test(arguments: [
        // * and names without a slash match in any directory.
        ("*", "a.txt", true),
        ("*", "deep/down/a.txt", true),
        ("*.swift", "a.swift", true),
        ("*.swift", "Sources/Core/a.swift", true),
        ("*.swift", "a.swiftx", false),
        ("*.swift", ".swift", true),
        ("Makefile", "Makefile", true),
        ("Makefile", "sub/Makefile", true),
        ("Makefile", "Makefile.am", false),
        ("a*c", "abc", true),
        ("a*c", "ac", true),
        ("a*c", "abcd", false),
        ("*a*b*", "xxaxxbxx", true),
        // A slash anchors the glob at the .editorconfig's directory; * stays inside one component.
        ("/*.swift", "a.swift", true),
        ("/*.swift", "sub/a.swift", false),
        ("src/*.c", "src/a.c", true),
        ("src/*.c", "src/sub/a.c", false),
        ("src/*.c", "other/src/a.c", false),
        ("/src/*.c", "src/a.c", true),
        ("*/a.c", "src/a.c", true),
        ("*/a.c", "a.c", false),
        // **
        ("**", "a/b/c", true),
        ("**.c", "a/b/c.c", true),
        ("src/**", "src/a/b.c", true),
        ("src/**", "src", false),
        ("src/**.c", "src/a/b.c", true),
        ("src/**/a.c", "src/x/y/a.c", true),
        ("src/**/a.c", "src/a.c", true),
        ("**/a.c", "a.c", true),
        ("**/a.c", "x/a.c", true),
        ("**/a.c", "xa.c", false),
        ("lib/**.js", "lib/a.js", true),
        ("lib/**.js", "libx/a.js", false),
        // ?
        ("?.c", "a.c", true),
        ("?.c", "ab.c", false),
        ("?.c", ".c", false),
        ("a/?/b", "a/x/b", true),
        ("a?b/c", "a/b/c", false),
        ("?", "ł", true),
        ("?", "👍", true),
        // [seq] and [!seq]
        ("[abc].c", "b.c", true),
        ("[abc].c", "d.c", false),
        ("[a-c].c", "b.c", true),
        ("[a-c].c", "d.c", false),
        ("[!abc].c", "d.c", true),
        ("[!abc].c", "a.c", false),
        ("[!a-c].c", "b.c", false),
        ("[a-c0-9_].c", "7.c", true),
        ("[a-c0-9_].c", "_.c", true),
        ("[a-].c", "-.c", true),
        ("a[b", "a[b", true),  // unclosed: literal
        ("a[]b", "a[]b", true),
        ("x/[ab]/y", "x/a/y", true),
        ("x[ab]y/z", "x/y/z", false),
        // {a,b}
        ("*.{js,py}", "a.js", true),
        ("*.{js,py}", "a.py", true),
        ("*.{js,py}", "a.rb", false),
        ("{Makefile,*.mk}", "rules.mk", true),
        ("{Makefile,*.mk}", "Makefile", true),
        ("*.{a,}", "x.", true),
        ("*.{a,}", "x.a", true),
        ("{a,b{c,d}}.x", "bd.x", true),
        ("{a,b{c,d}}.x", "b.x", false),
        ("{src,test}/**.c", "test/a/b.c", true),
        ("{src,test}/**.c", "lib/a.c", false),
        ("*.{single}", "a.{single}", true),  // no comma: literal braces
        ("*.{single}", "a.single", false),
        ("a{b", "a{b", true),  // unclosed: literal
        ("{}", "{}", true),
        ("{a\\,b,c}", "a,b", true),
        // {n1..n2}
        ("file{1..3}.txt", "file2.txt", true),
        ("file{1..3}.txt", "file4.txt", false),
        ("file{1..3}.txt", "file.txt", false),
        ("file{1..3}.txt", "filex.txt", false),
        ("file{8..12}", "file10", true),
        ("file{8..12}", "file100", false),
        ("file{-2..2}", "file-1", true),
        ("file{-2..2}", "file-3", false),
        ("file{3..1}", "file2", true),
        ("v{1..2}{0..9}", "v15", true),
        ("{1..3}0", "20", true),
        // Escapes and literals.
        ("a\\*b", "a*b", true),
        ("a\\*b", "axb", false),
        ("\\[x\\]", "[x]", true),
        ("a\\", "a\\", true),
        ("Pisadło.*", "Pisadło.txt", true),
        ("*.txt", "zażółć gęślą.txt", true),
        ("", "a", false),
    ] as [(String, String, Bool)])
    func matching(glob: String, path: String, expected: Bool) {
        #expect(EditorConfigGlob.matches(glob, path: path) == expected, "\(glob) vs \(path)")
    }
}

@Suite struct EditorConfigPropertiesTests {
    @Test func mapsKnownProperties() {
        let properties = EditorConfigProperties([
            "indent_style": "tab", "indent_size": "tab", "tab_width": "8", "end_of_line": "crlf",
            "charset": "utf-8-bom", "trim_trailing_whitespace": "true", "insert_final_newline": "false",
            "max_line_length": "80",
        ])
        #expect(properties.indentStyle == .tabs)
        #expect(properties.indentSize == .tab)
        #expect(properties.tabWidth == 8)
        #expect(properties.endOfLine == .crlf)
        #expect(properties.charset == TextEncoding(hasByteOrderMark: true))
        #expect(properties.trimTrailingWhitespace == true)
        #expect(properties.insertFinalNewline == false)
    }

    @Test(arguments: [
        ["indent_style": "unset", "indent_size": "unset", "end_of_line": "unset", "charset": "unset"],
        ["indent_style": "both", "indent_size": "0", "tab_width": "-4", "end_of_line": "cr"],
        ["indent_size": "9999", "tab_width": "four", "charset": "ebcdic", "trim_trailing_whitespace": "yes"],
        ["indent_size": "", "insert_final_newline": ""],
        [:],
    ] as [[String: String]])
    func ignoresUnsetAndInvalidValues(raw: [String: String]) {
        #expect(EditorConfigProperties(raw) == EditorConfigProperties())
    }

    @Test(arguments: [
        ("utf-8", TextEncoding()),
        ("latin1", TextEncoding(encoding: .isoLatin1)),
        ("utf-16le", TextEncoding(encoding: .utf16LittleEndian, hasByteOrderMark: true)),
        ("utf-16be", TextEncoding(encoding: .utf16BigEndian, hasByteOrderMark: true)),
    ])
    func charsets(name: String, encoding: TextEncoding) {
        #expect(EditorConfigProperties(["charset": name]).charset == encoding)
    }

    func resolve(_ path: String, _ files: [String: String]) -> EditorConfigProperties {
        EditorConfigProperties.resolve(for: URL(fileURLWithPath: path), fileSystem: InMemoryFileSystem(files))
    }

    @Test func noEditorConfigMeansNoProperties() {
        #expect(resolve("/p/a.txt", ["/p/a.txt": ""]) == EditorConfigProperties())
    }

    @Test func nearerFilesAndLaterSectionsOverride() {
        let properties = resolve("/p/src/deep/a.swift", [
            "/.editorconfig": "[*]\nindent_size = 8\ncharset = latin1\n",
            "/p/.editorconfig": "[*]\nindent_style = tab\nindent_size = 3\n[*.swift]\nindent_style = space\n",
            "/p/src/.editorconfig": "[*.swift]\nindent_size = 2\n[deep/*.swift]\ntab_width = 6\n[*.py]\nindent_size = 7\n",
        ])
        #expect(properties.indentStyle == .spaces)
        #expect(properties.indentSize == .columns(2))
        #expect(properties.tabWidth == 6)
        #expect(properties.charset == TextEncoding(encoding: .isoLatin1))
    }

    @Test func rootStopsTheWalk() {
        let properties = resolve("/p/src/a.swift", [
            "/.editorconfig": "[*]\nindent_size = 8\nend_of_line = crlf\n",
            "/p/.editorconfig": "root = true\n[*]\nindent_size = 2\n",
        ])
        #expect(properties.indentSize == .columns(2))
        #expect(properties.endOfLine == nil)
    }

    @Test func unsetRemovesAnInheritedValue() {
        let properties = resolve("/p/src/a.swift", [
            "/p/.editorconfig": "[*]\nindent_size = 2\ntrim_trailing_whitespace = true\n",
            "/p/src/.editorconfig": "[*]\nindent_size = unset\n",
        ])
        #expect(properties.indentSize == nil)
        #expect(properties.trimTrailingWhitespace == true)
    }

    @Test func globsAreRelativeToTheirOwnFile() {
        let files = [
            "/p/.editorconfig": "[src/*.c]\nindent_size = 2\n[/top.c]\nindent_size = 3\n[sub/**]\nindent_size = 5\n",
        ]
        #expect(resolve("/p/src/a.c", files).indentSize == .columns(2))
        #expect(resolve("/p/x/src/a.c", files).indentSize == nil)
        #expect(resolve("/p/top.c", files).indentSize == .columns(3))
        #expect(resolve("/p/x/top.c", files).indentSize == nil)
        #expect(resolve("/p/sub/a/b/c.txt", files).indentSize == .columns(5))
    }

    @Test func worksAtTheFileSystemRootAndForFilesThatDoNotExistYet() {
        #expect(resolve("/a.txt", ["/.editorconfig": "[*.txt]\nindent_size = 2\n"]).indentSize == .columns(2))
        #expect(resolve("/p/new.txt", ["/p/.editorconfig": "[*.txt]\nindent_size = 2\n"]).indentSize == .columns(2))
    }

    @Test func dotSegmentsInThePathAreResolvedFirst() {
        let files = ["/p/src/.editorconfig": "[*]\nindent_size = 2\n", "/p/.editorconfig": "root = true\n"]
        #expect(resolve("/p/other/../src/./a.txt", files).indentSize == .columns(2))
    }

    @Test func appliesToGitFilesInsideTheRepository() {
        let files = ["/repo/.editorconfig": "root = true\n[*]\nindent_style = tab\n[*.md]\nindent_style = space\n"]
        #expect(resolve("/repo/.git/COMMIT_EDITMSG", files).indentStyle == .tabs)
    }
}
