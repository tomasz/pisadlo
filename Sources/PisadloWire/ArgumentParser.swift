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
    /// an existing file always wins over reading a suffix as a position.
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
            } else if let (path, line, column) = splitPosition(argument, fileExists: fileExists) {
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
        var numbers: [Int] = []
        for field in fields {
            guard !field.isEmpty, field.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
                  let number = Int(field)
            else { return nil }
            numbers.append(number)
        }
        guard numbers[0] > 0 else { return (nil, nil) }
        return (numbers[0], numbers.count == 2 && numbers[1] > 0 ? numbers[1] : nil)
    }

    /// Splits `path:LINE[:COL]` (one trailing colon tolerated, as compilers print it).
    private static func splitPosition(_ argument: String, fileExists: (String) -> Bool) -> (String, Int?, Int?)? {
        var fields = argument.split(separator: ":", omittingEmptySubsequences: false)[...]
        if fields.count > 2, fields.last == "" { fields.removeLast() }

        func candidate(suffixLength: Int) -> (String, Int?, Int?)? {
            guard fields.count > suffixLength, let position = position(fields.suffix(suffixLength)) else { return nil }
            let path = fields.dropLast(suffixLength).joined(separator: ":")
            return path.isEmpty ? nil : (path, position.line, position.column)
        }
        let short = candidate(suffixLength: 1)
        // `a:5:7` is line 7 of the existing file `a:5` rather than line 5, column 7 of `a`.
        if let short, fileExists(short.0) { return short }
        return candidate(suffixLength: 2) ?? short
    }
}
