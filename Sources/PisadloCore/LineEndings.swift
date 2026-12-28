private let lineFeed = UInt8(ascii: "\n")
private let carriageReturn = UInt8(ascii: "\r")

extension LineEnding {
    /// The terminator of `text`: CRLF when every line break is one, `nil` when it has
    /// no line breaks, otherwise LF. LF is also the answer for a file that mixes the
    /// two, whose CRs then stay in the text as characters (`TextCodec.decode`).
    public static func detect(in text: String) -> LineEnding? {
        var lf = 0, crlf = 0
        var afterCarriageReturn = false
        for byte in text.utf8 {
            if byte == lineFeed {
                if afterCarriageReturn { crlf += 1 } else { lf += 1 }
            }
            afterCarriageReturn = byte == carriageReturn
        }
        if lf == 0, crlf == 0 { return nil }
        return lf == 0 ? .crlf : .lf
    }

    /// A CRLF file's text as the editor holds it: every CRLF becomes LF. A lone CR is
    /// left alone, so it survives a load/save round trip.
    public static func normalize(_ text: String) -> String {
        guard text.utf8.contains(carriageReturn) else { return text }
        var out: [UInt8] = []
        out.reserveCapacity(text.utf8.count)
        var held = false  // a CR not yet written
        for byte in text.utf8 {
            if held, byte != lineFeed { out.append(carriageReturn) }
            held = byte == carriageReturn
            if !held { out.append(byte) }
        }
        if held { out.append(carriageReturn) }
        return String(decoding: out, as: UTF8.self)
    }

    /// Normalized text with this terminator, as it goes to disk.
    public func apply(to text: String) -> String {
        guard self == .crlf, text.utf8.contains(lineFeed) else { return text }
        var out: [UInt8] = []
        out.reserveCapacity(text.utf8.count + text.utf8.count / 16)
        for byte in text.utf8 {
            if byte == lineFeed, out.last != carriageReturn { out.append(carriageReturn) }
            out.append(byte)
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// Changes made to (normalized) text when it is saved, if the configuration asks for them.
public enum SaveTransform {
    /// Removes spaces and tabs at the end of every line.
    public static func trimmingTrailingWhitespace(_ text: String) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(text.utf8.count)
        var trailing = 0
        for byte in text.utf8 {
            if byte == lineFeed { out.removeLast(trailing) }
            trailing = byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") ? trailing + 1 : 0
            out.append(byte)
        }
        out.removeLast(trailing)
        return String(decoding: out, as: UTF8.self)
    }

    /// Appends a line feed unless the text is empty or already ends with one.
    public static func ensuringFinalNewline(_ text: String) -> String {
        text.isEmpty || text.utf8.last == lineFeed ? text : text + "\n"
    }
}
