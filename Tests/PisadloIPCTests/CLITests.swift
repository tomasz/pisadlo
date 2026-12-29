import Foundation
import PisadloIPC
import Testing

/// The built `pisadlo` binary against a `SocketServer` standing in for the app.
/// No real app is ever launched: `PISADLO_APP` points at something that is not one.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct CLITests {
    let scratch: Scratch

    init() throws {
        scratch = try Scratch()
    }

    @Test func helpAndVersion() async throws {
        let help = try await runCLI(["--help"], scratch: scratch)
        #expect(help.status == 0)
        #expect(help.output.hasPrefix("usage: pisadlo"))
        #expect(help.errors.isEmpty)

        let version = try await runCLI(["--version"], scratch: scratch)
        #expect(version.status == 0)
        #expect(version.output == "pisadlo \(Wire.productVersion)\n")
    }

    @Test func theFileNamedBrudnopisServesBrudnopis() async throws {
        let result = try await runCLI(["--bogus"], scratch: scratch, command: "brudnopis")
        #expect(result.status == 2)
        #expect(result.errors.hasPrefix("brudnopis: "))
        #expect(result.errors.contains("usage: brudnopis"))
    }

    @Test(arguments: [["--bogus"], ["--wait"], ["+12"]])
    func usageErrorExitsWith2(arguments: [String]) async throws {
        let result = try await runCLI(arguments, scratch: scratch)

        #expect(result.status == 2)
        #expect(result.errors.hasPrefix("pisadlo: "))
        #expect(result.errors.contains("usage: pisadlo"))
        #expect(result.output.isEmpty)
    }

    @Test func missingAppExitsWith3WithoutWaiting() async throws {
        let start = ContinuousClock.now
        let result = try await runCLI(["file.txt"], scratch: scratch)

        #expect(result.status == 3)
        #expect(result.errors == "pisadlo: no app at \(scratch.directory.path)/Missing.app\n")
        // It must not sit through the 10 s connect retry.
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func appThatCannotBeLaunchedExitsWith3() async throws {
        // An existing directory that is not an application: `open` refuses it.
        let result = try await runCLI(["file.txt"], scratch: scratch, app: scratch.directory.path)

        #expect(result.status == 3)
        #expect(result.errors == "pisadlo: cannot launch \(scratch.directory.path)\n")
    }

    @Test func overlongSocketPathExitsWith3() async throws {
        let path = scratch.directory.appendingPathComponent(String(repeating: "x", count: 120)).path
        let result = try await runCLI(["file.txt"], scratch: scratch, socketPath: path)

        #expect(result.status == 3)
        #expect(result.errors == "pisadlo: socket path is too long: \(path)\n")
    }

    @Test func sendsAbsolutePathsAndPositions() async throws {
        let app = try FakeApp(socketPath: scratch.socketPath)
        let existing = scratch.directory.appendingPathComponent("has:12")
        try Data().write(to: existing)

        let result = try await runCLI(
            ["--view", "+3:4", "notes/zażółć gęślą.txt", "new.txt:7", "has:12", "/abs/elsewhere:5:6"],
            scratch: scratch
        )

        #expect(result.status == 0)
        #expect(result.errors.isEmpty)
        let directory = scratch.directory.path
        #expect(app.requests.map(\.request) == [OpenRequest(
            files: [
                FileTarget(path: "\(directory)/notes/zażółć gęślą.txt", line: 3, column: 4),
                FileTarget(path: "\(directory)/new.txt", line: 7),
                FileTarget(path: "\(directory)/has:12"),
                FileTarget(path: "/abs/elsewhere", line: 5, column: 6),
            ],
            readOnly: true
        )])
    }

    /// `link/..` is the parent of what the link points to, as for every other command.
    @Test func parentDirectoriesAreResolvedAfterSymbolicLinks() async throws {
        let app = try HeadlessApp(socketPath: scratch.socketPath)
        let inner = scratch.directory.appendingPathComponent("outer/inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: scratch.directory.appendingPathComponent("link"), withDestinationURL: inner)
        try Data("right\n".utf8).write(to: scratch.directory.appendingPathComponent("outer/file.txt"))

        #expect(try await runCLI(["link/../file.txt"], scratch: scratch).status == 0)
        #expect(app.opened.map(\.document.text) == ["right\n"])
    }

    @Test func noArgumentsSendsAnEmptyRequest() async throws {
        let app = try FakeApp(socketPath: scratch.socketPath)

        #expect(try await runCLI([], scratch: scratch).status == 0)
        #expect(app.requests.map(\.request) == [OpenRequest()])
    }

    /// Runs `pisadlo --wait a b` and lets `whenWaiting` play the app once the request is in.
    private func waitRun(_ whenWaiting: (FakeApp, ClientConnection) -> Void) async throws -> CLIResult {
        let app = try FakeApp(socketPath: scratch.socketPath)
        async let result = runCLI(["--wait", "a", "b"], scratch: scratch)
        await app.until { app.requests.count == 1 }
        #expect(app.requests[0].request.wait)
        whenWaiting(app, app.requests[0].connection)
        return try await result
    }

    @Test func waitExitsWith0WhenEveryFileFinished() async throws {
        let result = try await waitRun { _, connection in
            connection.send(.closed(index: 0, outcome: .finished))
            connection.send(.closed(index: 1, outcome: .finished))
            connection.finish()
        }

        #expect(result.status == 0)
        #expect(result.errors.isEmpty)
    }

    @Test func waitExitsWith1WhenAFileWasAborted() async throws {
        let result = try await waitRun { _, connection in
            connection.send(.closed(index: 1, outcome: .aborted))
            connection.send(.closed(index: 0, outcome: .finished))
            connection.finish()
        }

        #expect(result.status == 1)
        #expect(result.errors.isEmpty)
    }

    @Test func waitExitsWith1WhenTheAppGoesAway() async throws {
        let result = try await waitRun { app, connection in
            connection.send(.closed(index: 0, outcome: .finished))
            app.server.stop()
        }

        #expect(result.status == 1)
        #expect(result.errors == "pisadlo: lost the connection to Pisadło\n")
    }

    @Test func rejectionExitsWith3() async throws {
        let app = try FakeApp(socketPath: scratch.socketPath, accept: false)

        async let result = runCLI(["file.txt"], scratch: scratch)
        await app.until { app.requests.count == 1 }
        app.requests[0].connection.send(.failed(message: "unsupported protocol version: pisadlo 1"))
        app.requests[0].connection.finish()

        #expect(try await result.status == 3)
        #expect(try await result.errors == "pisadlo: Pisadło refused the request: unsupported protocol version: pisadlo 1\n")
    }
}
