import Foundation
import PisadloIPC
import Testing

/// Real sockets in a private temporary directory; never the user's own socket.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SocketTests {
    let scratch: Scratch

    init() throws {
        scratch = try Scratch()
    }

    /// Connects and writes `text` raw, for requests the client would never send.
    private func rawClient(_ chunks: String...) throws -> Int32 {
        let descriptor = try Wire.connect(to: scratch.socketPath)
        for chunk in chunks {
            #expect(write(descriptor, chunk, chunk.utf8.count) == chunk.utf8.count)
        }
        return descriptor
    }

    private func readAll(_ descriptor: Int32) async -> String {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                continuation.resume(returning: String(decoding: handle.readDataToEndOfFile(), as: UTF8.self))
            }
        }
    }

    @Test func requestWithoutWaitRoundTrips() async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)
        let request = OpenRequest(
            files: [
                FileTarget(path: "/tmp/zażółć gęślą jaźń 🙂/a b\nc%.txt", line: 12, column: 3),
                FileTarget(path: "/" + String(repeating: "długa-ścieżka/", count: 2000) + "plik"),
            ],
            readOnly: true
        )

        let result = await perform(request, socketPath: scratch.socketPath)

        #expect(result == .success([]))
        #expect(app.requests.map(\.request) == [request])
        #expect(app.disconnected.isEmpty)
    }

    @Test func emptyRequestRoundTrips() async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)

        #expect(await perform(OpenRequest(), socketPath: scratch.socketPath) == .success([]))
        #expect(app.requests.map(\.request) == [OpenRequest()])
    }

    @Test func waitingClientGetsOutcomesInFileOrder() async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)
        let request = OpenRequest(files: [FileTarget(path: "/a"), FileTarget(path: "/b")], wait: true)

        async let result = perform(request, socketPath: scratch.socketPath)
        await app.until { app.requests.count == 1 }
        let connection = app.requests[0].connection
        connection.send(.closed(index: 1, outcome: .finished))
        connection.send(.closed(index: 0, outcome: .aborted))
        connection.finish()

        #expect(await result == .success([.aborted, .finished]))
        #expect(app.disconnected.isEmpty)
    }

    @Test func concurrentWaitersAreAnsweredIndependently() async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)
        let path = scratch.socketPath
        func request(_ name: String) -> OpenRequest {
            OpenRequest(files: [FileTarget(path: "/" + name)], wait: true)
        }

        async let first = perform(request("first"), socketPath: path)
        async let second = perform(request("second"), socketPath: path)
        async let third = perform(request("third"), socketPath: path)
        await app.until { app.requests.count == 3 }

        func finish(_ name: String, _ outcome: CloseOutcome) throws {
            let connection = try #require(app.requests.first { $0.request == request(name) }).connection
            connection.send(.closed(index: 0, outcome: outcome))
            connection.finish()
        }
        try finish("third", .finished)
        #expect(await third == .success([.finished]))
        try finish("first", .aborted)
        #expect(await first == .success([.aborted]))
        try finish("second", .finished)
        #expect(await second == .success([.finished]))
    }

    @Test func serverGoingAwayFailsTheWaitingClient() async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)
        let request = OpenRequest(files: [FileTarget(path: "/a"), FileTarget(path: "/b")], wait: true)

        async let result = perform(request, socketPath: scratch.socketPath)
        await app.until { app.requests.count == 1 }
        app.requests[0].connection.send(.closed(index: 0, outcome: .finished))
        app.server.stop()

        #expect(await result == .failure(.disconnected))
        #expect(app.disconnected.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: scratch.socketPath))
    }

    @Test func clientGoingAwayIsReportedOnce() async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)
        let request = OpenRequest(files: [FileTarget(path: "/a")], wait: true)

        let client = try rawClient(request.encoded())
        await app.until { app.requests.count == 1 }
        close(client)
        await app.until { !app.disconnected.isEmpty }

        #expect(app.disconnected.count == 1)
        #expect(app.disconnected.first === app.requests[0].connection)
        // Replies to a dead client are dropped quietly.
        app.requests[0].connection.send(.closed(index: 0, outcome: .finished))
        app.requests[0].connection.finish()
        #expect(app.disconnected.count == 1)
    }

    @Test func clientLeavingBeforeItsRequestIsCompleteIsIgnored() async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)

        close(try rawClient("pisadlo 1\nopen wait\n"))

        // The next request is handled after the dropped one, so by then it would have shown up.
        #expect(await perform(OpenRequest(), socketPath: scratch.socketPath) == .success([]))
        #expect(app.requests.count == 1)
        #expect(app.disconnected.isEmpty)
    }

    @Test func requestArrivingInPiecesIsAssembled() async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)
        let request = OpenRequest(files: [FileTarget(path: "/some/file", line: 4)])
        let text = request.encoded()
        let middle = text.index(text.startIndex, offsetBy: text.count / 2)

        let client = try rawClient(String(text[..<middle]))
        // Let the server see the first half on its own before sending the rest.
        #expect(await perform(OpenRequest(), socketPath: scratch.socketPath) == .success([]))
        #expect(app.requests.count == 1)
        #expect(write(client, String(text[middle...]), text[middle...].utf8.count) > 0)

        #expect(await readAll(client) == "ok\n")
        #expect(app.requests.map(\.request) == [OpenRequest(), request])
    }

    @Test(arguments: [
        ("pisadlo 2\nopen\nend\n", "error unsupported%20protocol%20version%3A%20pisadlo%202\n"),
        ("pisadlo 1\nopen\nfile 0 0 relative\nend\n", "error malformed%20request%3A%20bad%20file%20line\n"),
        ("hello\nend\n", "error malformed%20request%3A%20bad%20header\n"),
    ])
    func badRequestIsRejected(request: String, reply: String) async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)

        #expect(await readAll(try rawClient(request)) == reply)
        #expect(app.requests.isEmpty)
        #expect(app.disconnected.isEmpty)
    }

    @Test func clientSeesARejection() async throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath, accept: false)

        async let result = perform(OpenRequest(), socketPath: scratch.socketPath)
        await app.until { app.requests.count == 1 }
        app.requests[0].connection.send(.failed(message: "no thanks"))
        app.requests[0].connection.finish()

        #expect(await result == .failure(.rejected("no thanks")))
    }

    @Test func staleSocketFileIsReplaced() async throws {
        defer { scratch.remove() }
        // What a crashed instance leaves behind: a socket file nobody listens on.
        let dead = socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(Wire.withSocketAddress(scratch.socketPath) { bind(dead, $0, $1) } == 0)
        close(dead)
        #expect(await perform(OpenRequest(), socketPath: scratch.socketPath) == .failure(.connectFailed(errno: ECONNREFUSED)))

        let app = try FakeApp(socketPath: scratch.socketPath)

        #expect(await perform(OpenRequest(), socketPath: scratch.socketPath) == .success([]))
        #expect(app.requests.count == 1)
    }

    @Test func secondServerOnTheSameSocketIsRefused() async throws {
        defer { scratch.remove() }
        let first = try FakeApp(socketPath: scratch.socketPath)
        let second = SocketServer(path: scratch.socketPath)

        #expect(throws: ServerError.alreadyRunning) {
            try second.start(onRequest: { _, _ in }, onDisconnect: { _ in })
        }
        // The refused start left the running instance's socket alone.
        #expect(await perform(OpenRequest(), socketPath: scratch.socketPath) == .success([]))
        #expect(first.requests.count == 1)

        first.server.stop()
        try second.start(onRequest: { _, connection in connection.finish() }, onDisconnect: { _ in })
        #expect(await perform(OpenRequest(), socketPath: scratch.socketPath) == .failure(.disconnected))
        second.stop()
    }

    @Test func socketIsPrivateToTheUser() throws {
        defer { scratch.remove() }
        let app = try FakeApp(socketPath: scratch.socketPath)

        let attributes = try FileManager.default.attributesOfItem(atPath: scratch.socketPath)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        // Releasing the server stops it and removes the socket.
        withExtendedLifetime(app) {}
    }

    @Test func overlongSocketPathIsAnErrorOnBothSides() async throws {
        defer { scratch.remove() }
        let path = scratch.directory.appendingPathComponent(String(repeating: "ż", count: 60) + ".sock").path

        #expect(throws: ServerError.socketPathTooLong) {
            try SocketServer(path: path).start(onRequest: { _, _ in }, onDisconnect: { _ in })
        }
        #expect(await perform(OpenRequest(), socketPath: path) == .failure(.socketPathTooLong))
    }

    @Test func defaultSocketPathFitsASocketAddress() {
        defer { scratch.remove() }
        // The real per-user path: only inspected, never opened.
        #expect(Wire.withSocketAddress(Wire.socketPath()) { _, _ in true } == true)
    }
}
