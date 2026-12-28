import Foundation
import PisadloAppCore
import PisadloCore
import Testing

@Suite struct StatusTextTests {
    static let sample = "first\nzażółć 👍 x\n\nlast"  // line starts at 0, 6, 18, 19; length 23

    @Test(arguments: [
        (0, 1, 1),
        (3, 1, 4),
        (5, 1, 6),  // before the line break
        (6, 2, 1),
        (13, 2, 8),  // before the emoji
        (15, 2, 9),  // after it: two UTF-16 units, one column
        (17, 2, 11),
        (18, 3, 1),  // the empty line
        (19, 4, 1),
        (23, 4, 5),
        (999, 4, 5),  // clamped
        (-5, 1, 1),
    ])
    func lineAndColumn(offset: Int, line: Int, column: Int) {
        let position = TextPosition.lineAndColumn(in: Self.sample as NSString, utf16Offset: offset)
        #expect(position.line == line)
        #expect(position.column == column)
    }

    @Test func emptyTextAndTrailingNewline() {
        #expect(TextPosition.lineAndColumn(in: "", utf16Offset: 0) == (1, 1))
        #expect(TextPosition.lineAndColumn(in: "a\n", utf16Offset: 2) == (2, 1))
        #expect(TextPosition.lineAndColumn(in: "\n\n\n", utf16Offset: 3) == (4, 1))
    }

    @Test func longTextsAndLongLines() {
        // Longer than one scan buffer.
        let lines = String(repeating: "abc\n", count: 5000) + "xy" as NSString
        #expect(TextPosition.lineAndColumn(in: lines, utf16Offset: lines.length) == (5001, 3))
        #expect(TextPosition.lineAndColumn(in: lines, utf16Offset: 4 * 1024) == (1025, 1))
        // Characters are counted up to 10 000 UTF-16 units into a line; past that the units are.
        let line = String(repeating: "e\u{301}", count: 6000) as NSString
        #expect(TextPosition.lineAndColumn(in: line, utf16Offset: 10_000) == (1, 5001))
        #expect(TextPosition.lineAndColumn(in: line, utf16Offset: 10_002) == (1, 10_003))
    }

    @Test func combiningSequencesCountAsOneColumn() {
        let text = "e\u{301}x" as NSString  // é as two scalars
        #expect(TextPosition.lineAndColumn(in: text, utf16Offset: 2) == (1, 2))
        #expect(TextPosition.utf16Offset(in: text, line: 1, column: 2) == 2)
    }

    @Test(arguments: [
        (1, nil, 0),
        (1, 1, 0),
        (1, 4, 3),
        (2, nil, 6),
        (2, 8, 13),
        (2, 9, 15),  // past the emoji
        (2, 999, 17),  // clamped to the end of the line
        (3, 5, 18),  // an empty line has only column 1
        (4, 5, 23),
        (4, 6, 23),
        (99, nil, 19),  // clamped to the last line
        (99, 3, 21),
        (0, 0, 0),
        (-3, -3, 0),
    ] as [(Int, Int?, Int)])
    func offsetOfLineAndColumn(line: Int, column: Int?, offset: Int) {
        #expect(TextPosition.utf16Offset(in: Self.sample as NSString, line: line, column: column) == offset)
    }

    @Test func positionsRoundTrip() {
        let text = Self.sample as NSString
        for offset in [0, 5, 6, 13, 15, 18, 19, 23] {
            let (line, column) = TextPosition.lineAndColumn(in: text, utf16Offset: offset)
            #expect(TextPosition.utf16Offset(in: text, line: line, column: column) == offset)
        }
    }

    func configuration(_ indentation: Indentation, _ lineEnding: LineEnding) -> EditorConfiguration {
        EditorConfiguration(
            indentation: indentation, lineEnding: lineEnding, fontName: nil, fontSize: 13,
            wrapsLines: true, showsLineNumbers: true, showsStatusBar: true, guideColumn: nil, subjectColumn: nil,
            readOnly: nil
        )
    }

    @Test func statusText() {
        let spaces = StatusText(text: Self.sample as NSString, utf16Offset: 15,
                                configuration: configuration(Indentation(style: .spaces, width: 2), .lf))
        #expect(spaces == StatusText(text: Self.sample as NSString, utf16Offset: 15,
                                     configuration: configuration(Indentation(style: .spaces, width: 2, tabWidth: 8), .lf)))
        #expect(spaces.position == "2:9")
        #expect(spaces.indentation == "Spaces: 2")
        #expect(spaces.lineEnding == "LF")

        let tabs = StatusText(text: "", utf16Offset: 0,
                              configuration: configuration(Indentation(style: .tabs, width: 4, tabWidth: 8), .crlf))
        #expect(tabs.position == "1:1")
        #expect(tabs.indentation == "Tabs: 8")
        #expect(tabs.lineEnding == "CRLF")
        #expect(tabs.lock == nil)
    }

    @Test(arguments: [
        (ReadOnlyReason.viewOnly, "Read-only"), (.unwritable, "Read-only: no write permission"),
        (.tooLarge, "Read-only: large file"), (.binary, "Read-only: binary file"),
    ])
    func lockSaysWhyTheDocumentIsReadOnly(reason: ReadOnlyReason, text: String) {
        var configuration = configuration(Indentation(style: .spaces, width: 4), .lf)
        configuration.readOnly = reason
        #expect(StatusText(text: "", utf16Offset: 0, configuration: configuration).lock == text)
    }
}
