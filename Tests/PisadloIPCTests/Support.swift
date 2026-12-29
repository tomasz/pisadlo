import Foundation
import PisadloIPC

/// A private directory per test, removed when the suite instance that owns it goes.
/// Deliberately short: a socket path must fit the 103 bytes of `sockaddr_un`, and
/// `temporaryDirectory` is the per-user directory whatever `$TMPDIR` says.
final class Scratch: Sendable {
    let directory: URL

    init() throws {
        // The real path (/private/var/…), so that it equals what `getcwd` reports to the CLI.
        guard let real = realpath(FileManager.default.temporaryDirectory.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("pisadlo-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    var socketPath: String { directory.appendingPathComponent("s.sock").path }
}

/// A `SocketServer` that records what arrives, standing in for the app.
@MainActor
final class FakeApp {
    let server: SocketServer
    private(set) var requests: [(request: OpenRequest, connection: ClientConnection)] = []
    private(set) var disconnected: [ClientConnection] = []
    private let changes = Changes()

    /// - Parameter accept: answer `ok` to every request, and finish those that do not wait.
    init(socketPath: String, accept: Bool = true) throws {
        server = SocketServer(path: socketPath)
        try server.start(
            onRequest: { [unowned self] request, connection in
                requests.append((request, connection))
                if accept {
                    connection.send(.accepted)
                    if !request.wait { connection.finish() }
                }
                changes.notify()
            },
            onDisconnect: { [unowned self] connection in
                disconnected.append(connection)
                changes.notify()
            }
        )
    }

    /// Suspends until `condition` holds; it is re-checked after every server event.
    func until(_ condition: () -> Bool) async {
        await changes.until(condition)
    }
}

/// Waiting for a condition that only changes with a `notify()`.
@MainActor
final class Changes {
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func until(_ condition: () -> Bool) async {
        while !condition() {
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    func notify() {
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume() }
    }
}

/// Runs the blocking client on its own thread: the server under test lives on the main actor.
func perform(_ request: OpenRequest, socketPath: String) async -> Result<[CloseOutcome], ClientError> {
    await withCheckedContinuation { continuation in
        Thread.detachNewThread {
            do throws(ClientError) {
                let descriptor = try Wire.connect(to: socketPath)
                defer { close(descriptor) }
                continuation.resume(returning: .success(try Wire.perform(request, on: descriptor)))
            } catch {
                continuation.resume(returning: .failure(error))
            }
        }
    }
}

struct CLIResult {
    var status: Int32
    var output: String
    var errors: String
}

/// SwiftPM puts executables next to the test bundle.
let builtCLI = Bundle(for: FakeApp.self).bundleURL.deletingLastPathComponent().appendingPathComponent("pisadlo")

/// What the environment of a CLI under test has to say. `PISADLO_APP` always points at a missing
/// bundle unless given, so no test can launch a real app.
func cliEnvironment(_ scratch: Scratch, socketPath: String? = nil, app: String? = nil) -> [String: String] {
    [
        Wire.socketEnvironmentKey: socketPath ?? scratch.socketPath,
        Wire.appEnvironmentKey: app ?? scratch.directory.appendingPathComponent("Missing.app").path,
    ]
}

/// Runs the built `pisadlo` binary, or a copy of it named `command`.
func runCLI(
    _ arguments: [String],
    scratch: Scratch,
    socketPath: String? = nil,
    app: String? = nil,
    command: String = "pisadlo"
) async throws -> CLIResult {
    var executable = builtCLI
    if command != "pisadlo" {
        // A copy, not a symlink: the CLI goes by the name of the file it really is.
        executable = scratch.directory.appendingPathComponent(command)
        try FileManager.default.copyItem(at: builtCLI, to: executable)
    }
    return try await run(
        executable, arguments, in: scratch.directory,
        environment: ProcessInfo.processInfo.environment.merging(cliEnvironment(scratch, socketPath: socketPath, app: app)) { $1 }
    )
}

/// Runs a process to its end, off the main actor's back: the server under test lives there.
func run(
    _ executable: URL, _ arguments: [String], in directory: URL, environment: [String: String]
) async throws -> CLIResult {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.currentDirectoryURL = directory
    process.environment = environment
    let output = Pipe()
    let errors = Pipe()
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = errors

    await withCheckedContinuation { continuation in
        process.terminationHandler = { _ in continuation.resume() }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            continuation.resume()
        }
    }
    guard !process.isRunning, process.processIdentifier != 0 else { throw CocoaError(.fileNoSuchFile) }
    // The CLI and git print a few lines at most, far below the pipe buffer, so reading after exit is safe.
    return CLIResult(
        status: process.terminationStatus,
        output: String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
        errors: String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    )
}
