import Foundation
import PisadloCore
import Synchronization

/// In-memory `FileSystem` for unit tests. Paths are absolute strings; a directory
/// exists when a file lies under it.
public final class InMemoryFileSystem: FileSystem {
    private struct State {
        var files: [String: Data] = [:]
        var unwritable: Set<String> = []
        var special: Set<String> = []
    }
    private let state = Mutex(State())

    public init(_ files: [String: String] = [:]) {
        state.withLock { $0.files = files.mapValues { Data($0.utf8) } }
    }

    public func set(_ data: Data, at path: String) { state.withLock { $0.files[path] = data } }
    /// Marks a file or directory read-only.
    public func makeUnwritable(_ path: String) { state.withLock { _ = $0.unwritable.insert(path) } }
    /// Makes `path` exist as something that is neither a file nor a directory (a device).
    public func makeSpecial(_ path: String) { state.withLock { _ = $0.special.insert(path) } }
    public func data(at path: String) -> Data? { state.withLock { $0.files[path] } }

    public func info(at url: URL) -> FileInfo? {
        let path = url.path
        return state.withLock { state in
            let isWritable = !state.unwritable.contains(path)
            if state.special.contains(path) {
                return FileInfo(size: 0, isRegularFile: false, isWritable: isWritable)
            }
            if let data = state.files[path] {
                return FileInfo(size: data.count, isWritable: isWritable)
            }
            let prefix = path.hasSuffix("/") ? path : path + "/"
            guard state.files.keys.contains(where: { $0.hasPrefix(prefix) }) else { return nil }
            return FileInfo(size: 0, isRegularFile: false, isWritable: isWritable)
        }
    }

    public func read(_ url: URL) throws -> Data {
        guard let data = data(at: url.path) else { throw CocoaError(.fileReadNoSuchFile) }
        return data
    }

    public func write(_ data: Data, to url: URL) throws {
        try state.withLock { state in
            if state.unwritable.contains(url.path) { throw CocoaError(.fileWriteNoPermission) }
            state.files[url.path] = data
        }
    }
}

/// In-memory `SettingsStore` for unit tests.
public final class InMemorySettingsStore: SettingsStore {
    private let settings: Mutex<Settings>

    public init(_ settings: Settings = Settings()) {
        self.settings = Mutex(settings)
    }

    public func load() -> Settings { settings.withLock { $0 } }

    public func setFontSize(_ size: Double?) {
        settings.withLock { $0.fontSize = size ?? Settings().fontSize }
    }
}
