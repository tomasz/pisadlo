import Foundation
import PisadloWire
import Testing

/// One of the two debug app bundles `make e2e` builds.
struct FrontEnd: Sendable, CustomTestStringConvertible {
    /// The make target, and the name of the bundled CLI.
    var command: String
    var bundleName: String

    /// The apps named in PISADLO_E2E: `make e2e-<app>` names one, `make e2e` runs each in turn.
    static let all = [
        FrontEnd(command: "pisadlo", bundleName: "Pisadło.app"),
        FrontEnd(command: "brudnopis", bundleName: "Brudnopis.app"),
    ].filter { ProcessInfo.processInfo.environment["PISADLO_E2E"] == $0.command }

    var testDescription: String { bundleName }

    var bundle: URL {
        // <root>/Tests/PisadloE2ETests/Session.swift
        URL(fileURLWithPath: #filePath).appendingPathComponent("../../../build/debug/\(bundleName)").standardizedFileURL
    }
    var cli: URL { bundle.appendingPathComponent("Contents/Helpers/\(command)") }
}

/// A private app instance for one test: its own directory and socket, never the
/// user's. The app runs in background mode (no activation, no alerts).
final class Session {
    let frontEnd: FrontEnd
    let directory: URL
    private var app: Process?
    private static let pgrep = URL(fileURLWithPath: "/usr/bin/pgrep")
    nonisolated(unsafe) static var waits = true // experiment

    private var socket: String { directory.appendingPathComponent("s").path }
    var environment: [String: String] {
        ProcessInfo.processInfo.environment.merging(
            ["PISADLO_SOCKET": socket, "PISADLO_APP": frontEnd.bundle.path, "PISADLO_BACKGROUND": "1"]
        ) { $1 }
    }

    init(_ frontEnd: FrontEnd) throws {
        self.frontEnd = frontEnd
        // Not the real path (/private/var/…): URLs drop /private only while the file exists,
        // and a document is asked for by its path after its file was deleted, too.
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pisadlo-e2e-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    /// Runs `body` with a session and always ends the app afterwards, however it was started.
    static func run(_ frontEnd: FrontEnd, startApp: Bool = true, _ body: (Session) throws -> Void) throws {
        let session = try Session(frontEnd)
        defer { session.stop() }
        if startApp { try session.startApp() }
        try body(session)
    }

    /// Starts the app directly; the cold-launch test lets the CLI do it instead.
    private func startApp() throws {
        let executable = try #require(Bundle(url: frontEnd.bundle)?.executableURL, "no app bundle at \(frontEnd.bundle.path)")
        app = try start(executable, ["-PisadloLaunchedByCLI", "YES"], in: directory, environment: environment)
        try #require(poll { self.automation("app") != nil }, "the app did not start listening")
    }

    private func stop() {
        killApp()
        try? FileManager.default.removeItem(at: directory)
    }

    /// Ends the app without a word, like a crash. Also how every test ends: quitting takes
    /// longer, and asks if a test left something unsaved. Quitting has tests of its own.
    func killApp() {
        // An `open` still under way would start the app again, for this session's socket, and
        // the next session's `open` would then find an app that is running but not listening there.
        if app == nil, Session.waits {
            _ = poll { (try? self.exitCode(of: self.start(Self.pgrep, ["-f", "PISADLO_SOCKET=\(self.socket)"], in: self.directory, environment: [:]))) == 1 }
        }
        guard let pid = app?.processIdentifier ?? automation("app")?["pid"].flatMap({ pid_t($0) }) else { return }
        kill(pid, SIGKILL)
        _ = poll(timeout: 5) { self.app.map { !$0.isRunning } ?? (kill(pid, 0) != 0) }
        app = nil
    }

    func file(_ name: String, _ content: Data) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try content.write(to: url)
        return url
    }

    func file(_ name: String, _ content: String) throws -> URL { try file(name, Data(content.utf8)) }

    // MARK: Processes

    /// Starts the bundled CLI with the session's socket and app.
    func cli(_ arguments: String...) throws -> Process {
        try start(frontEnd.cli, arguments, in: directory, environment: environment)
    }

    func start(
        _ executable: URL, _ arguments: [String], in directory: URL, environment: [String: String], output: Pipe? = nil
    ) throws -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output ?? FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    /// The exit code, once the process ends by itself; a process that does not is killed.
    func exitCode(of process: Process) throws -> Int32 {
        if !poll({ !process.isRunning }) {
            process.terminate()
            Issue.record("\(process.executableURL?.lastPathComponent ?? "process") did not exit")
            throw CancellationError()
        }
        return process.terminationStatus
    }

    // MARK: Automation hook (docs/ARCHITECTURE.md)

    /// One command; the reply's `key=value` fields (a bare value under ""), or `nil`
    /// when the app does not answer or answers with an error.
    @discardableResult
    func automation(_ fields: String...) -> [String: String]? {
        guard let fd = try? Wire.connect(to: socket) else { return nil }
        defer { close(fd) }
        // A stuck app must fail the test, not hang it.
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let request = Array("automation\n\(fields.map(Wire.percentEncode).joined(separator: " "))\nend\n".utf8)
        guard write(fd, request, request.count) == request.count else { return nil }

        var reply: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 16384)
        while !reply.contains(UInt8(ascii: "\n")) {
            let count = read(fd, &buffer, buffer.count)
            guard count > 0 else { break }
            reply += buffer[..<count]
        }
        let words = String(decoding: reply, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard words.first == "ok" else { return nil }
        var values = ["": ""]
        for word in words.dropFirst() {
            let pair = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2 { values[String(pair[0])] = Wire.percentDecode(pair[1]) } else { values[""] = Wire.percentDecode(word) }
        }
        return values
    }

    /// The document showing `file`, or `nil` while there is none.
    func state(_ file: URL) -> [String: String]? { automation("state", file.path) }

    func text(_ file: URL) -> String? { automation("text", file.path)?[""] }

    /// Types `text` and waits until the document shows it as edited.
    func type(_ text: String, in file: URL) throws {
        try #require(automation("type", file.path, text) != nil)
        try #require(poll { self.state(file)?["edited"] == "1" }, "typing did not edit \(file.lastPathComponent)")
    }

    func key(_ chord: String, in file: URL) throws {
        try #require(automation("key", file.path, chord) != nil, "no document for \(file.lastPathComponent)")
    }

    /// Waits until the app shows `file` in the given mode (`wait` or `normal`).
    func opened(_ file: URL, mode: String) throws -> [String: String] {
        try #require(poll { self.state(file)?["mode"] == mode }, "\(file.lastPathComponent) was not opened in \(mode) mode")
        return try #require(state(file))
    }
}

/// Waits for a condition instead of sleeping for a guessed time.
func poll(timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: timeout)
    while !condition() {
        if Date() > deadline { return false }
        usleep(10000)
    }
    return true
}
