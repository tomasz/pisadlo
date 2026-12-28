import Darwin
import PisadloWire

// The whole `pisadlo` command. Kept free of Foundation: see `Wire`.

func fail(_ message: String, _ code: ExitCode) -> Never {
    // Not `fputs(…, stderr)`: Swift's `stderr` comes from an overlay library (see `Client.swift`).
    let line = Array("pisadlo: \(message)\n".utf8)
    _ = write(STDERR_FILENO, line, line.count)
    exit(code.rawValue)
}

/// The app resolves `.` and `..`; symlinks are deliberately left alone.
func absolute(_ path: String) -> String {
    if path.hasPrefix("/") { return path }
    guard let buffer = getcwd(nil, 0) else { fail("cannot determine the current directory", .unavailable) }
    defer { free(buffer) }
    let directory = String(cString: buffer)
    return directory + (directory.hasSuffix("/") ? "" : "/") + path
}

/// A function rather than top-level code, which is main-actor isolated and would
/// make the CLI load the concurrency runtime.
func run() -> Never {
    var request: OpenRequest
    do throws(CLIUsageError) {
        switch try CLICommand.parse(Array(CommandLine.arguments.dropFirst()), fileExists: { access($0, F_OK) == 0 }) {
        case .help:
            print(CLICommand.usage)
            exit(ExitCode.success.rawValue)
        case .version:
            print("pisadlo \(Wire.productVersion)")
            exit(ExitCode.success.rawValue)
        case .open(let parsed):
            request = parsed
        }
    } catch {
        fail("\(error.message)\n\(CLICommand.usage)", .usage)
    }
    for index in request.files.indices {
        request.files[index].path = absolute(request.files[index].path)
    }

    let connection = connectOrLaunch(socketPath: Wire.socketPath())
    do throws(ClientError) {
        let outcomes = try Wire.perform(request, on: connection)
        exit((outcomes.allSatisfy { $0 == .finished } ? ExitCode.success : .aborted).rawValue)
    } catch {
        switch error {
        case .disconnected: fail("lost the connection to Pisadło", .aborted)
        case .rejected(let message): fail("Pisadło refused the request: \(message)", .unavailable)
        case .badReply(let line): fail("unexpected reply from Pisadło: \(line)", .unavailable)
        case .socketPathTooLong, .connectFailed: fail("cannot reach Pisadło", .unavailable)
        }
    }
}

run()
