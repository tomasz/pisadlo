import Darwin

/// Why a request could not be completed. Used by the CLI and by tests.
public enum ClientError: Error, Equatable, Sendable {
    /// The socket path does not fit `sockaddr_un` (103 bytes).
    case socketPathTooLong
    /// Nobody listens (`ENOENT`, `ECONNREFUSED`) or another `connect` failure.
    case connectFailed(errno: Int32)
    /// The connection ended before every expected reply arrived (app quit or crashed).
    case disconnected
    /// The app answered `error <message>`.
    case rejected(String)
    /// A reply that is not part of the protocol; carries the line.
    case badReply(String)
}

/// C's `errno`. Swift's own `errno`, like `stderr` and `fcntl`, lives in an overlay
/// library that the CLI would otherwise have to load at every start.
private var lastError: Int32 { __error().pointee }

extension Wire {
    /// Calls `body` with `path` as a `sockaddr_un`; `nil` if the path is empty or too long.
    public static func withSocketAddress<Result>(
        _ path: String,
        _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result
    ) -> Result? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        // Strictly less than the capacity: the zeroed remainder is the terminating NUL.
        guard !bytes.isEmpty, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// Connects to the app's socket and returns the descriptor; the caller closes it.
    public static func connect(to path: String) throws(ClientError) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .connectFailed(errno: lastError) }
        prepare(socket: fd)
        let failure = withSocketAddress(path) { Darwin.connect(fd, $0, $1) == 0 ? 0 : lastError }
        if failure == 0 { return fd }
        close(fd)
        if let failure { throw .connectFailed(errno: failure) }
        throw .socketPathTooLong
    }

    /// Makes a write to a dead peer fail with `EPIPE` instead of killing the process.
    public static func prepare(socket fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Sends `request` and reads the replies: returns at once after `ok`, or, with
    /// `wait`, blocks until every file has its `closed` line and returns the outcomes
    /// in the order of `request.files`.
    public static func perform(_ request: OpenRequest, on fd: Int32) throws(ClientError) -> [CloseOutcome] {
        guard writeAll(Array(request.encoded().utf8), to: fd) else { throw .disconnected }
        var reader = LineReader(fd: fd)

        guard let first = reader.next() else { throw .disconnected }
        switch try? ServerMessage(line: first) {
        case .accepted: break
        case .failed(let message): throw .rejected(message)
        default: throw .badReply(first)
        }
        guard request.wait else { return [] }

        var outcomes = [CloseOutcome?](repeating: nil, count: request.files.count)
        var remaining = outcomes.count
        while remaining > 0 {
            guard let line = reader.next() else { throw .disconnected }
            guard case .closed(let index, let outcome)? = try? ServerMessage(line: line), outcomes.indices.contains(index)
            else { throw .badReply(line) }
            if outcomes[index] == nil { remaining -= 1 }
            outcomes[index] = outcome
        }
        return outcomes.compactMap { $0 }
    }

    private static func writeAll(_ bytes: [UInt8], to fd: Int32) -> Bool {
        var sent = 0
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                sent += count
            } else if lastError != EINTR {
                return false
            }
        }
        return true
    }
}

/// Blocking reader of `\n`-terminated lines from a descriptor.
private struct LineReader {
    let fd: Int32
    var buffer: [UInt8] = []

    /// The next line without its newline; `nil` at end of stream or on a read error.
    mutating func next() -> String? {
        while true {
            if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = String(decoding: buffer[..<newline], as: UTF8.self)
                buffer.removeSubrange(...newline)
                return line
            }
            var chunk = [UInt8](repeating: 0, count: 512)
            let count = read(fd, &chunk, chunk.count)
            if count > 0 {
                buffer.append(contentsOf: chunk[..<count])
            } else if count == 0 || lastError != EINTR {
                return nil
            }
        }
    }
}
