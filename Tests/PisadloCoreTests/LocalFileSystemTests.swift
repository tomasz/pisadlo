import Foundation
import PisadloCore
import Testing

/// Integration: the real file system, in a private temporary directory.
@Suite struct LocalFileSystemTests {
    let fileSystem = LocalFileSystem()
    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pisadlo-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: directory) }

    func attributes(_ url: URL) throws -> (inode: Int, permissions: Int) {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (try #require(attributes[.systemFileNumber] as? Int), try #require(attributes[.posixPermissions] as? Int))
    }

    @Test func infoDescribesFilesDirectoriesAndNothing() throws {
        defer { cleanUp() }
        let file = directory.appendingPathComponent("zażółć gęślą.txt")
        try Data("12345".utf8).write(to: file)

        #expect(fileSystem.info(at: file) == FileInfo(size: 5, isRegularFile: true, isWritable: true))
        #expect(fileSystem.info(at: directory)?.isRegularFile == false)
        #expect(fileSystem.info(at: directory)?.isWritable == true)
        #expect(fileSystem.info(at: directory.appendingPathComponent("missing")) == nil)
        #expect(fileSystem.info(at: URL(fileURLWithPath: "/dev/null"))?.isRegularFile == false)

        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        #expect(fileSystem.info(at: file)?.isWritable == false)
    }

    @Test func readsAndWritesAndCreates() throws {
        defer { cleanUp() }
        let file = directory.appendingPathComponent("new.txt")
        #expect(throws: (any Error).self) { try fileSystem.read(file) }
        try fileSystem.write(Data("first".utf8), to: file)
        #expect(try fileSystem.read(file) == Data("first".utf8))
        try fileSystem.write(Data("2".utf8), to: file)  // shorter: the old tail must be gone
        #expect(try fileSystem.read(file) == Data("2".utf8))
        try fileSystem.write(Data(), to: file)
        #expect(try fileSystem.read(file) == Data())
    }

    /// Git reads COMMIT_EDITMSG back from the path it passed; the file itself must change.
    @Test func writesInPlaceKeepingInodeAndPermissions() throws {
        defer { cleanUp() }
        let file = directory.appendingPathComponent("COMMIT_EDITMSG")
        try Data("old".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let before = try attributes(file)

        try fileSystem.write(Data("new message\n".utf8), to: file)

        let after = try attributes(file)
        #expect(after.inode == before.inode)
        #expect(after.permissions == 0o600)
        #expect(try Data(contentsOf: file) == Data("new message\n".utf8))
    }

    @Test func writesThroughSymbolicLinksAndHardLinks() throws {
        defer { cleanUp() }
        let target = directory.appendingPathComponent("target.txt")
        let symlink = directory.appendingPathComponent("link.txt")
        let hardLink = directory.appendingPathComponent("hard.txt")
        try Data("old".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: target)
        try FileManager.default.linkItem(at: target, to: hardLink)

        #expect(fileSystem.info(at: symlink)?.isRegularFile == true)
        try fileSystem.write(Data("via link".utf8), to: symlink)

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: symlink.path) == target.path)
        #expect(try Data(contentsOf: target) == Data("via link".utf8))
        #expect(try Data(contentsOf: hardLink) == Data("via link".utf8))
    }

    @Test func failsWithoutDamageWhenNotPermitted() throws {
        defer { cleanUp() }
        let file = directory.appendingPathComponent("locked.txt")
        try Data("keep".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)

        #expect(throws: (any Error).self) { try fileSystem.write(Data("lost".utf8), to: file) }
        #expect(try Data(contentsOf: file) == Data("keep".utf8))
        #expect(throws: (any Error).self) {
            try fileSystem.write(Data("x".utf8), to: directory.appendingPathComponent("no/such/dir/file"))
        }
        #expect(throws: (any Error).self) { try fileSystem.read(directory) }
    }

    @Test func aDanglingSymbolicLinkLooksLikeANewFile() throws {
        defer { cleanUp() }
        let symlink = directory.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(atPath: symlink.path, withDestinationPath: directory.path + "/later.txt")
        #expect(fileSystem.info(at: symlink) == nil)
        try fileSystem.write(Data("made".utf8), to: symlink)
        #expect(try Data(contentsOf: directory.appendingPathComponent("later.txt")) == Data("made".utf8))
    }
}
