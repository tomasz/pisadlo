import Foundation

/// A file's bytes turned into editable text, with what is needed to turn them back.
public struct DecodedText: Equatable, Sendable {
    /// Line endings normalized to LF, unless the file mixes LF and CRLF: then the
    /// text is as found, so that saving it converts no line.
    public var text: String
    public var encoding: TextEncoding
    /// `nil` when the file has no line breaks to judge from; LF for a mixed file.
    public var lineEnding: LineEnding?
    /// The bytes do not look like text; the document opens read-only.
    public var isBinary: Bool
}

public enum TextCodecError: Error, Equatable, LocalizedError {
    /// The text has characters the file's encoding cannot represent.
    case unrepresentable(String.Encoding)

    public var errorDescription: String? {
        "The text contains characters that the file’s encoding cannot represent."
    }
}

/// Bytes ↔ text. Decoding never fails and never loses bytes: whatever is not
/// valid UTF-8 (or BOM-marked UTF-16) is read as ISO Latin 1, which maps every
/// byte to a character and back.
public enum TextCodec {
    /// Files larger than this open read-only.
    public static let largeFileSize = 10 * 1024 * 1024
    /// Like git: a NUL in the first 8000 bytes means binary.
    static let binarySniffLength = 8000

    private static let utf8Mark = Data([0xEF, 0xBB, 0xBF])
    private static let utf16LittleEndianMark = Data([0xFF, 0xFE])
    private static let utf16BigEndianMark = Data([0xFE, 0xFF])

    public static func decode(_ data: Data) -> DecodedText {
        let (text, encoding) = decodeBytes(data)
        // UTF-16 is full of NUL bytes, so only byte-oriented encodings are sniffed.
        let isBinary = encoding.encoding != .utf16LittleEndian && encoding.encoding != .utf16BigEndian
            && data.prefix(binarySniffLength).contains(0)
        let lineEnding = LineEnding.detect(in: text)
        return DecodedText(
            text: lineEnding == .crlf ? LineEnding.normalize(text) : text,
            encoding: encoding,
            lineEnding: lineEnding,
            isBinary: isBinary
        )
    }

    private static func decodeBytes(_ data: Data) -> (String, TextEncoding) {
        let marked: [(mark: Data, encoding: String.Encoding)] = [
            (utf8Mark, .utf8), (utf16LittleEndianMark, .utf16LittleEndian), (utf16BigEndianMark, .utf16BigEndian),
        ]
        for (mark, encoding) in marked where data.starts(with: mark) {
            let body = data.dropFirst(mark.count)
            // Accept only an exact round trip (no odd length, no repaired surrogates).
            if let text = String(data: body, encoding: encoding), text.data(using: encoding) == Data(body) {
                return (text, TextEncoding(encoding: encoding, hasByteOrderMark: true))
            }
        }
        if let text = String(data: data, encoding: .utf8) {
            return (text, TextEncoding())
        }
        let text = String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
        return (text, TextEncoding(encoding: .isoLatin1))
    }

    /// `text` is text as `decode` gives it; the result has the file's line endings, encoding and BOM.
    public static func encode(_ text: String, encoding: TextEncoding, lineEnding: LineEnding) throws -> Data {
        guard let body = lineEnding.apply(to: text).data(using: encoding.encoding) else {
            throw TextCodecError.unrepresentable(encoding.encoding)
        }
        guard encoding.hasByteOrderMark else { return body }
        switch encoding.encoding {
        case .utf8: return utf8Mark + body
        case .utf16LittleEndian: return utf16LittleEndianMark + body
        case .utf16BigEndian: return utf16BigEndianMark + body
        default: return body
        }
    }
}
