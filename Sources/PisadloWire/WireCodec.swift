/// A request or reply that does not follow the wire protocol.
public enum WireError: Error, Equatable, Sendable {
    /// The peer speaks another protocol version; carries its header line.
    case unsupportedVersion(String)
    case malformed(String)
}

extension Wire {
    private static let hexDigits = Array("0123456789ABCDEF".utf8)

    /// Encodes every byte outside `A-Za-z0-9-._~/` as `%XX`, so the result has
    /// no spaces or newlines and can be one field of a line.
    public static func percentEncode(_ string: String) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(string.utf8.count)
        for byte in string.utf8 {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"), UInt8(ascii: "/"):
                out.append(byte)
            default:
                out.append(UInt8(ascii: "%"))
                out.append(hexDigits[Int(byte >> 4)])
                out.append(hexDigits[Int(byte & 0x0F)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// `nil` for a truncated or non-hex escape, an encoded NUL, or bytes that are not UTF-8.
    public static func percentDecode(_ string: some StringProtocol) -> String? {
        var out: [UInt8] = []
        var bytes = string.utf8.makeIterator()
        while let byte = bytes.next() {
            guard byte == UInt8(ascii: "%") else {
                out.append(byte)
                continue
            }
            guard let high = bytes.next().flatMap(hexValue), let low = bytes.next().flatMap(hexValue) else {
                return nil
            }
            let decoded = high << 4 | low
            guard decoded != 0 else { return nil }
            out.append(decoded)
        }
        return String(validating: out, as: UTF8.self)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        default: nil
        }
    }

    /// A non-negative decimal field; rejects signs, spaces and overflow.
    fileprivate static func number(_ field: Substring) -> Int? {
        guard !field.isEmpty, field.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else {
            return nil
        }
        return Int(field)
    }
}

extension OpenRequest {
    /// Last line of every request; a reader has the whole request once it has seen `"\nend\n"`.
    public static let terminator = "end"

    /// The request as wire text: header, `open` line, one `file` line each, `end`.
    public func encoded() -> String {
        var text = "pisadlo \(Wire.version)\nopen"
        if wait { text += " wait" }
        if readOnly { text += " view" }
        text += "\n"
        for file in files {
            text += "file \(file.line ?? 0) \(file.column ?? 0) \(Wire.percentEncode(file.path))\n"
        }
        return text + Self.terminator + "\n"
    }

    /// Parses a complete request (everything up to and including the `end` line).
    public init(decoding text: String) throws(WireError) {
        var lines = text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            .map { Substring($0) }[...]
        guard let header = lines.popFirst() else { throw .malformed("empty request") }
        guard header == "pisadlo \(Wire.version)" else {
            throw header.hasPrefix("pisadlo ") ? .unsupportedVersion(String(header)) : .malformed("bad header")
        }
        guard let command = lines.popFirst()?.split(separator: " ", omittingEmptySubsequences: false),
              command.first == "open"
        else { throw .malformed("expected open") }

        self.init()
        for flag in command.dropFirst() {
            switch flag {
            case "wait": wait = true
            case "view": readOnly = true
            default: throw .malformed("unknown flag \(flag)")
            }
        }
        while let line = lines.popFirst() {
            if line == Self.terminator { return }
            let fields = line.split(separator: " ", omittingEmptySubsequences: false)
            guard fields.count == 4, fields[0] == "file",
                  let lineNumber = Wire.number(fields[1]), let column = Wire.number(fields[2]),
                  let path = Wire.percentDecode(fields[3]), path.hasPrefix("/")
            else { throw .malformed("bad file line") }
            files.append(FileTarget(
                path: path,
                line: lineNumber == 0 ? nil : lineNumber,
                column: lineNumber == 0 || column == 0 ? nil : column
            ))
        }
        throw .malformed("missing end")
    }
}

extension ServerMessage {
    /// The message as one wire line, including its newline.
    public func encoded() -> String {
        switch self {
        case .accepted: "ok\n"
        case .closed(let index, let outcome): "closed \(index) \(outcome.rawValue)\n"
        case .failed(let message): "error \(Wire.percentEncode(message))\n"
        }
    }

    /// Parses one line, without its newline.
    public init(line: some StringProtocol) throws(WireError) {
        let fields = line.split(separator: " ", omittingEmptySubsequences: false)
        switch (fields.first, fields.count) {
        case ("ok", 1):
            self = .accepted
        case ("closed", 3):
            guard let index = Wire.number(Substring(fields[1])), let outcome = CloseOutcome(rawValue: String(fields[2]))
            else { throw .malformed("bad closed line") }
            self = .closed(index: index, outcome: outcome)
        case ("error", 2):
            guard let message = Wire.percentDecode(fields[1]) else { throw .malformed("bad error line") }
            self = .failed(message: message)
        default:
            throw .malformed("unknown reply")
        }
    }
}
