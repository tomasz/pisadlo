import Darwin
import Dispatch

public enum ServerError: Error, Equatable, Sendable {
    /// The socket path does not fit `sockaddr_un` (103 bytes).
    case socketPathTooLong
    /// Another process holds the lock next to the socket: the app is already running.
    case alreadyRunning
    case system(call: String, errno: Int32)
}

/// The app side of the wire protocol: listens on a unix domain socket and hands
/// each request to the app on the main actor.
///
/// Everything runs on the main queue. Requests are a few hundred bytes and the
/// app handles them on the main thread anyway, so a second queue would only add
/// hops and locking.
@MainActor
public final class SocketServer {
    public typealias RequestHandler = @MainActor (OpenRequest, ClientConnection) -> Void
    public typealias DisconnectHandler = @MainActor (ClientConnection) -> Void

    public let path: String
    private var lockDescriptor: Int32 = -1
    private var acceptSource: (any DispatchSourceRead)?
    private var connections: [ObjectIdentifier: ClientConnection] = [:]
    private var onRequest: RequestHandler = { _, _ in }
    private var onDisconnect: DisconnectHandler = { _ in }
    #if DEBUG
    /// End-to-end automation, DEBUG builds only (docs/ARCHITECTURE.md, "Automation hook"):
    /// gets the fields of an `automation` request and returns the one-line reply.
    public var onAutomation: (@MainActor ([String]) -> String)?
    #endif

    public init(path: String = Wire.socketPath()) {
        self.path = path
    }

    isolated deinit {
        stop()
    }

    /// Starts listening.
    ///
    /// - Parameters:
    ///   - onRequest: A complete, valid request arrived. Answer through the connection:
    ///     `send(.accepted)`, later `send(.closed…)`, and `finish()` after the last message.
    ///   - onDisconnect: The client went away after its request was delivered and before
    ///     `finish()`, so nobody waits for that request any more.
    public func start(
        onRequest: @escaping RequestHandler,
        onDisconnect: @escaping DisconnectHandler
    ) throws(ServerError) {
        guard acceptSource == nil else { return }

        // Single-instance guard. The lock dies with the process, so a crash never
        // leaves it held; while we hold it the socket file is ours to replace.
        let lock = open(path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw .system(call: "open", errno: errno) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            close(lock)
            throw .alreadyRunning
        }

        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        func fail(_ error: ServerError) -> ServerError {
            if listener >= 0 { close(listener) }
            close(lock)
            return error
        }
        guard listener >= 0 else { throw fail(.system(call: "socket", errno: errno)) }

        unlink(path) // A socket file left behind by a crashed instance.
        guard let bound = Wire.withSocketAddress(path, { bind(listener, $0, $1) == 0 ? 0 : errno }) else {
            throw fail(.socketPathTooLong)
        }
        guard bound == 0 else { throw fail(.system(call: "bind", errno: bound)) }
        chmod(path, 0o600)
        guard listen(listener, 16) == 0 else { throw fail(.system(call: "listen", errno: errno)) }
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        _ = fcntl(listener, F_SETFL, O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.acceptPending(on: listener) }
        }
        source.setCancelHandler { close(listener) }
        source.resume()

        lockDescriptor = lock
        acceptSource = source
        self.onRequest = onRequest
        self.onDisconnect = onDisconnect
    }

    /// Stops listening, removes the socket file and closes every connection
    /// without notifying `onDisconnect`; waiting clients see the connection drop.
    public func stop() {
        guard let source = acceptSource else { return }
        acceptSource = nil
        source.cancel()
        unlink(path)
        let open = Array(connections.values)
        connections.removeAll()
        for connection in open { connection.finish() }
        // Unlock explicitly: `close` alone releases the lock only once no other reference
        // to the descriptor is left, and a child being spawned holds one for a moment.
        flock(lockDescriptor, LOCK_UN)
        close(lockDescriptor)
        lockDescriptor = -1
    }

    private func acceptPending(on listener: Int32) {
        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else {
                if errno == EINTR { continue }
                return
            }
            // The socket's directory is private to the user, but `PISADLO_SOCKET` may
            // point anywhere, so check who is on the other end.
            var user: uid_t = 0
            var group: gid_t = 0
            guard getpeereid(client, &user, &group) == 0, user == getuid() else {
                close(client)
                continue
            }
            Wire.prepare(socket: client)
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            _ = fcntl(client, F_SETFL, O_NONBLOCK)
            let connection = ClientConnection(descriptor: client, onRequest: onRequest) { [weak self] connection, dropped in
                guard let self, connections.removeValue(forKey: ObjectIdentifier(connection)) != nil else { return }
                if dropped { onDisconnect(connection) }
            }
            connections[ObjectIdentifier(connection)] = connection
            #if DEBUG
            connection.onAutomation = { [weak self] in self?.onAutomation?($0) ?? "error unavailable" }
            #endif
        }
    }
}

