import PisadloWire
import Testing

@Suite struct ArgumentParserTests {
    /// Parses with a fixed set of paths that "exist".
    func parse(_ arguments: [String], existing: Set<String> = []) throws -> CLICommand {
        try CLICommand.parse(arguments) { existing.contains($0) }
    }

    func open(_ files: [FileTarget], wait: Bool = false, readOnly: Bool = false) -> CLICommand {
        .open(OpenRequest(files: files, wait: wait, readOnly: readOnly))
    }

    @Test func noArgumentsOpensAnUntitledDocument() throws {
        #expect(try parse([]) == open([]))
    }

    @Test(arguments: [
        (["-w", "f"], true, false),
        (["--wait", "f"], true, false),
        (["--view", "f"], false, true),
        (["f", "--wait", "--view"], true, true),
        (["--wait", "--wait", "f"], true, false),
    ] as [([String], Bool, Bool)])
    func flags(arguments: [String], wait: Bool, readOnly: Bool) throws {
        #expect(try parse(arguments) == open([FileTarget(path: "f")], wait: wait, readOnly: readOnly))
    }

    @Test func gitInvocation() throws {
        let path = "/repo/.git/COMMIT_EDITMSG"
        #expect(try parse(["--wait", path], existing: [path]) == open([FileTarget(path: path)], wait: true))
    }

    @Test(arguments: [["--help"], ["-h"], ["-w", "--help", "file"], ["file", "--help"]])
    func help(arguments: [String]) throws {
        #expect(try parse(arguments) == .help)
    }

    @Test func version() throws {
        #expect(try parse(["--version"]) == .version)
    }

    @Test(arguments: [
        // Positions before the file.
        (["+12", "f"], [FileTarget(path: "f", line: 12)]),
        (["+12:3", "f"], [FileTarget(path: "f", line: 12, column: 3)]),
        (["+12", "a", "b"], [FileTarget(path: "a", line: 12), FileTarget(path: "b")]),
        (["+1", "+2", "f"], [FileTarget(path: "f", line: 2)]),
        (["+0", "f"], [FileTarget(path: "f")]),
        (["+3:0", "f"], [FileTarget(path: "f", line: 3)]),
        // Positions after the file.
        (["f:12"], [FileTarget(path: "f", line: 12)]),
        (["f:12:3"], [FileTarget(path: "f", line: 12, column: 3)]),
        (["f:12:3:"], [FileTarget(path: "f", line: 12, column: 3)]),
        (["f:12:"], [FileTarget(path: "f", line: 12)]),
        (["src/a.swift:7", "b:1:2"], [FileTarget(path: "src/a.swift", line: 7), FileTarget(path: "b", line: 1, column: 2)]),
        (["a:b:12"], [FileTarget(path: "a:b", line: 12)]),
        (["f:0"], [FileTarget(path: "f")]),
        (["+5", "f:9"], [FileTarget(path: "f", line: 9)]),
        // Not positions.
        (["f:"], [FileTarget(path: "f:")]),
        (["f:x"], [FileTarget(path: "f:x")]),
        (["f:1:2:3:x"], [FileTarget(path: "f:1:2:3:x")]),
        ([":12"], [FileTarget(path: ":12")]),
        (["f:-1"], [FileTarget(path: "f:-1")]),
        (["f:99999999999999999999999"], [FileTarget(path: "f:99999999999999999999999")]),
        (["+", "f"], [FileTarget(path: "+"), FileTarget(path: "f")]),
        (["+x", "f"], [FileTarget(path: "+x"), FileTarget(path: "f")]),
        (["a b.txt", "Pisadło.md"], [FileTarget(path: "a b.txt"), FileTarget(path: "Pisadło.md")]),
    ] as [([String], [FileTarget])])
    func positions(arguments: [String], files: [FileTarget]) throws {
        #expect(try parse(arguments) == open(files))
    }

    @Test(arguments: [
        (["f:12"], ["f:12"], [FileTarget(path: "f:12")]),
        (["f:12:3"], ["f:12:3"], [FileTarget(path: "f:12:3")]),
        (["f:12:3"], ["f:12"], [FileTarget(path: "f:12", line: 3)]),
        (["f:12:3"], ["f", "f:12"], [FileTarget(path: "f:12", line: 3)]),
        (["f:12:3"], ["f"], [FileTarget(path: "f", line: 12, column: 3)]),
        (["+12"], ["+12"], [FileTarget(path: "+12")]),
        (["+7", "+12"], ["+12"], [FileTarget(path: "+12", line: 7)]),
        (["+7", "f:1"], ["f:1"], [FileTarget(path: "f:1", line: 7)]),
        (["2024-01-01T10:30:00.log"], ["2024-01-01T10:30:00.log"], [FileTarget(path: "2024-01-01T10:30:00.log")]),
    ] as [([String], Set<String>, [FileTarget])])
    func anExistingFileWinsOverAPosition(arguments: [String], existing: Set<String>, files: [FileTarget]) throws {
        #expect(try parse(arguments, existing: existing) == open(files))
    }

    @Test func doubleDashEndsOptions() throws {
        #expect(try parse(["--", "-w", "--help"]) == open([FileTarget(path: "-w"), FileTarget(path: "--help")]))
        #expect(try parse(["-w", "--", "-f:3"]) == open([FileTarget(path: "-f", line: 3)], wait: true))
    }

    @Test(arguments: [["-x"], ["--wat", "f"], ["-"], ["-wv", "f"], ["+12"], ["f", "+3"], ["--wait"], ["-w", "--view"]])
    func usageErrors(arguments: [String]) {
        #expect(throws: CLIUsageError.self) { try parse(arguments) }
    }

    @Test func usageMentionsEveryFlag() {
        for flag in ["--wait", "-w", "--view", "--help", "--version", "+LINE"] {
            #expect(CLICommand.usage().contains(flag))
        }
    }
}
