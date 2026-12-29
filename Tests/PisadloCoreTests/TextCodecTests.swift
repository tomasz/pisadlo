import Foundation
import PisadloCore
import Testing

@Suite struct TextCodecTests {
    static let utf8 = TextEncoding()
    static let utf8BOM = TextEncoding(hasByteOrderMark: true)
    static let utf16LE = TextEncoding(encoding: .utf16LittleEndian, hasByteOrderMark: true)
    static let utf16BE = TextEncoding(encoding: .utf16BigEndian, hasByteOrderMark: true)
    static let latin1 = TextEncoding(encoding: .isoLatin1)

    @Test(arguments: [
        ([], "", utf8),
        (Array("hello\n".utf8), "hello\n", utf8),
        (Array("Pisadło 👍\n".utf8), "Pisadło 👍\n", utf8),
        ([0xEF, 0xBB, 0xBF] + Array("bom\n".utf8), "bom\n", utf8BOM),
        ([0xEF, 0xBB, 0xBF], "", utf8BOM),
        ([0xFF, 0xFE, 0x68, 0x00, 0x69, 0x00], "hi", utf16LE),
        ([0xFE, 0xFF, 0x00, 0x68, 0x00, 0x69], "hi", utf16BE),
        ([0xFF, 0xFE, 0x42, 0x01], "ł", utf16LE),
        ([0xFF, 0xFE, 0x3D, 0xD8, 0x4D, 0xDC], "👍", utf16LE),
        // Not UTF-8: read as Latin 1.
        ([0x63, 0x61, 0x66, 0xE9], "café", latin1),
        ([0xC3], "Ã", latin1),
        ([0xED, 0xA0, 0x80], "í\u{A0}\u{80}", latin1),  // a UTF-8-encoded surrogate
        ([0xFF, 0xFE, 0x68], "ÿþh", latin1),  // UTF-16 BOM, odd length
        ([0xFF, 0xFE, 0x3D, 0xD8], "ÿþ=Ø", latin1),  // UTF-16 BOM, lone surrogate
        ([0xEF, 0xBB, 0xBF, 0xFF], "ï»¿ÿ", latin1),  // UTF-8 BOM, invalid body
    ] as [([UInt8], String, TextEncoding)])
    func decoding(bytes: [UInt8], text: String, encoding: TextEncoding) throws {
        let decoded = TextCodec.decode(Data(bytes))
        #expect(decoded.text == text)
        #expect(decoded.encoding == encoding)
        #expect(!decoded.isBinary)
        // Whatever it was read as, writing it back gives the same bytes.
        let lineEnding = decoded.lineEnding ?? .lf
        #expect(try TextCodec.encode(decoded.text, encoding: decoded.encoding, lineEnding: lineEnding) == Data(bytes))
    }

    @Test func everyByteValueSurvivesARoundTrip() throws {
        let bytes = Data((0...255).map(UInt8.init))
        let decoded = TextCodec.decode(bytes)
        #expect(decoded.isBinary)
        #expect(try TextCodec.encode(decoded.text, encoding: decoded.encoding, lineEnding: .lf) == bytes)
    }

    @Test func randomBytesNeverCrashAndRoundTrip() throws {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let count = Int.random(in: 0...64, using: &generator)
            let bytes = Data((0..<count).map { _ in
                let byte = UInt8.random(in: 0...255, using: &generator)
                return byte == 0x0A || byte == 0x0D ? 0x20 : byte
            })
            let decoded = TextCodec.decode(bytes)
            let encoded = try TextCodec.encode(decoded.text, encoding: decoded.encoding, lineEnding: .lf)
            #expect(encoded == bytes, "\(Array(bytes))")
        }
    }

    @Test func lineEndingsAreDetectedNormalizedAndRestored() throws {
        let bytes = Data("one\r\ntwo\r\n".utf8)
        let decoded = TextCodec.decode(bytes)
        #expect(Array(decoded.text.utf8) == Array("one\ntwo\n".utf8))
        #expect(decoded.lineEnding == .crlf)
        #expect(try TextCodec.encode(decoded.text, encoding: decoded.encoding, lineEnding: .crlf) == bytes)
    }

    @Test(arguments: ["a\nb\nc\r\nd\n", "a\r\nb\r\nc\nd\r\n", "a\r\nb\n", "\n\r\n", "a\r\r\nb\r\n"])
    func mixedLineEndingsAreKeptByteForByte(original: String) throws {
        let decoded = TextCodec.decode(Data(original.utf8))
        #expect(Array(decoded.text.utf8) == Array(original.utf8))
        #expect(decoded.lineEnding == .lf)
        #expect(try TextCodec.encode(decoded.text, encoding: decoded.encoding, lineEnding: .lf) == Data(original.utf8))
    }

    @Test func utf16LineEndingsRoundTrip() throws {
        let bytes = Data([0xFF, 0xFE]) + "a\r\nb\r\n".data(using: .utf16LittleEndian)!
        let decoded = TextCodec.decode(bytes)
        #expect(decoded.lineEnding == .crlf)
        #expect(!decoded.isBinary)
        #expect(try TextCodec.encode(decoded.text, encoding: decoded.encoding, lineEnding: .crlf) == bytes)
    }

    @Test(arguments: [
        ([0x00], true),
        ([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00], true),  // PNG header
        (Array("text\u{0}text".utf8), true),
        (Array(repeating: 0x41, count: 7999) + [0x00], true),
        (Array(repeating: 0x41, count: 8000) + [0x00], false),  // past the sniffed prefix
        (Array("plain".utf8), false),
        ([0x1B, 0x5B, 0x30, 0x6D], false),  // control characters alone are not binary
        ([], false),
    ] as [([UInt8], Bool)])
    func binarySniffing(bytes: [UInt8], isBinary: Bool) {
        #expect(TextCodec.decode(Data(bytes)).isBinary == isBinary)
    }

    @Test func encodingAddsTheByteOrderMark() throws {
        #expect(try TextCodec.encode("a", encoding: Self.utf8BOM, lineEnding: .lf) == Data([0xEF, 0xBB, 0xBF, 0x61]))
        #expect(try TextCodec.encode("a", encoding: Self.utf16LE, lineEnding: .lf) == Data([0xFF, 0xFE, 0x61, 0x00]))
        #expect(try TextCodec.encode("a", encoding: Self.utf16BE, lineEnding: .lf) == Data([0xFE, 0xFF, 0x00, 0x61]))
        #expect(try TextCodec.encode("a\n", encoding: Self.utf8, lineEnding: .crlf) == Data([0x61, 0x0D, 0x0A]))
        #expect(try TextCodec.encode("", encoding: Self.utf8, lineEnding: .lf) == Data())
    }

    @Test func encodingRefusesToLoseCharacters() {
        #expect(throws: TextCodecError.unrepresentable(.isoLatin1)) {
            try TextCodec.encode("Pisadło", encoding: Self.latin1, lineEnding: .lf)
        }
    }
}
