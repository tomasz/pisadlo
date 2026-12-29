import Darwin
import Darwin.crt_externs
import MachO
import PisadloWire

/// This executable's real path (following the symlink it was installed through).
private let executablePath: String? = {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    var buffer = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buffer, &size) == 0, let resolved = realpath(buffer, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}()

/// One source for both bundles' helper: the file named `brudnopis` serves Brudnopis,
/// under any other name it serves Pisadło.
let isBrudnopis = executablePath?.hasSuffix("/brudnopis") == true
let command = isBrudnopis ? "brudnopis" : "pisadlo"
let appName = isBrudnopis ? "Brudnopis" : "Pisadło"
let bundleIdentifier = isBrudnopis ? Wire.brudnopisBundleIdentifier : Wire.bundleIdentifier

/// Connects to the running app, launching it first if nobody listens.
func connectOrLaunch(socketPath: String) -> Int32 {
    do throws(ClientError) {
        return try Wire.connect(to: socketPath)
    } catch {
        if error == .socketPathTooLong { fail("socket path is too long: \(socketPath)", .unavailable) }
    }

    let (launcher, app) = launchApp()
    // A cold launch takes tens of milliseconds at best, seconds on a busy machine:
    // poll from 2 ms, doubling to 50 ms, for at most 10 s.
    var delay: UInt32 = 2000
    var waited: UInt32 = 0
    var launcherRunning = true
    while waited < 10_000_000 {
        usleep(delay)
        waited += delay
        delay = min(delay * 2, 50000)
        if let descriptor = try? Wire.connect(to: socketPath) { return descriptor }
        if launcherRunning {
            var status: Int32 = 0
            guard waitpid(launcher, &status, WNOHANG) == launcher else { continue }
            launcherRunning = false
            if status != 0 { fail("cannot launch \(app)", .unavailable) }
        }
    }
    fail("\(app) did not start listening within 10 s", .unavailable)
}

/// Starts the app without activating it (it comes forward itself when it shows the
/// document, exactly as when it was already running) and returns the pid of `open`.
///
/// `/usr/bin/open` rather than the Launch Services API: measured with a stub app,
/// the API brings the socket up about 6 ms sooner on a cold launch (38 vs 45 ms),
/// but linking CoreServices costs every warm invocation 0.7 ms.
private func launchApp() -> (launcher: pid_t, app: String) {
    var arguments = ["/usr/bin/open", "-g"]
    let app: String
    if let bundle = appBundlePath() {
        guard access(bundle, F_OK) == 0 else { fail("no app at \(bundle)", .unavailable) }
        arguments += ["-a", bundle]
        app = bundle
    } else {
        arguments += ["-b", bundleIdentifier]
        app = bundleIdentifier
    }
    // `open` does not pass its environment on; the app must listen where we will connect.
    if let socket = getenv(Wire.socketEnvironmentKey), socket.pointee != 0 {
        arguments += ["--env", "\(Wire.socketEnvironmentKey)=\(String(cString: socket))"]
    }
    #if DEBUG
    // End-to-end tests launch the app through the CLI too, and it must not take focus then.
    if getenv("PISADLO_BACKGROUND") != nil { arguments += ["--env", "PISADLO_BACKGROUND=1"] }
    #endif
    arguments += ["--args", Wire.launchedByCLIArgument, "YES"]

    // `open` explains failures on stderr at length; ours is one line, so mute it.
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)

    var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    guard posix_spawn(&pid, arguments[0], &actions, nil, &argv, _NSGetEnviron().pointee) == 0 else {
        fail("cannot launch \(app)", .unavailable)
    }
    return (pid, app)
}

/// `$PISADLO_APP`, or else the bundle this executable sits in (following the
/// symlink it was installed through), or else `nil`: look the app up by bundle id.
private func appBundlePath() -> String? {
    if let override = getenv(Wire.appEnvironmentKey), override.pointee != 0 {
        return String(cString: override)
    }
    guard let executablePath else { return nil }
    let path = Array(executablePath.utf8)
    let marker = Array(".app/Contents/".utf8)
    var start = path.count - marker.count
    while start > 0 {
        if path[start...].starts(with: marker) {
            return String(decoding: path[..<(start + 4)], as: UTF8.self)
        }
        start -= 1
    }
    return nil
}
