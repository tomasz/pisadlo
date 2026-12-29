import Foundation
import PisadloIPC

/// A private directory per test in the per-user temporary directory. Deliberately
/// short: a socket path must fit the 103 bytes of `sockaddr_un`, which `$TMPDIR` may not.
struct Scratch {
    let directory: URL

    init() throws {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        let name = "pisadlo-" + UUID().uuidString.prefix(8)
        let userTemp = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        // The real path (/private/var/…), so that it equals what `getcwd` reports to the CLI.
        guard let real = realpath(userTemp, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    var socketPath: String { directory.appendingPathComponent("s.sock").path }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// A `SocketServer` that records what arrives, standing in for the app.
@MainActor
final class FakeApp {
    let server: SocketServer
    private(set) var requests: [(request: OpenRequest, connection: ClientConnection)] = []
    private(set) var disconnected: [ClientConnection] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []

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
                wake()
            },
            onDisconnect: { [unowned self] connection in
                disconnected.append(connection)
                wake()
            }
        )
    }

    /// Suspends until `condition` holds; it is re-checked after every server event.
    func until(_ condition: () -> Bool) async {
        while !condition() {
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    private func wake() {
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

/// Runs the built `pisadlo` binary, or a copy of it named `command`. `PISADLO_APP` always points at a missing
/// bundle unless given, so no test can launch a real app.
func runCLI(
    _ arguments: [String],
    scratch: Scratch,
    socketPath: String? = nil,
    app: String? = nil,
    currentDirectory: URL? = nil,
    command: String = "pisadlo"
) async throws -> CLIResult {
    // SwiftPM puts executables next to the test bundle.
    let products = Bundle(for: FakeApp.self).bundleURL.deletingLastPathComponent()

    let process = Process()
    process.executableURL = products.appendingPathComponent("pisadlo")
    if command != "pisadlo" {
        // A copy, not a symlink: the CLI goes by the name of the file it really is.
        let copy = scratch.directory.appendingPathComponent(command)
        try FileManager.default.copyItem(at: products.appendingPathComponent("pisadlo"), to: copy)
        process.executableURL = copy
    }
    process.arguments = arguments
    process.currentDirectoryURL = currentDirectory ?? scratch.directory
    var environment = ProcessInfo.processInfo.environment
    environment[Wire.socketEnvironmentKey] = socketPath ?? scratch.socketPath
    environment[Wire.appEnvironmentKey] = app ?? scratch.directory.appendingPathComponent("Missing.app").path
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
    // The CLI prints a few lines at most, far below the pipe buffer, so reading after exit is safe.
    return CLIResult(
        status: process.terminationStatus,
        output: String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
        errors: String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    )
}
