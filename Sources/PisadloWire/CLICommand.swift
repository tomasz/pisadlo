/// The parsed `pisadlo` command line:
/// `pisadlo [-w|--wait] [--view] [--help] [--version] [+LINE[:COL]] FILE[:LINE[:COL]] ...`
public enum CLICommand: Equatable, Sendable {
    case help
    case version
    /// Paths are as typed; the CLI makes them absolute before sending.
    case open(OpenRequest)
}

/// A malformed command line; reported on stderr with `ExitCode.usage`.
public struct CLIUsageError: Error, Equatable, Sendable {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }
}
