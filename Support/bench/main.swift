import CoreGraphics
import Foundation

// Compares two builds from the outside, as a user meets them, so neither carries any
// benchmark code: compare.sh builds both and compiles this file once with each one's core.
//
//   benchmark <baseline build directory> <build directory> <rounds>  prints the comparison
//   benchmark core                                                   times the core it is compiled with
//
// The builds take turns run by run on the same machine, and what is judged is the change
// from one run to the one beside it: a machine's noise comes in spells, which hit both.

func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6 }

func fail(_ message: String) -> Never {
    fputs("benchmark: \(message)\n", stderr)
    exit(2)
}

// MARK: The core

@inline(never) @_optimize(none) func keep<Value>(_ value: Value) {}

func timeCore() {
    func time(_ name: String, times: Int, _ body: () -> Void) {
        let start = now()
        for _ in 0..<times { body() }
        print("\(name)\t\((now() - start) / Double(times))")
    }
    for (size, lines, times) in [("1 KB", 16, 1000), ("1 MB", 16 * 1024, 4)] {
        let text = String(repeating: "    The quick brown fox jumps over the lazy dog, again and again.\n", count: lines)
        let lf = Data(text.utf8), crlf = Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        let string = NSMutableString(string: text)
        time("decode, LF, \(size)", times: times) { keep(TextCodec.decode(lf)) }
        time("decode, CRLF, \(size)", times: times) { keep(TextCodec.decode(crlf)) }
        time("detect indentation, \(size)", times: times) { keep(Indentation.detect(in: text)) }
        time("number the last line, \(size)", times: times) {
            var index = LineIndex()
            keep(index.lineNumber(at: string.length, in: string))
        }
        time("line and column at the end, \(size)", times: times) {
            keep(TextPosition.lineAndColumn(in: string, utf16Offset: string.length))
        }
    }
    let file = URL(fileURLWithPath: #filePath)
    time("resolve .editorconfig", times: 100) { keep(EditorConfigProperties.resolve(for: file, fileSystem: LocalFileSystem())) }
}

// MARK: The command and the apps

func spawn(_ arguments: [String], output: Int32) -> pid_t {
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO)
    var argv = arguments.map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    guard posix_spawn(&pid, arguments[0], &actions, nil, &argv, environ) == 0 else { fail("cannot run \(arguments[0])") }
    return pid
}

let null = open("/dev/null", O_WRONLY)

func timeCommand(_ arguments: [String]) -> Double {
    let start = now()
    var status: Int32 = 0
    waitpid(spawn(arguments, output: null), &status, 0)
    guard status == 0 else { fail("\(arguments) failed") }
    return now() - start
}

/// The app's windows on screen, as the window server sees them: window number to process.
func windows(of app: String) -> [Int: pid_t] {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
    return all.reduce(into: [:]) { found, window in
        guard window[kCGWindowOwnerName] as? String == app, window[kCGWindowLayer] as? Int == 0,
              let number = window[kCGWindowNumber] as? Int, let pid = window[kCGWindowOwnerPID] as? pid_t else { return }
        found[number] = pid
    }
}

/// From starting the command to a new window on screen. The command waits, as git's editor
/// does, and is then killed: that leaves an ordinary document, which the next wait request
/// for the same file replaces by a new window.
func openWindow(_ bundle: String, _ file: String) -> (time: Double, app: pid_t) {
    let app = String(bundle.split(separator: "/").last!.dropLast(4))
    let command = app == "Brudnopis" ? "brudnopis" : "pisadlo"
    let before = windows(of: app)
    let start = now()
    let client = spawn(["\(bundle)/Contents/Helpers/\(command)", "--wait", file], output: null)
    while true {
        if let new = windows(of: app).first(where: { before[$0.key] == nil }) {
            let time = now() - start
            kill(client, SIGKILL)
            waitpid(client, nil, 0)
            usleep(100_000)  // the app notices, and finishes what it deferred
            return (time, new.value)
        }
        guard now() - start < 20_000 else { fail("\(bundle) shows no window for \(file)") }
        usleep(200)
    }
}

func quit(_ app: pid_t) {
    kill(app, SIGKILL)
    while kill(app, 0) == 0 { usleep(1000) }
}

func runCore(_ benchmark: String) -> [(String, Double)] {
    var pipe: [Int32] = [0, 0]
    Darwin.pipe(&pipe)
    let core = spawn([benchmark, "core"], output: pipe[1])
    close(pipe[1])
    let output = FileHandle(fileDescriptor: pipe[0], closeOnDealloc: true).readDataToEndOfFile()
    waitpid(core, nil, 0)
    return String(decoding: output, as: UTF8.self).split(separator: "\n").map {
        let fields = $0.split(separator: "\t")
        return (String(fields[0]), Double(fields[1])!)
    }
}

// MARK: The comparison

func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

