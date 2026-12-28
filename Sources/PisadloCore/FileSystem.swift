import Foundation

/// What the app needs to know about a path before opening it.
public struct FileInfo: Equatable, Sendable {
    public var size: Int
    /// False for directories, devices, pipes and sockets, none of which are opened as documents.
    public var isRegularFile: Bool
    public var isWritable: Bool

    public init(size: Int, isRegularFile: Bool = true, isWritable: Bool = true) {
        self.size = size
        self.isRegularFile = isRegularFile
        self.isWritable = isWritable
    }
}

/// Port to the file system (the real one in the apps, an in-memory fake in unit tests).
/// Also how `.editorconfig` files are found: by probing parent directories with `read`.
public protocol FileSystem: Sendable {
    /// `nil` when nothing exists at `url`. Symbolic links are followed.
    func info(at url: URL) -> FileInfo?
    func read(_ url: URL) throws -> Data
    /// Overwrites the file in place, creating it if needed. In place rather than
    /// by atomic rename so that symbolic links, hard links, permissions and
    /// extended attributes survive, and so that git sees its COMMIT_EDITMSG
    /// change under the very path it handed out.
    func write(_ data: Data, to url: URL) throws
}
