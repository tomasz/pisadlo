import Foundation

/// The real file system.
public struct LocalFileSystem: FileSystem {
    public init() {}

    public func info(at url: URL) -> FileInfo? {
        var status = stat()
        guard stat(url.path, &status) == 0 else { return nil }
        let type = status.st_mode & S_IFMT
        return FileInfo(
            size: Int(status.st_size),
            isRegularFile: type == S_IFREG,
            isWritable: access(url.path, W_OK) == 0
        )
    }

    public func read(_ url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    public func write(_ data: Data, to url: URL) throws {
        // No `.atomic`: see `FileSystem.write`.
        try data.write(to: url)
    }
}
