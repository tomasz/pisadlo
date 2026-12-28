import Darwin
import PisadloWire
import Testing

@Suite struct WireCodecTests {
    static let paths = [
        "/tmp/plain.txt",
        "/Users/me/My Documents/a file.txt",
        "/tmp/Pisadło/zażółć gęślą jaźń.txt",
        "/tmp/new\nline\tand\ttab",
        "/tmp/100% legit %41 file",
        "/tmp/emoji 👩‍👩‍👧/файл",
        "/",
        "/" + String(repeating: "very-long-component/", count: 400) + "COMMIT_EDITMSG",
    ]

    @Test(arguments: paths)
    func percentEncodingRoundTripsAndIsOneField(path: String) {
        let encoded = Wire.percentEncode(path)
        #expect(encoded.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7F })
        #expect(Wire.percentDecode(encoded) == path)
    }

    @Test func percentEncodingKeepsUnreservedBytesReadable() {
        #expect(Wire.percentEncode("/a-b_c.d~e/F0") == "/a-b_c.d~e/F0")
        #expect(Wire.percentEncode("a b") == "a%20b")
        #expect(Wire.percentEncode("ł") == "%C5%82")
    }

    @Test(arguments: ["%", "%4", "%zz", "%00", "%FF", "a%C5"])
    func percentDecodingRejectsBadEscapes(text: String) {
        #expect(Wire.percentDecode(text) == nil)
    }

    @Test func percentDecodingAcceptsLowercaseHex() {
        #expect(Wire.percentDecode("%c5%82") == "ł")
    }

    @Test(arguments: paths)
    func requestsRoundTrip(path: String) throws {
        let requests = [
            OpenRequest(),
            OpenRequest(files: [FileTarget(path: path)]),
            OpenRequest(files: [FileTarget(path: path, line: 12, column: 3), FileTarget(path: "/other", line: 7)],
                        wait: true, readOnly: true),
            OpenRequest(files: [FileTarget(path: path)], wait: true),
            OpenRequest(files: [FileTarget(path: path)], readOnly: true),
        ]
        for request in requests {
            let encoded = request.encoded()
            #expect(encoded.hasSuffix("\nend\n"))
            #expect(try OpenRequest(decoding: encoded) == request)
        }
    }

    @Test func requestEncodingMatchesTheDocumentedFormat() {
        let request = OpenRequest(
            files: [FileTarget(path: "/abs/path/COMMIT_EDITMSG", line: 12, column: 1), FileTarget(path: "/abs/other file.txt")],
            wait: true, readOnly: true
        )
        #expect(request.encoded() == """
            pisadlo 1
            open wait view
            file 12 1 /abs/path/COMMIT_EDITMSG
            file 0 0 /abs/other%20file.txt
            end

            """)
    }

    @Test func aColumnWithoutALineIsDropped() throws {
        #expect(try OpenRequest(decoding: "pisadlo 1\nopen\nfile 0 5 /a\nend\n").files == [FileTarget(path: "/a")])
    }

    @Test func otherVersionsAreReportedAsSuch() {
        #expect(throws: WireError.unsupportedVersion("pisadlo 2")) {
            try OpenRequest(decoding: "pisadlo 2\nopen\nend\n")
        }
    }

    @Test(arguments: [
        "",
        "hello\n",
        "GET / HTTP/1.1\n\n",
        "pisadlo 1\n",
        "pisadlo 1\nclose\nend\n",
        "pisadlo 1\nopen sesame\nend\n",
        "pisadlo 1\nopen  wait\nend\n",
        "pisadlo 1\nopen\n",
        "pisadlo 1\nopen\nfile 1 1 /a\n",
        "pisadlo 1\nopen\nfile 1 /a\nend\n",
        "pisadlo 1\nopen\nfile -1 0 /a\nend\n",
        "pisadlo 1\nopen\nfile +1 0 /a\nend\n",
        "pisadlo 1\nopen\nfile x 0 /a\nend\n",
        "pisadlo 1\nopen\nfile 99999999999999999999999 0 /a\nend\n",
        "pisadlo 1\nopen\nfile 0 0 relative/path\nend\n",
        "pisadlo 1\nopen\nfile 0 0 \nend\n",
        "pisadlo 1\nopen\nfile 0 0 /a b\nend\n",
        "pisadlo 1\nopen\nfile 0 0 /a%zz\nend\n",
        "pisadlo 1\r\nopen\r\nend\r\n",
        "pisadlo 1\nopen\nrm -rf\nend\n",
    ])
    func malformedRequestsAreRejected(text: String) {
        #expect(throws: WireError.self) { try OpenRequest(decoding: text) }
    }

    @Test(arguments: [
        (ServerMessage.accepted, "ok\n"),
        (.closed(index: 0, outcome: .finished), "closed 0 finished\n"),
        (.closed(index: 17, outcome: .aborted), "closed 17 aborted\n"),
        (.failed(message: "unsupported version"), "error unsupported%20version\n"),
        (.failed(message: "nie można otworzyć\n„Pisadło”"), nil),
        (.failed(message: ""), "error \n"),
    ] as [(ServerMessage, String?)])
    func serverMessagesRoundTrip(message: ServerMessage, expected: String?) throws {
        let encoded = message.encoded()
        if let expected { #expect(encoded == expected) }
        #expect(encoded.last == "\n")
        #expect(!encoded.dropLast().contains("\n"))
        #expect(try ServerMessage(line: encoded.dropLast()) == message)
    }

    @Test(arguments: ["", "ok ", "ok now", "closed", "closed 1", "closed x finished", "closed 1 maybe",
                      "closed -1 finished", "error", "error %zz", "error a b", "OK"])
    func malformedRepliesAreRejected(line: String) {
        #expect(throws: WireError.self) { try ServerMessage(line: line) }
    }

    @Test func socketPathIsAbsoluteAndFitsASocketAddress() {
        let path = Wire.socketPath()
        #expect(path.hasPrefix("/"))
        #expect(path.utf8.count < 104)  // sizeof(sockaddr_un.sun_path)
        // The per-user cache directory (…/C/), not the temporary one (…/T/), which the system cleans.
        if getenv(Wire.socketEnvironmentKey) == nil { #expect(path.hasSuffix("/C/" + Wire.socketFileName)) }
    }

    @Test func aSecondFrontEndGetsItsOwnSocketNextToTheDefault() {
        guard getenv(Wire.socketEnvironmentKey) == nil else { return }
        let other = Wire.socketPath(fileName: "other.sock")
        #expect(other != Wire.socketPath())
        #expect(other.hasSuffix("/other.sock"))
    }
}