/// One CLI connection: reads its single request, then carries the replies.
/// Its `send`/`finish` match AppCore's `RequestReplying`, so a front end adopts
/// that protocol with an empty extension.
@MainActor
public final class ClientConnection {
    private enum State { case readingRequest, replying, closed }

    /// A request is a few lines per file; anything this large is not a request.
    private static let requestLimit = 4 << 20
    private static let terminator = Array("\n\(OpenRequest.terminator)\n".utf8)

    private let descriptor: Int32
    private let source: any DispatchSourceRead
    private let onRequest: SocketServer.RequestHandler
    private let onEnd: @MainActor (ClientConnection, _ dropped: Bool) -> Void
    private var state = State.readingRequest
    private var buffer: [UInt8] = []
    #if DEBUG
    var onAutomation: (@MainActor ([String]) -> String)?
    #endif

    init(
        descriptor: Int32,
        onRequest: @escaping SocketServer.RequestHandler,
        onEnd: @escaping @MainActor (ClientConnection, _ dropped: Bool) -> Void
    ) {
        self.descriptor = descriptor
        self.onRequest = onRequest
        self.onEnd = onEnd
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.readAvailable() }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
    }

    public func send(_ message: ServerMessage) {
        guard state == .replying else { return }
        // shortcut: no write queue. Replies are under 100 bytes against an 8 KB socket
        // buffer, so a failed or short write means a dead peer, which the read source
        // reports as a disconnect. Upgrade if replies ever grow.
        let bytes = Array(message.encoded().utf8)
        _ = write(descriptor, bytes, bytes.count)
    }

    /// Closes the connection. Safe to call more than once.
    public func finish() {
        end(dropped: false)
    }

    private func end(dropped: Bool) {
        guard state != .closed else { return }
        state = .closed
        source.cancel()
        onEnd(self, dropped)
    }

    private func readAvailable() {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while state != .closed {
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 {
                // Bytes after the request are not part of the protocol; drop them.
                if state == .readingRequest { receive(chunk[..<count]) }
            } else if count < 0, errno == EINTR {
                continue
            } else if count < 0, errno == EAGAIN {
                return
            } else {
                // End of stream or a socket error: the client is gone.
                end(dropped: state == .replying)
            }
        }
    }

    private func receive(_ bytes: ArraySlice<UInt8>) {
        buffer.append(contentsOf: bytes)
        guard buffer.count <= Self.requestLimit else { return reject("request too large") }
        guard buffer.suffix(Self.terminator.count).elementsEqual(Self.terminator) else { return }
        let text = String(validating: buffer, as: UTF8.self)
        buffer = []
        guard let text else { return reject("malformed request: not UTF-8") }
        #if DEBUG
        if text.hasPrefix("automation\n"), let onAutomation {
            let command = text.split(separator: "\n").dropFirst().first ?? ""
            let reply = Array((onAutomation(command.split(separator: " ").compactMap { Wire.percentDecode($0) }) + "\n").utf8)
            _ = write(descriptor, reply, reply.count)
            return finish()
        }
        #endif
        do throws(WireError) {
            let request = try OpenRequest(decoding: text)
            state = .replying
            onRequest(request, self)
        } catch {
            switch error {
            case .unsupportedVersion(let header): reject("unsupported protocol version: \(header)")
            case .malformed(let reason): reject("malformed request: \(reason)")
            }
        }
    }

    private func reject(_ message: String) {
        state = .replying
        send(.failed(message: message))
        finish()
    }
}