struct Comparison {
    /// Milliseconds, of the baseline and of this build.
    var times: [[Double]] = [[], []]
    /// Per cent, one per round: the median over the round's neighbouring runs.
    var changes: [Double] = []
}

var names: [String] = []
var comparisons: [String: Comparison] = [:]

/// Runs side 0 (the baseline) and side 1 in turns; who goes first alternates.
func takeTurns(_ times: Int, round: Int, _ run: (_ side: Int) -> [(String, Double)]) {
    var changes: [String: [Double]] = [:]
    for turn in round..<(round + times) {
        var results: [[(String, Double)]] = [[], []]
        for side in turn % 2 == 0 ? [0, 1] : [1, 0] { results[side] = run(side) }
        // Round 0 warms the caches up.
        for ((name, old), (_, new)) in zip(results[0], results[1]) where round > 0 {
            if comparisons[name] == nil { names.append(name) }
            comparisons[name, default: Comparison()].times[0].append(old)
            comparisons[name]!.times[1].append(new)
            changes[name, default: []].append((new / old - 1) * 100)
        }
    }
    for (name, values) in changes { comparisons[name]!.changes.append(median(values)) }
}

func compare(_ builds: [String], rounds: Int) {
    let directory = NSTemporaryDirectory() + "pisadlo-bench-\(getpid())"
    try! FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: directory) }
    let (message, large) = ("\(directory)/COMMIT_EDITMSG", "\(directory)/1mb.txt")
    try! "Subject line\n\nBody.\n".write(toFile: message, atomically: false, encoding: .utf8)
    try! String(repeating: "The quick brown fox jumps over the lazy dog, again and again and again.\n", count: 14_563)
        .write(toFile: large, atomically: false, encoding: .utf8)
    unsetenv("PISADLO_APP")
    let hasCore = access("\(builds[0])/benchmark", X_OK) == 0

    for round in 0...rounds {
        fputs("round \(round) of \(rounds)\n", stderr)
        for app in ["Pisadło", "Brudnopis"] {
            var running: [pid_t] = [0, 0]
            func time(_ side: Int, _ file: String) -> Double {
                setenv("PISADLO_SOCKET", "\(directory)/\(side)", 1)
                let (time, pid) = openWindow("\(builds[side])/\(app).app", file)
                if running[side] != 0, running[side] != pid { fail("\(app) did not stay running") }
                running[side] = pid
                return time
            }
            takeTurns(1, round: round) { [("\(app), launch", time($0, message))] }
            takeTurns(3, round: round) { [("\(app), running, commit message", time($0, message))] }
            takeTurns(3, round: round) { [("\(app), running, 1 MB", time($0, large))] }
            running.forEach(quit)
            usleep(300_000)  // Launch Services notices
        }
        takeTurns(21, round: round) { [("pisadlo --version", timeCommand(["\(builds[$0])/Pisadło.app/Contents/Helpers/pisadlo", "--version"]))] }
        if hasCore { takeTurns(5, round: round) { runCore("\(builds[$0])/benchmark") } }
    }
    if !hasCore { print("\nThe baseline's core has another API and is not compared.") }
}

/// Prints the table; true if something got slower.
func report(rounds: Int) -> Bool {
    print("\n| | baseline, ms | this, ms | change | 99.7 % interval | |\n| --- | ---: | ---: | ---: | ---: | --- |")
    var regressed = false
    for name in names {
        let comparison = comparisons[name]!
        // The sign test's interval for the median: it assumes nothing about how the noise is distributed.
        let changes = comparison.changes.sorted()
        let rank = max(0, Int(Double(rounds) / 2 - 1.5 * Double(rounds).squareRoot()))
        let (low, high) = (changes[rank], changes[rounds - 1 - rank])
        if low > 0 { regressed = true }
        let cells = comparison.times.map { times in
            let sorted = times.sorted()
            return String(format: "%.3g ± %.2g", median(times), (sorted[times.count * 3 / 4] - sorted[times.count / 4]) / 2)
        }
        print("| \(name) | \(cells[0]) | \(cells[1]) |", String(format: "%+.1f %% | %+.1f … %+.1f |", median(changes), low, high),
              low > 0 ? "**slower** |" : high < 0 ? "faster |" : "|")
    }
    print("\nMedian ± half the interquartile range. The change is the median of \(rounds) rounds.")
    return regressed
}

let arguments = CommandLine.arguments
if arguments.dropFirst() == ["core"] {
    timeCore()
} else if arguments.count == 4, let rounds = Int(arguments[3]), rounds >= 10 {
    // Fewer than 10 rounds cannot give the interval its 99.7 %.
    compare(Array(arguments[1...2]), rounds: rounds)
    exit(report(rounds: rounds) ? 1 : 0)
} else {
    fail("usage: benchmark <baseline build> <build> <rounds, at least 10> | benchmark core")
}
