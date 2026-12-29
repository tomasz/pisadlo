import Foundation
import PisadloAppCore
import PisadloCore
import PisadloIPC
import PisadloTestSupport
import Testing

private let templateName = "pisadlo-git-\(UUID().uuidString.prefix(8))"

/// Real git with the built `pisadlo --wait` as its editor, and the app without its
/// windows: the real socket, `SessionCoordinator` and `DocumentLoader`. What only
/// the windows can show is left to the end-to-end tests.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct GitTests {
    let scratch: Scratch
    let app: HeadlessApp
    let repository: URL

    /// Two commits on `main`, one on `side`, four on `rebased`, and a staged file. The path has
    /// a space and non-ASCII letters, and the project's .editorconfig is as hostile to git's
    /// files as one can be: nothing in it may change what git gets back.
    /// Made once, by some twenty processes, and copied for every test.
    private static let template = Task {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(templateName)
        atexit { try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(templateName)) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try Data("""
            root = true
            [*]
            charset = utf-8-bom
            end_of_line = crlf
            trim_trailing_whitespace = true

            """.utf8).write(to: directory.appendingPathComponent(".editorconfig"))
        let setup = try await GitTests.sh("""
            git init -q && git symbolic-ref HEAD refs/heads/rebased && echo .editorconfig >> .git/info/exclude &&
            for name in one two three four; do echo $name > $name && git add $name && git commit -qm $name || exit 1; done &&
            git checkout -q --orphan main && git rm -qrf . &&
            echo one > a.txt && git add a.txt && git commit -qm One &&
            git checkout -qb side && echo side > b.txt && git add b.txt && git commit -qm Side &&
            git checkout -q main && echo two >> a.txt && git commit -qam Two &&
            echo three > c.txt && git add c.txt
            """, in: directory, environment: [:])
        try #require(setup.status == 0, "\(setup.errors)")
        return directory
    }

    init() async throws {
        scratch = try Scratch()
        app = try HeadlessApp(socketPath: scratch.socketPath)
        repository = scratch.directory.appendingPathComponent("zażółć repo")
        try FileManager.default.copyItem(at: try await Self.template.value, to: repository)
    }

    /// Runs a shell script with nothing of the user's git setup.
    private static func sh(_ script: String, in directory: URL, environment: [String: String]) async throws -> CLIResult {
        let inherited = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let git = [
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
            "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid",
            "GIT_EDITOR": "'\(builtCLI.path)' --wait",
        ]
        return try await run(
            URL(fileURLWithPath: "/bin/sh"), ["-c", script], in: directory,
            environment: inherited.merging(git) { $1 }.merging(environment) { $1 }
        )
    }

    /// The same, in the repository and with this test's app.
    func sh(_ script: String, in directory: URL? = nil) async throws -> CLIResult {
        try await Self.sh(script, in: directory ?? repository, environment: cliEnvironment(scratch))
    }

    // MARK: One message

    struct Workflow: Sendable, CustomTestStringConvertible {
        var command: String
        /// The file git asks to edit.
        var file = "COMMIT_EDITMSG"
        /// Prints what git recorded.
        var result = "git log -1 --format=%B"
        /// What that is after "Zażółć" and an empty line were put before what git suggested.
        var expected: String

        var testDescription: String { command }

        static let all = [
            Workflow(command: "git commit", expected: "Zażółć"),
            Workflow(command: "git commit --no-status", expected: "Zażółć"),
            Workflow(command: "git commit -v", expected: "Zażółć"),
            Workflow(command: "git commit --amend", expected: "Zażółć\n\nTwo"),
            Workflow(command: "git reset -q --hard; git merge --squash -q side >&2; git commit", result: "git log -1 --format=%s", expected: "Zażółć"),
            Workflow(command: "git reset -q --hard; git merge --no-ff --edit side", file: "MERGE_MSG", expected: "Zażółć\n\nMerge branch 'side'"),
            Workflow(command: "git reset -q --hard; git revert --edit HEAD", result: "git log -1 --format=%s", expected: "Zażółć"),
            Workflow(command: "git reset -q --hard; git cherry-pick --edit side", expected: "Zażółć\n\nSide"),
            Workflow(command: "git tag -a v1", file: "TAG_EDITMSG", result: "git tag -l --format='%(contents)' v1", expected: "Zażółć"),
            Workflow(command: "git branch --edit-description", file: "EDIT_DESCRIPTION", result: "git config branch.main.description", expected: "Zażółć"),
        ]
    }

    @Test(arguments: Workflow.all)
    func aFinishedMessageIsRecorded(workflow: Workflow) async throws {
        app.edits = [{ "Zażółć\n\n" + $0 }]
        let git = try await sh(workflow.command)
        #expect(git.status == 0, "\(git.errors)")
        #expect(app.opened.map(\.name) == [workflow.file])
        #expect(app.opened.first?.document.configuration.guideColumn == 72)
        let recorded = try await sh(workflow.result).output
        #expect(recorded.trimmingCharacters(in: .newlines) == workflow.expected)
    }

    @Test(arguments: Workflow.all)
    func anAbortedMessageRecordsNothing(workflow: Workflow) async throws {
        let recorded = "git for-each-ref; git config --local --list"
        let before = try await sh(recorded).output
        app.edits = [{ _ in nil }]
        #expect(try await sh(workflow.command).status != 0)
        #expect(app.opened.map(\.name) == [workflow.file])
        #expect(try await sh(recorded).output == before)
    }

    /// The diff is not UTF-8, the message still has to be.
    @Test func aVerboseCommitOfALatin1File() async throws {
        app.edits = [{ "Zażółć\n" + $0 }]
        let git = try await sh(#"printf 'caf\351\n' > latin.txt; git add latin.txt; git commit -v"#)
        #expect(git.status == 0, "\(git.errors)")
        #expect(app.opened.first?.document.text.contains("+caf\u{FFFD}\n") == true)
        #expect(try await sh("git log -1 --format=%B").output == "Zażółć\n\n")
    }

    // MARK: Interactive rebase

    /// Four commits, `one` … `four`. The todo list becomes
    /// pick, reword, squash, reword: three more editor calls, all for the same path.
    private func prepareRebase() async throws {
        try #require(try await sh("git reset -q --hard && git checkout -q rebased").status == 0)
        app.edits = [
            { todo in
                var lines = todo.components(separatedBy: "\n")
                for (index, command) in [(1, "reword"), (2, "squash"), (3, "reword")] {
                    lines[index] = lines[index].replacingOccurrences(of: "pick ", with: command + " ")
                }
                return lines.joined(separator: "\n")
            },
            { "Edit 2\n\n" + $0 }, { "Edit 3\n\n" + $0 }, { "Edit 4\n\n" + $0 },
        ]
    }

    @Test func anInteractiveRebaseOpensEachMessageInTurn() async throws {
        try await prepareRebase()
        let git = try await sh("git rebase -i --root")
        #expect(git.status == 0, "\(git.errors)")
        #expect(app.opened.map(\.name) == ["git-rebase-todo", "COMMIT_EDITMSG", "COMMIT_EDITMSG", "COMMIT_EDITMSG"])
        // Each time what git has just written, not what the document before it had.
        try #require(app.opened.count == 4)
        #expect(app.opened[1].document.text.hasPrefix("two\n"))
        #expect(app.opened[2].document.text.contains("Edit 2\n"))
        #expect(app.opened[3].document.text.hasPrefix("four\n"))
        #expect(try await sh("git log --format=%s").output == "Edit 4\nEdit 3\none\n")
    }

    @Test(arguments: 0..<4)
    func aRebaseStopsWhereAnEditorIsAborted(step: Int) async throws {
        try await prepareRebase()
        let state = "git rev-parse HEAD; git status --porcelain"
        let before = try await sh(state).output
        app.edits = Array(app.edits.prefix(step)) + [{ _ in nil }]

        #expect(try await sh("git rebase -i --root").status != 0)
        #expect(app.opened.count == step + 1)
        // An aborted todo list starts nothing, so there is nothing to undo either.
        #expect(try await sh("git rebase --abort").status == 0 || step == 0)
        #expect(try await sh(state).output == before)
    }

    // MARK: Editing patches

    /// Whitespace at the end of a line, an empty context line and a mix of line endings are content.
    @Test(arguments: [("git add -e", "ADD_EDIT.patch"), ("echo e | git add -p", "addp-hunk-edit.diff")])
    func anEditedPatchIsAppliedToTheByte(command: String, file: String) async throws {
        let setup = try await sh(#"""
            printf 'top\n\nmiddle  \nend\n' > patch.txt && git add patch.txt && git commit -qm Patch &&
            printf 'top changed\n\nmiddle  \nend\nadded  \r\n' > patch.txt
            """#)
        try #require(setup.status == 0, "\(setup.errors)")

        app.edits = [{ _ in nil }]
        _ = try await sh(command)  // `add -p` only asks again, and exits with 0
        #expect(try await sh("git diff --cached").output == "")

        app.edits = [{ $0.replacingOccurrences(of: "+top changed\n", with: "+top edited  \n", options: .literal) }]
        let git = try await sh(command)
        #expect(git.status == 0, "\(git.errors)")
        #expect(app.opened.map(\.name) == [file, file])
        let staged = try await sh("git show :patch.txt").output
        #expect(Array(staged.utf8) == Array("top edited  \n\nmiddle  \nend\nadded  \r\n".utf8))
    }

    // MARK: Several at once

    @Test func commitsWaitingAtOnceEndIndependently() async throws {
        let tree = scratch.directory.appendingPathComponent("drzewo ó")
        try #require(try await sh("git worktree add -q '\(tree.path)' side && echo x > '\(tree.path)/x.txt'").status == 0)

        async let main = sh("git commit")
        async let linked = sh("git add x.txt && git commit", in: tree)
        async let tag = sh("git tag -a v1")
        await app.until { app.opened.count == 3 }

        func document(_ part: String) throws -> HeadlessApp.Opened {
            try #require(app.opened.first { $0.url.path.hasSuffix(part) })
        }
        app.close(try document("repo/.git/TAG_EDITMSG")) { "Tag\n" + $0 }
        #expect(try await tag.status == 0)
        app.close(try document("ó/COMMIT_EDITMSG")) { _ in nil }
        #expect(try await linked.status != 0)
        app.close(try document("repo/.git/COMMIT_EDITMSG")) { "Three\n" + $0 }
        #expect(try await main.status == 0)
        #expect(try await sh("git log -1 --format=%s main; git log -1 --format=%s side; git tag").output == "Three\nSide\nv1\n")
    }
}

/// The app without windows: documents are loaded, edited by a function, saved and closed.
@MainActor
final class HeadlessApp: DocumentPresenter, AppActivating {
    /// Text to save and finish with, or `nil` to abort (Esc).
    typealias Edit = (String) -> String?

    struct Opened {
        var id: DocumentID
        var url: URL
        var document: LoadedDocument
        var name: String { url.lastPathComponent }
    }

    /// Done to the documents as they open, one each; a document that finds none stays open.
    var edits: [Edit] = []
    private(set) var opened: [Opened] = []
    private let loader = DocumentLoader(fileSystem: LocalFileSystem(), settingsStore: InMemorySettingsStore())
    private let server: SocketServer
    private lazy var coordinator = SessionCoordinator(presenter: self, activator: self)
    private let changes = Changes()

    init(socketPath: String) throws {
        server = SocketServer(path: socketPath)
        try server.start(
            onRequest: { [unowned self] in coordinator.open($0, reply: $1) },
            onDisconnect: { [unowned self] in coordinator.clientDidDisconnect($0) }
        )
    }

    func until(_ condition: () -> Bool) async {
        await changes.until(condition)
    }

    func close(_ file: Opened, _ edit: Edit) {
        var outcome = CloseOutcome.aborted
        if let text = edit(file.document.text) {
            do {
                try loader.save(text, to: file.url, configuration: file.document.configuration)
                outcome = .finished
            } catch {
                Issue.record(error)
            }
        }
        coordinator.documentDidClose(file.id, outcome: outcome)
    }

    // MARK: Ports

    func present(_ presentation: DocumentPresentation) -> DocumentID {
        do {
            let url = try #require(presentation.fileURL)
            let file = Opened(id: presentation.id, url: url, document: try loader.load(url, viewOnly: presentation.viewOnly))
            opened.append(file)
            if !edits.isEmpty { close(file, edits.removeFirst()) }
            changes.notify()
        } catch {
            Issue.record(error)
            coordinator.documentDidClose(presentation.id, outcome: .aborted)
        }
        return presentation.id
    }

    func setMode(_ mode: DocumentMode, for id: DocumentID) {}
    func frontmostApplication() -> Int32? { nil }
    func activate(processID: Int32) {}
}

extension ClientConnection: RequestReplying {}
