import PisadloCore
import Testing

@Suite struct LineEndingTests {
    @Test(arguments: [
        ("", nil),
        ("no line breaks", nil),
        ("lone\rcarriage\rreturns", nil),
        ("a\n", LineEnding.lf),
        ("a\r\n", .crlf),
        // Mixed: LF, and the CRs stay in the text.
        ("a\r\nb\r\nc\n", .lf),
        ("a\nb\nc\r\n", .lf),
        ("a\r\nb\n", .lf),
        ("a\r\r\nb\r\n", .lf),
        ("\n\r", .lf),
        ("\n\r\n", .lf),
        ("zażółć\r\ngęślą\r\n", .crlf),
    ] as [(String, LineEnding?)])
    func detection(text: String, expected: LineEnding?) {
        #expect(LineEnding.detect(in: text) == expected)
    }

    @Test(arguments: [
        ("", ""),
        ("a\nb", "a\nb"),
        ("a\r\nb\r\n", "a\nb\n"),
        ("a\r\nb\nc\r\n", "a\nb\nc\n"),
        ("a\rb", "a\rb"),
        ("a\r", "a\r"),
        ("\r\r\n", "\r\n"),
        ("\r\n\r\n", "\n\n"),
        ("ł\r\n👍\r\n", "ł\n👍\n"),
    ])
    func normalization(text: String, expected: String) {
        // Compared as bytes: "\r\n" is a single Character, so String == would hide mistakes.
        #expect(Array(LineEnding.normalize(text).utf8) == Array(expected.utf8))
    }

    @Test(arguments: [
        ("", ""),
        ("a", "a"),
        ("a\nb\n", "a\r\nb\r\n"),
        ("\n\n", "\r\n\r\n"),
        ("a\r\nb\n", "a\r\nb\r\n"),  // never doubles an existing CR
        ("ł\n", "ł\r\n"),
    ])
    func applyingCRLF(text: String, expected: String) {
        #expect(Array(LineEnding.crlf.apply(to: text).utf8) == Array(expected.utf8))
        #expect(Array(LineEnding.lf.apply(to: text).utf8) == Array(text.utf8))
    }

    @Test(arguments: ["a\r\nb\r\n", "\r\n", "one\r\n\r\ntwo", "x\r\ny\rz\r\n"])
    func consistentCRLFRoundTrips(original: String) {
        let restored = LineEnding.crlf.apply(to: LineEnding.normalize(original))
        #expect(Array(restored.utf8) == Array(original.utf8))
    }

    @Test(arguments: [
        ("", ""),
        ("a", "a"),
        ("a  ", "a"),
        ("a \t \nb\t\n", "a\nb\n"),
        ("  \n\t\n", "\n\n"),
        ("  indented  \n", "  indented\n"),
        ("a b\tc\n", "a b\tc\n"),
        (" ", ""),
        ("ł  \n  ż ", "ł\n  ż"),
    ])
    func trimmingTrailingWhitespace(text: String, expected: String) {
        #expect(SaveTransform.trimmingTrailingWhitespace(text) == expected)
    }

    @Test(arguments: [("", ""), ("a", "a\n"), ("a\n", "a\n"), ("a\n\n", "a\n\n"), ("\n", "\n"), ("a\nb", "a\nb\n")])
    func ensuringFinalNewline(text: String, expected: String) {
        #expect(SaveTransform.ensuringFinalNewline(text) == expected)
    }
}
