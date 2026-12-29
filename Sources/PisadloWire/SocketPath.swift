import Darwin

extension Wire {
    /// Where the app listens and the CLI connects: `$PISADLO_SOCKET`, or else
    /// `<bundle id>.sock` in the per-user cache directory. Not the temporary directory next
    /// to it: the system removes files it has not seen used for three days from
    /// that one, and a socket does not look used however often it is connected to.
    public static func socketPath(bundleIdentifier: String = Wire.bundleIdentifier) -> String {
        let fileName = bundleIdentifier + ".sock"
        if let override = getenv(socketEnvironmentKey), override.pointee != 0 {
            return String(cString: override)
        }
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let length = buffer.withUnsafeMutableBytes {
            confstr(_CS_DARWIN_USER_CACHE_DIR, $0.baseAddress?.assumingMemoryBound(to: CChar.self), $0.count)
        }
        // confstr counts the terminating NUL; 0 means failure.
        guard length > 1, length <= buffer.count else { return "/tmp/\(getuid()).\(fileName)" }
        let directory = String(decoding: buffer[..<(length - 1)], as: UTF8.self)
        return directory + (directory.hasSuffix("/") ? "" : "/") + fileName
    }
}
