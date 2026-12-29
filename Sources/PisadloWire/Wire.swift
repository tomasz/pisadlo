/// The line-based protocol spoken between the CLI (`pisadlo`, `brudnopis`) and its
/// running app over a per-user unix domain socket. Format and examples: docs/ARCHITECTURE.md.
///
/// This module must stay free of Foundation: the CLI links only it, and loading
/// Foundation costs about 0.9 ms of a 3 ms process start (measured, arm64, macOS 27).
public enum Wire {
    /// Sent as the first line of every request (`pisadlo 1`); the app rejects other versions.
    public static let version = 1

    /// File name of Pisadło's socket inside the per-user cache directory
    /// (`confstr(_CS_DARWIN_USER_CACHE_DIR)`; why not the temporary one: `socketPath`).
    /// Each app's is its bundle id plus `.sock`.
    public static let socketFileName = bundleIdentifier + ".sock"

    /// Environment variable overriding the socket path (tests).
    public static let socketEnvironmentKey = "PISADLO_SOCKET"

    /// Environment variable overriding the app bundle the CLI launches (tests).
    public static let appEnvironmentKey = "PISADLO_APP"

    /// Reported by `pisadlo --version`; the app bundle's Info.plist must agree.
    public static let productVersion = "0.1.0"

    /// Bundle id of Pisadło (AppKit); the CLI's last resort for finding the app.
    public static let bundleIdentifier = "io.cudz.pisadlo"

    /// Bundle id of Brudnopis (SwiftUI).
    public static let brudnopisBundleIdentifier = "io.cudz.brudnopis"

    /// Passed (followed by `YES`) to an app the CLI launches, so it lands in the
    /// argument domain of `UserDefaults`: a request follows at once, so the app
    /// should not open its own untitled window.
    public static let launchedByCLIArgument = "-PisadloLaunchedByCLI"
}

/// One file to open, optionally at a position. Lines and columns are 1-based.
public struct FileTarget: Equatable, Sendable {
    /// Absolute path; the CLI resolves relative paths before sending. The file need not exist.
    public var path: String
    public var line: Int?
    public var column: Int?

    public init(path: String, line: Int? = nil, column: Int? = nil) {
        self.path = path
        self.line = line
        self.column = column
    }
}

/// What the CLI asks the app to do. No files means "come forward with an untitled document".
public struct OpenRequest: Equatable, Sendable {
    public var files: [FileTarget]
    /// Keep the connection open and report each file's `CloseOutcome`.
    public var wait: Bool
    /// `--view`: open read-only.
    public var readOnly: Bool

    public init(files: [FileTarget] = [], wait: Bool = false, readOnly: Bool = false) {
        self.files = files
        self.wait = wait
        self.readOnly = readOnly
    }
}

/// How a document opened in wait mode ended.
public enum CloseOutcome: String, Equatable, Sendable {
    /// Closed with nothing unsaved (Cmd+Return, or Cmd+W on a clean document).
    case finished
    /// Closed discarding the edit (Esc, Cmd+W with unsaved changes, app quit).
    case aborted
}

/// Messages from the app to the CLI.
public enum ServerMessage: Equatable, Sendable {
    /// The request was understood; without `wait` the CLI exits now.
    case accepted
    /// The file at `index` in the request's `files` was closed.
    case closed(index: Int, outcome: CloseOutcome)
    /// The request was rejected; `message` is shown to the user.
    case failed(message: String)
}

/// Exit statuses of the command.
public enum ExitCode: Int32, Sendable {
    case success = 0
    /// A waited document was aborted, or the app went away while waiting. Git aborts on this.
    case aborted = 1
    /// Bad command-line arguments.
    case usage = 2
    /// The app could not be launched or reached.
    case unavailable = 3
}
