import PisadloCore
import Testing

@Suite struct IndentDetectionTests {
    @Test(arguments: [
        ("", nil),
        ("no\nindentation\nat all\n", nil),
        ("\n\n   \n", nil),
        ("func a() {\n    b()\n    if c {\n        d()\n    }\n}\n", Indentation.Detected.spaces(4)),
        ("a:\n  b:\n    c: 1\n  d: 2\n", .spaces(2)),
        ("a:\n  b:\n    c:\n      d: 1\ne:\n", .spaces(2)),
        ("if x:\n        y()\n", .spaces(8)),
        ("a {\n   b\n      c\n   d\n}\n", .spaces(3)),
        ("all:\n\techo hi\n\techo there\n", .tabs),
        ("a {\n\tb {\n\t\tc\n\t}\n}\n", .tabs),
        // Mostly tabs, with one space-aligned continuation.
        ("a {\n\tb(x,\n\t  y)\n\tc\n\td\n  e\n}\n", .tabs),
        // Mostly spaces, with a stray tab line.
        ("a {\n    b\n    c\n\td\n    e\n}\n", .spaces(4)),
        // A C comment block: changes of one column are alignment, not indentation.
        ("/*\n * comment\n * comment\n */\nint f() {\n    return 1;\n}\n", .spaces(4)),
        ("/*\n * only a comment\n */\n", nil),
        // CRLF files and whitespace-only lines.
        ("a {\r\n  b\r\n  \r\n\r\n  c\r\n}\r\n", .spaces(2)),
        // A commit message with an indented paragraph.
        ("subject\n\nbody\n\n    indented example\n\nmore\n", .spaces(4)),
        ("zażółć {\n  gęślą\n}\n", .spaces(2)),
    ] as [(String, Indentation.Detected?)])
    func detection(text: String, expected: Indentation.Detected?) {
        #expect(Indentation.detect(in: text) == expected)
    }

    @Test func onlyTheFirstLinesAreRead() {
        let text = String(repeating: "a\n", count: 10) + "{\n\tb\n\tc\n}\n"
        #expect(Indentation.detect(in: text, maxLines: 10) == nil)
        #expect(Indentation.detect(in: text) == .tabs)
    }
}
