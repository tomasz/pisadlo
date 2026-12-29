extension CLICommand {
    public static func usage(command: String = "pisadlo") -> String {
        """
        usage: \(command) [-w|--wait] [--view] [+LINE[:COL]] FILE[:LINE[:COL]] ...
          -w, --wait   wait until the files are closed (for git: core.editor "\(command) --wait")
          --view       open read-only
          --help       show this help
          --version    show the version
        """
    }

    /// Parses the arguments after the program name.
    ///
    /// A position can be given before a file (`+12:3 file`) or after it (`file:12:3`).
    /// File names may themselves contain colons, so `fileExists` is asked first and
    /// an argument that exists as typed always wins over reading a suffix as a position.
    public static func parse(_ arguments: [String], fileExists: (String) -> Bool) throws(CLIUsageError) -> CLICommand {
        var request = OpenRequest()
        var pending: (line: Int?, column: Int?)?
        var optionsEnded = false

        for argument in arguments {
            if !optionsEnded, argument.hasPrefix("-") {
                switch argument {
                case "-w", "--wait": request.wait = true
                case "--view": request.readOnly = true
                case "-h", "--help": return .help
                case "--version": return .version
                case "--": optionsEnded = true
                default: throw CLIUsageError("unknown option: \(argument)")
                }
                continue
            }
            if fileExists(argument) {
                request.files.append(FileTarget(path: argument, line: pending?.line, column: pending?.column))
            } else if argument.hasPrefix("+"), let position = position(argument.dropFirst().split(separator: ":", omittingEmptySubsequences: false)[...]) {
                pending = position
                continue
            } else if let (path, line, column) = splitPosition(argument) {
                request.files.append(FileTarget(path: path, line: line, column: column))
            } else {
                request.files.append(FileTarget(path: argument, line: pending?.line, column: pending?.column))
            }
            pending = nil
        }
        if pending != nil { throw CLIUsageError("+LINE must be followed by a file") }
        if request.wait, request.files.isEmpty { throw CLIUsageError("--wait needs a file") }
        return .open(request)
    }

    /// `["12"]` or `["12", "3"]` as a position. Line 0 means "no position".
    private static func position(_ fields: ArraySlice<Substring>) -> (line: Int?, column: Int?)? {
        guard (1...2).contains(fields.count) else { return nil }
        let numbers = fields.compactMap(Wire.number)
        guard numbers.count == fields.count else { return nil }
        guard numbers[0] > 0 else { return (nil, nil) }
        return (numbers[0], numbers.count == 2 && numbers[1] > 0 ? numbers[1] : nil)
    }

    /// Splits `path:LINE[:COL]` (one trailing colon tolerated, as compilers print it).
    private static func splitPosition(_ argument: String) -> (String, Int?, Int?)? {
        var fields = argument.split(separator: ":", omittingEmptySubsequences: false)[...]
        if fields.count > 2, fields.last == "" { fields.removeLast() }
        for suffixLength in [2, 1] where fields.count > suffixLength {
            guard let position = position(fields.suffix(suffixLength)) else { continue }
            let path = fields.dropLast(suffixLength).joined(separator: ":")
            if !path.isEmpty { return (path, position.line, position.column) }
        }
        return nil
    }
}
