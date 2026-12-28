import Foundation
import PisadloCore
import Testing

/// Tests write text with markers: `|` is the insertion point, `[`…`]` a selection.
/// `apply` runs an edit the way a text view would and renders the result the same way.
private func parse(_ marked: String) -> (NSString, NSRange) {
    let text = NSMutableString(string: marked)
    let caret = text.range(of: "|")
    if caret.location != NSNotFound {
        text.deleteCharacters(in: caret)
        return (text, NSRange(location: caret.location, length: 0))
    }
    let open = text.range(of: "[")
    text.deleteCharacters(in: open)
    let close = text.range(of: "]")
    text.deleteCharacters(in: close)
    return (text, NSRange(location: open.location, length: close.location - open.location))
}

private func render(_ text: NSString, _ selection: NSRange) -> String {
    let result = NSMutableString(string: text)
    if selection.length == 0 {
        result.insert("|", at: selection.location)
    } else {
        result.insert("]", at: NSMaxRange(selection))
        result.insert("[", at: selection.location)
    }
    return result as String
}

private func apply(_ marked: String, _ key: (NSString, NSRange) -> TextEdit?) -> String? {
    let (text, selection) = parse(marked)
    guard let edit = key(text, selection) else { return nil }
    let result = text.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
    return render(result, edit.selection)
}

private let spaces4 = Indentation(style: .spaces, width: 4)
private let spaces2 = Indentation(style: .spaces, width: 2)
private let tabs = Indentation(style: .tabs, width: 4)

@Suite struct IndentEngineTests {
    @Test(arguments: [
        ("|", "\n|"),
        ("abc|", "abc\n|"),
        ("    abc|", "    abc\n    |"),
        ("\tabc|", "\tabc\n\t|"),
        ("\t  abc|def", "\t  abc\n\t  |def"),
        ("    |abc", "    \n    |abc"),
        ("  |  abc", "  \n  |  abc"),  // only the whitespace before the insertion point
        ("|    abc", "\n|    abc"),
        ("    a[bc]d", "    a\n    |d"),
        ("x\n  a|\ny", "x\n  a\n  |\ny"),
        ("  a\n|", "  a\n\n|"),
        ("  [a\n    b]c", "  \n  |c"),
        ("    |", "    \n    |"),
        ("  zażółć 👍|", "  zażółć 👍\n  |"),
    ])
    func newline(before: String, after: String) {
        #expect(apply(before) { IndentEngine.newline(in: $0, selection: $1) } == after)
    }

    @Test(arguments: [
        ("|", spaces4, "    |"),
        ("a|", spaces4, "a   |"),
        ("ab|cd", spaces4, "ab  |cd"),
        ("abcd|", spaces4, "abcd    |"),
        ("  |", spaces4, "    |"),
        ("a|", spaces2, "a |"),
        ("ab|", spaces2, "ab  |"),
        ("\t|", spaces4, "\t    |"),
        ("\ta|", spaces4, "\ta   |"),  // the tab counts as four columns
        ("x\nab|", spaces4, "x\nab  |"),
        ("a[bc]d", spaces4, "a   |d"),
        ("👍|", spaces4, "👍  |"),
        ("|", tabs, "\t|"),
        ("a|b", tabs, "a\t|b"),
        ("a[bc]d", tabs, "a\t|d"),
        ("|", Indentation(style: .spaces, width: 0), " |"),  // a nonsensical width cannot hang or crash
    ])
    func tab(before: String, indentation: Indentation, after: String) {
        #expect(apply(before) { IndentEngine.tab(in: $0, selection: $1, indentation: indentation) } == after)
    }

    @Test(arguments: [
        ("[a\nb]", spaces4, "[    a\n    b]"),
        ("a[a\nb]b", spaces2, "[  aa\n  bb]"),
        ("[a\nb\n]c", spaces2, "[  a\n  b]\nc"),  // a line the selection only reaches is left alone
        ("[a\n\nb]", spaces2, "[  a\n\n  b]"),  // empty lines get no trailing whitespace
        ("x\n[a\nb]\ny", tabs, "x\n[\ta\n\tb]\ny"),
        ("[\n]", spaces2, "|\n"),
        ("  [a\n\tb]", spaces2, "[    a\n  \tb]"),
        ("[ż\n👍]", tabs, "[\tż\n\t👍]"),
    ])
    func tabIndentsSelectedLines(before: String, indentation: Indentation, after: String) {
        #expect(apply(before) { IndentEngine.tab(in: $0, selection: $1, indentation: indentation) } == after)
    }

    @Test(arguments: [
        ("    a|", spaces4, "a|"),
        ("        a|", spaces4, "    a|"),
        ("  a|", spaces4, "a|"),  // fewer spaces than a level: all of them
        ("    |a", spaces4, "|a"),
        ("  |  a", spaces4, "|a"),  // the insertion point cannot move before the line
        ("|    a", spaces4, "|a"),
        ("\ta|", spaces4, "a|"),
        ("\t\ta|", tabs, "\ta|"),
        ("    a|", tabs, "a|"),
        ("  \ta|", spaces4, "\ta|"),
        ("x\n    a[bc]d", spaces4, "x\na[bc]d"),
        ("  [ab]", spaces4, "[ab]"),
        ("a|", spaces4, nil),
        ("|", spaces4, nil),
        ("a\n|", spaces4, nil),
        ("a   |", spaces4, nil),  // whitespace that is not leading
    ] as [(String, Indentation, String?)])
    func backtab(before: String, indentation: Indentation, after: String?) {
        #expect(apply(before) { IndentEngine.backtab(in: $0, selection: $1, indentation: indentation) } == after)
    }

    @Test(arguments: [
        ("[    a\n    b]", spaces4, "[a\nb]"),
        ("    a[a\n  b\n\tc\nd]", spaces4, "[aa\nb\nc\nd]"),
        ("[  a\n  b\n]  c", spaces2, "[a\nb]\n  c"),
        ("[\ta\n\t\tb]", tabs, "[a\n\tb]"),
        ("[a\nb]", spaces4, nil),
        ("[\n]", spaces4, nil),
    ] as [(String, Indentation, String?)])
    func backtabOutdentsSelectedLines(before: String, indentation: Indentation, after: String?) {
        #expect(apply(before) { IndentEngine.backtab(in: $0, selection: $1, indentation: indentation) } == after)
    }

    @Test(arguments: [
        ("    |", spaces4, "|"),
        ("        |a", spaces4, "    |a"),
        ("      |a", spaces4, "    |a"),  // from between stops to the previous stop
        ("     |a", spaces4, nil),  // one character: the default does the same
        ("    |    a", spaces4, "|    a"),
        ("x\n    |a", spaces4, "x\n|a"),
        ("  |", spaces2, "|"),
        ("   |", spaces2, nil),
        ("    |", spaces2, "  |"),
        // Not leading soft tabs: the text view's default applies.
        ("|", spaces4, nil),
        (" |", spaces4, nil),
        ("a    |", spaces4, nil),
        ("\t    |", spaces4, nil),
        ("    |", tabs, nil),
        ("\t\t|", tabs, nil),
        ("  [  ]a", spaces4, nil),
        ("a\n|b", spaces4, nil),
    ] as [(String, Indentation, String?)])
    func backspace(before: String, indentation: Indentation, after: String?) {
        #expect(apply(before) { IndentEngine.backspace(in: $0, selection: $1, indentation: indentation) } == after)
    }

    @Test func offsetsAreUTF16() {
        // "👍" is two UTF-16 units, so the insertion point after "  👍" is at offset 4.
        let edit = IndentEngine.newline(in: "  👍", selection: NSRange(location: 4, length: 0))
        #expect(edit == TextEdit(range: NSRange(location: 4, length: 0), replacement: "\n  ",
                                 selection: NSRange(location: 7, length: 0)))
    }

    @Test func aSelectionPastTheEndIsClamped() {
        let outside = NSRange(location: 99, length: 5)
        #expect(IndentEngine.newline(in: "ab", selection: outside).range == NSRange(location: 2, length: 0))
        #expect(IndentEngine.tab(in: "ab", selection: outside, indentation: tabs).range == NSRange(location: 2, length: 0))
        #expect(IndentEngine.backtab(in: "ab", selection: outside, indentation: tabs) == nil)
        #expect(IndentEngine.backspace(in: "ab", selection: outside, indentation: spaces4) == nil)
    }
}
