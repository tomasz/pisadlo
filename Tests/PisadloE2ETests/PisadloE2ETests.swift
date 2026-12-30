import Foundation
import Testing

/// End-to-end tests drive the assembled debug app bundles through the real CLI,
/// so they run only from `make e2e-<app>`, which builds one and names it in PISADLO_E2E.
/// One app at a time: every test starts and quits its own.
@Suite(.enabled(if: !FrontEnd.all.isEmpty), .serialized, .timeLimit(.minutes(2)))
struct EndToEnd {
    /// Experiment, not to be merged: after a number of crashes, `open` stops launching the app.
    /// What state is everything in then, and what gets it out of it?
    @Test(arguments: FrontEnd.all)
    func experiment(frontEnd: FrontEnd) throws {
        func shell(_ script: String) throws -> String {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "exec 2>&1; " + script]
            process.standardOutput = output
            try process.run()
            return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let name = frontEnd.command == "pisadlo" ? "Pisad" : "Brudnopis"
        let ps = "ps -axo pid,ppid,stat,etime,command | grep -E '\(name)|/usr/bin/open' | grep -v grep | cut -c1-230"
        let end = Date(timeIntervalSinceNow: 60)
        var rounds = 0, isStuck = false
        while Date() < end, !isStuck {
            try Session.run(frontEnd, startApp: false) { session in
                rounds += 1
                let files = try (0..<4).map { try session.file("\($0).txt", "x\n") }
                _ = try session.cli("--wait", files[0].path)
                guard poll(timeout: 4, { session.state(files[0]) != nil }) else {
                    isStuck = true
                    return print("EXPERIMENT stuck in round \(rounds)\n\(try shell(ps))")
                }
                session.killApp()
                for file in files { _ = try session.cli("--wait", file.path) }
                if !poll(timeout: 4, { files.allSatisfy { session.state($0) != nil } }) {
                    print("EXPERIMENT lost in round \(rounds): \(files.map { session.state($0) != nil })\n\(try shell(ps))")
                }
            }
        }
        print("EXPERIMENT \(rounds) rounds, stuck \(isStuck)")
        guard isStuck else { return }
        let bundle = frontEnd.bundle.path
        let start = "open -g -a '\(bundle)' --args -PisadloLaunchedByCLI YES & p=$!; sleep 3; kill $p && echo 'open hung' || { wait $p; echo open: $?; }; \(ps)"
        for (title, script) in [
            ("processes", ps),
            ("lsappinfo", "lsappinfo list | grep -A12 -i '\(name)' | head -60"),
            ("launchctl", "launchctl print gui/$(id -u) | grep -i cudz | head; launchctl list | grep -i cudz"),
            ("open again", start),
            ("without left over open processes", "pkill -x open; \(start)"),
            ("open -n", start.replacingOccurrences(of: "open -g", with: "open -n -g")),
            ("log", "log show --last 40s --style compact --predicate 'process == \"open\" OR process == \"launchservicesd\" OR process == \"lsd\" OR process == \"runningboardd\" OR process == \"CoreServicesUIAgent\"' | grep -iE 'cudz|\(name)|error|fail|denied|throttl' | tail -40 | cut -c1-400"),
        ] {
            print("EXPERIMENT == \(title)\n\(try shell(script))")
        }
        print("EXPERIMENT end \(try shell("pkill -9 -f '\(bundle)/Contents/MacOS'"))")
    }

    @Test(arguments: FrontEnd.all)
    func coldLaunchThenWarmOpen(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd, startApp: false) { session in
            let first = try session.file("first.txt", "one\ntwo\n")
            #expect(try session.exitCode(of: session.cli(first.path)) == 0)
            let state = try session.opened(first, mode: "normal")
            #expect(state["gutter"] == "1")
            #expect(state["readonly"] == "none")
            // Launched by the CLI: no untitled window next to the requested file.
            #expect(session.automation("app")?["documents"] == "1")

            let second = try session.file("second.txt", "one\ntwo\n")
            #expect(try session.exitCode(of: session.cli("\(second.path):2:3")) == 0)
            let warm = try session.opened(second, mode: "normal")
            #expect(warm["selection"] == "6")
            #expect(warm["status"]?.hasPrefix("2:3") == true)
            #expect(session.automation("app")?["documents"] == "2")
        }
    }

    @Test(arguments: FrontEnd.all)
    func finishSavesAndPreservesTheFileFormat(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            _ = try session.file(".editorconfig", """
                root = true
                [*.txt]
                insert_final_newline = true
                trim_trailing_whitespace = true
                [*.raw]
                insert_final_newline = false
                """)
            // UTF-16 with a byte order mark, CRLF, trailing spaces, no final newline.
            let text = try session.file("text.txt", try #require("one  \r\ntwo".data(using: .utf16)))
            let raw = try session.file("data.raw", "one")
            let link = session.directory.appendingPathComponent("link.txt")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: text)
            let cli = try session.cli("--wait", link.path, raw.path)

            for file in [link, raw] {
                #expect(cli.isRunning)  // until every file of the request is closed
                _ = try session.opened(file, mode: "wait")
                try session.type("zażółć ", in: file)
                try session.key("cmd+return", in: file)
                try #require(poll { session.state(file) == nil }, "\(file.lastPathComponent) did not close")
            }
            #expect(try session.exitCode(of: cli) == 0)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == text.path)
            #expect(try Data(contentsOf: text) == "zażółć one\r\ntwo\r\n".data(using: .utf16))
            #expect(try Data(contentsOf: raw) == Data("zażółć one".utf8))
        }
    }

    @Test(arguments: FrontEnd.all, ["escape", "cmd+w"])
    func abortDiscardsWithoutAsking(frontEnd: FrontEnd, chord: String) throws {
        try Session.run(frontEnd) { session in
            let file = try session.file("notes.txt", "original\n")
            let cli = try session.cli("--wait", file.path)
            _ = try session.opened(file, mode: "wait")
            // Back to the last Cmd+S, not to what was opened.
            try session.type("saved ", in: file)
            try session.key("cmd+s", in: file)
            try #require(poll { session.state(file)?["edited"] == "0" }, "Cmd+S did not save")
            try session.type("discarded", in: file)
            try session.key(chord, in: file)
            #expect(try session.exitCode(of: cli) == 1)
            #expect(try String(contentsOf: file, encoding: .utf8) == "saved original\n")
            #expect(session.state(file) == nil)
        }
    }

    @Test(arguments: FrontEnd.all)
    func closingWithNothingUnsavedSucceeds(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let untouched = try session.file("untouched.txt", "original\n")
            var cli = try session.cli("--wait", untouched.path)
            _ = try session.opened(untouched, mode: "wait")
            try session.key("cmd+w", in: untouched)
            #expect(try session.exitCode(of: cli) == 0)
            #expect(try String(contentsOf: untouched, encoding: .utf8) == "original\n")

            // No final newline: the save adds one, and the document must not count as edited for it.
            let saved = try session.file("saved.txt", "original")
            cli = try session.cli("--wait", saved.path)
            _ = try session.opened(saved, mode: "wait")
            try session.type("kept ", in: saved)
            try session.key("cmd+s", in: saved)
            try #require(poll { session.state(saved)?["edited"] == "0" }, "Cmd+S did not save")
            #expect(cli.isRunning)
            try session.key("cmd+w", in: saved)
            #expect(try session.exitCode(of: cli) == 0)
            #expect(try String(contentsOf: saved, encoding: .utf8) == "kept original\n")
        }
    }

    /// A save that itself changes the text must not hide what is typed next: closing
    /// would then lose it without asking.
    @Test(arguments: FrontEnd.all, ["cmd+s", "saveas"])
    func typingAfterASaveThatChangedTheTextIsUnsaved(frontEnd: FrontEnd, save: String) throws {
        try Session.run(frontEnd) { session in
            // No final newline: the save adds one.
            var file = try session.file("notes.txt", "one")
            #expect(try session.exitCode(of: session.cli(file.path)) == 0)
            _ = try session.opened(file, mode: "normal")
            var typed = ""
            if save == "saveas" {
                // Nothing typed before: the save's own edit is the only one.
                let copy = session.directory.appendingPathComponent("copy.txt")
                session.automation("saveas", file.path, copy.path)
                file = copy
            } else {
                typed = "a"
                try session.type(typed, in: file)
                try session.key(save, in: file)
            }
            try #require(poll { session.text(file) == typed + "one\n" && session.state(file)?["edited"] == "0" }, "not saved")

            session.automation("type", file.path, "b")
            try #require(poll { session.text(file) == typed + "bone\n" }, "the text was not typed")
            #expect(poll(timeout: 3) { session.state(file)?["edited"] == "1" })
            try session.key("cmd+w", in: file)
            try #require(poll(timeout: 3) { session.state(file)?["sheet"] == "1" }, "closing did not ask")
            // Leave nothing that would hold up quitting.
            try #require(session.automation("button", file.path, "Cancel") != nil)
            try #require(poll { session.state(file)?["sheet"] == "0" }, "the sheet did not go away")
            try session.key("cmd+s", in: file)
            #expect(poll { session.state(file)?["edited"] == "0" })
        }
    }

    /// What the user typed is still there, and so is the client, when a save fails.
    @Test(arguments: FrontEnd.all)
    func aFailedSaveKeepsTheDocumentAndTheClient(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let original = Data([0x63, 0x61, 0x66, 0xE9, 0x0A])  // "café" in Latin 1, which has no "ł"
            let file = try session.file("latin.txt", original)
            let cli = try session.cli("--wait", file.path)
            _ = try session.opened(file, mode: "wait")
            try session.type("ł", in: file)
            for chord in ["cmd+return", "cmd+s"] {
                try session.key(chord, in: file)
                try #require(poll { session.state(file)?["sheet"] == "1" }, "\(chord) did not show the error")
                try #require(session.automation("button", file.path, "OK") != nil)
                try #require(poll { session.state(file)?["sheet"] == "0" }, "the sheet did not go away")
            }
            #expect(cli.isRunning)
            #expect(session.text(file) == "łcafé\n")
            #expect(try Data(contentsOf: file) == original)
            try session.key("cmd+w", in: file)
            #expect(try session.exitCode(of: cli) == 1)
            #expect(try Data(contentsOf: file) == original)
        }
    }

    /// Finishing means "what I see is what I want", whatever happened to the file meanwhile.
    @Test(arguments: FrontEnd.all)
    func finishingWritesAFileThatWasChangedOrDeleted(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let changed = try session.file("changed.txt", "original\n")
            let deleted = try session.file("deleted.txt", "original\n")
            let cli = try session.cli("--wait", changed.path, deleted.path)
            for file in [changed, deleted] {
                _ = try session.opened(file, mode: "wait")
                try session.type("typed ", in: file)
            }
            try Data("by another program\n".utf8).write(to: changed)
            try FileManager.default.removeItem(at: deleted)
            #expect(session.automation("app")?["documents"] == "2")
            for file in [changed, deleted] { try session.key("cmd+return", in: file) }
            #expect(try session.exitCode(of: cli) == 0)
            #expect(try String(contentsOf: changed, encoding: .utf8) == "typed original\n")
            #expect(try String(contentsOf: deleted, encoding: .utf8) == "typed original\n")
        }
    }

    @Test(arguments: FrontEnd.all)
    func finishingAReadOnlyDocumentLeavesTheFileAlone(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            // Without a final newline, which a save would add.
            let locked = try session.file("locked.txt", "locked")
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: locked.path)
            let binary = try session.file("binary", "a\u{0}b")
            let cli = try session.cli("--wait", locked.path, binary.path)
            #expect(try session.opened(locked, mode: "wait")["readonly"] == "unwritable")
            #expect(try session.opened(binary, mode: "wait")["readonly"] == "binary")
            for file in [locked, binary] { try session.key("cmd+return", in: file) }
            #expect(try session.exitCode(of: cli) == 0)
            #expect(try Data(contentsOf: locked) == Data("locked".utf8))
            #expect(try Data(contentsOf: binary) == Data("a\u{0}b".utf8))
        }
    }

    /// Ctrl-C in the terminal: what was typed stays, and is asked about before it is lost.
    /// So is the first change to an ordinary document. Several times, because Cmd+W follows
    /// at once and used to win a race with SwiftUI about one time in four.
    @Test(arguments: FrontEnd.all)
    func closingRightAfterAChangeAsks(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            for index in 0..<10 {
                let message = try session.file("message \(index)", "\n")
                let cli = try session.cli("--wait", message.path)
                _ = try session.opened(message, mode: "wait")
                try session.type("typed", in: message)
                cli.interrupt()
                _ = try session.opened(message, mode: "normal")
                try session.key("cmd+w", in: message)
                try #require(poll { session.state(message)?["sheet"] == "1" }, "closing did not ask after Ctrl-C")
                #expect(session.text(message) == "typed\n")

                let notes = try session.file("notes \(index)", "\n")
                #expect(try session.exitCode(of: session.cli(notes.path)) == 0)
                _ = try session.opened(notes, mode: "normal")
                try session.type("x", in: notes)
                try session.key("cmd+w", in: notes)
                try #require(poll { session.state(notes)?["sheet"] == "1" }, "closing did not ask after typing")
            }
        }
    }

    /// The client hears of it, and the socket left behind does not stop the next launch.
    @Test(arguments: FrontEnd.all)
    func aCrashAbortsTheWaiterAndTheNextOpenLaunchesAgain(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let file = try session.file("notes.txt", "original\n")
            let cli = try session.cli("--wait", file.path)
            _ = try session.opened(file, mode: "wait")
            try session.type("lost", in: file)
            session.killApp()
            #expect(try session.exitCode(of: cli) == 1)
            #expect(try String(contentsOf: file, encoding: .utf8) == "original\n")

            #expect(try session.exitCode(of: session.cli(file.path)) == 0)
            _ = try session.opened(file, mode: "normal")
        }
    }

    @Test(arguments: FrontEnd.all)
    func simultaneousColdLaunchesShareOneApp(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd, startApp: false) { session in
            let files = try ["first.txt", "second.txt", "third.txt"].map { try session.file($0, "x\n") }
            let clients = try files.map { try session.cli("--wait", $0.path) }
            for file in files { _ = try session.opened(file, mode: "wait") }
            #expect(session.automation("app")?["documents"] == "3")
            for (file, client) in zip(files, clients) {
                try session.key("cmd+return", in: file)
                #expect(try session.exitCode(of: client) == 0)
            }
        }
    }

    @Test(arguments: FrontEnd.all)
    func quittingTheAppAbortsWaiters(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let file = try session.file("notes.txt", "original\n")
            let cli = try session.cli("--wait", file.path)
            _ = try session.opened(file, mode: "wait")
            try session.type("discarded", in: file)
            try #require(session.automation("quit") != nil)
            #expect(try session.exitCode(of: cli) == 1)
            #expect(try String(contentsOf: file, encoding: .utf8) == "original\n")
        }
    }

    @Test(arguments: FrontEnd.all)
    func cancellingAQuitKeepsWaitingDocuments(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let notes = try session.file("notes.txt", "original\n")
            #expect(try session.exitCode(of: session.cli(notes.path)) == 0)
            _ = try session.opened(notes, mode: "normal")
            try session.type("unsaved ", in: notes)
            let message = try session.file("COMMIT_EDITMSG", "\n")
            let cli = try session.cli("--wait", message.path)
            _ = try session.opened(message, mode: "wait")
            try session.type("Subject", in: message)

            try #require(session.automation("quit") != nil)
            try #require(poll { session.state(notes)?["sheet"] == "1" }, "quitting did not ask about the ordinary document")
            #expect(cli.isRunning)
            try #require(session.automation("button", notes.path, "Cancel") != nil)
            try #require(poll { session.state(notes)?["sheet"] == "0" }, "the sheet did not go away")
            #expect(cli.isRunning)
            #expect(session.state(message)?["mode"] == "wait")
            #expect(session.text(message) == "Subject\n")

            try session.key("cmd+return", in: message)
            #expect(try session.exitCode(of: cli) == 0)
            #expect(try String(contentsOf: message, encoding: .utf8) == "Subject\n")
        }
    }

    /// Git rewrites its files: what a waiting document shows is what is on disk now,
    /// not what a window left over from an interrupted `git commit` still had.
    @Test(arguments: FrontEnd.all)
    func aWaitRequestReopensAnUneditedDocument(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let file = try session.file("git-rebase-todo", "pick 111 one\n")
            var cli = try session.cli("--wait", file.path)
            _ = try session.opened(file, mode: "wait")
            cli.interrupt()
            #expect(try session.exitCode(of: cli) != 0)
            _ = try session.opened(file, mode: "normal")

            try Data("pick 222 two\n".utf8).write(to: file)
            cli = try session.cli("--wait", file.path)
            try #require(poll { session.text(file) == "pick 222 two\n" }, "the document still shows the old file")
            _ = try session.opened(file, mode: "wait")
            #expect(session.automation("app")?["documents"] == "1")
            try session.key("cmd+return", in: file)
            #expect(try session.exitCode(of: cli) == 0)
            #expect(try String(contentsOf: file, encoding: .utf8) == "pick 222 two\n")
        }
    }

    /// Changes made under ordinary rules keep the question before they are lost,
    /// also when a wait request for the file arrives later.
    @Test(arguments: FrontEnd.all)
    func aWaitRequestLeavesAnEditedDocumentOrdinary(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let file = try session.file("notes.txt", "original\n")
            #expect(try session.exitCode(of: session.cli(file.path)) == 0)
            _ = try session.opened(file, mode: "normal")
            try session.type("typed ", in: file)

            // The position tells when the request has arrived.
            let cli = try session.cli("--wait", "\(file.path):2")
            try #require(poll { session.state(file)?["selection"] == "15" }, "the wait request did not arrive")
            #expect(session.state(file)?["mode"] == "normal")
            try session.key("cmd+w", in: file)
            try #require(poll { session.state(file)?["sheet"] == "1" }, "closing did not ask")
            try #require(session.automation("button", file.path, "Cancel") != nil)
            try #require(poll { session.state(file)?["sheet"] == "0" }, "the sheet did not go away")
            #expect(session.text(file) == "typed original\n")
            #expect(cli.isRunning)

            try session.key("cmd+s", in: file)
            try #require(poll { session.state(file)?["edited"] == "0" }, "Cmd+S did not save")
            // Saved, so the next wait request reopens it as a waiting document, and the
            // first client hears that its document closed with nothing unsaved.
            let second = try session.cli("--wait", file.path)
            #expect(try session.exitCode(of: cli) == 0)
            _ = try session.opened(file, mode: "wait")
            try session.key("cmd+return", in: file)
            #expect(try session.exitCode(of: second) == 0)
            #expect(try String(contentsOf: file, encoding: .utf8) == "typed original\n")
        }
    }

    @Test(arguments: FrontEnd.all)
    func saveAsIsNotOfferedWhileWaiting(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let file = try session.file("notes.txt", "original\n")
            let cli = try session.cli("--wait", file.path)
            _ = try session.opened(file, mode: "wait")
            // Keys are handled in order: once the typed text shows, Save As was handled too.
            try session.key("cmd+shift+s", in: file)
            try session.type("x", in: file)
            #expect(session.state(file)?["sheet"] == "0")
            try session.key("escape", in: file)
            #expect(try session.exitCode(of: cli) == 1)
        }
    }

    @Test(arguments: FrontEnd.all)
    func saveAsResolvesTheIndentationForTheNewPath(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let other = session.directory.appendingPathComponent("other")
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
            _ = try session.file(".editorconfig", "root = true\n[*]\nindent_style = space\nindent_size = 2\n")
            _ = try session.file("other/.editorconfig", "root = true\n[*.txt]\nindent_style = space\nindent_size = 3\n")
            let original = try session.file("notes.txt", "one\r\ntwo")
            #expect(try session.exitCode(of: session.cli(original.path)) == 0)
            #expect(try session.opened(original, mode: "normal")["status"] == "1:1     Spaces: 2     CRLF")
            try session.type("typed ", in: original)
            try #require(poll { session.text(original) == "typed one\ntwo" }, "the text was not typed")

            // A directory with another .editorconfig. Only the indentation follows the path.
            let moved = other.appendingPathComponent("notes.txt")
            session.automation("saveas", original.path, moved.path)
            try #require(poll { session.state(moved)?["edited"] == "0" }, "Save As did not save")
            #expect(session.state(moved)?["status"] == "1:7     Spaces: 3     CRLF")
            #expect(try Data(contentsOf: moved) == Data("typed one\r\ntwo\r\n".utf8))
            #expect(try Data(contentsOf: original) == Data("one\r\ntwo".utf8))

            let makefile = other.appendingPathComponent("Makefile")
            session.automation("saveas", moved.path, makefile.path)
            try #require(poll { session.state(makefile)?["edited"] == "0" }, "Save As did not save")
            #expect(session.state(makefile)?["status"] == "1:7     Tabs: 4     CRLF")

            // A Save As that fails (no such directory) changes nothing.
            let failed = session.directory.appendingPathComponent("missing/notes.txt")
            session.automation("saveas", makefile.path, failed.path)
            #expect(session.state(failed) == nil)
            #expect(session.state(makefile)?["status"] == "1:7     Tabs: 4     CRLF")
        }
    }

    /// An empty context line of a patch is a single space: trimming it corrupts the patch.
    @Test(arguments: FrontEnd.all)
    func saveAsFollowsTheSaveRulesOfTheNewPath(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            _ = try session.file(".editorconfig", "root = true\n[*]\ntrim_trailing_whitespace = true\n")
            let notes = try session.file("notes.txt", "@@\n \n+x\n")
            #expect(try session.exitCode(of: session.cli(notes.path)) == 0)
            _ = try session.opened(notes, mode: "normal")

            let patch = session.directory.appendingPathComponent("change.patch")
            session.automation("saveas", notes.path, patch.path)
            try #require(poll { session.state(patch)?["edited"] == "0" }, "Save As did not save")
            #expect(try String(contentsOf: patch, encoding: .utf8) == "@@\n \n+x\n")

            // Later saves too.
            try session.type("a", in: patch)
            try session.key("cmd+s", in: patch)
            try #require(poll { session.state(patch)?["edited"] == "0" }, "Cmd+S did not save")
            #expect(try String(contentsOf: patch, encoding: .utf8) == "a@@\n \n+x\n")

            // And back to a path where trailing whitespace is trimmed.
            let trimmed = session.directory.appendingPathComponent("trimmed.txt")
            session.automation("saveas", patch.path, trimmed.path)
            try #require(poll { session.state(trimmed)?["edited"] == "0" }, "Save As did not save")
            #expect(try String(contentsOf: trimmed, encoding: .utf8) == "a@@\n\n+x\n")
        }
    }

    @Test(arguments: FrontEnd.all)
    func windowsDoNotCoverEachOther(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let first = try session.file("first.txt", "1\n")
            let second = try session.file("second.txt", "2\n")
            #expect(try session.exitCode(of: session.cli(first.path, second.path)) == 0)
            _ = try session.opened(first, mode: "normal")
            _ = try session.opened(second, mode: "normal")
            // Unless the system puts them in one window as tabs.
            #expect(poll(timeout: 5) {
                let (one, two) = (session.state(first), session.state(second))
                return one?["origin"] != two?["origin"] || two?["tabs"] != "1"
            })
        }
    }

    @Test(arguments: FrontEnd.all)
    func viewOpensReadOnly(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let file = try session.file("notes.txt", "original\n")
            let cli = try session.cli("--wait", "--view", file.path)
            let state = try session.opened(file, mode: "wait")
            #expect(state["readonly"] == "viewOnly")
            #expect(state["status"]?.contains("Read-only") == true)

            // Keys are handled in order, so by the time Esc has closed the document
            // the typed character was handled too; the state before that is a bonus.
            try #require(session.automation("type", file.path, "x") != nil)
            #expect(session.text(file) == "original\n")
            #expect(session.state(file)?["edited"] == "0")
            try session.key("escape", in: file)
            #expect(try session.exitCode(of: cli) == 1)
            #expect(try String(contentsOf: file, encoding: .utf8) == "original\n")
        }
    }

    /// A real `git commit` with the built CLI as its editor: aborted, then finished.
    @Test(arguments: FrontEnd.all)
    func gitCommit(frontEnd: FrontEnd) throws {
        try Session.run(frontEnd) { session in
            let repository = session.directory.appendingPathComponent("repo")
            let message = repository.appendingPathComponent(".git/COMMIT_EDITMSG")
            // Nothing of the user's git setup: no global or system config, no signing, no hooks.
            let environment = session.environment.merging([
                "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
                "GIT_AUTHOR_NAME": "E2E", "GIT_AUTHOR_EMAIL": "e2e@example.invalid",
                "GIT_COMMITTER_NAME": "E2E", "GIT_COMMITTER_EMAIL": "e2e@example.invalid",
                "GIT_EDITOR": "'\(frontEnd.cli.path)' --wait",
            ]) { $1 }
            func git(_ arguments: String..., output: Pipe? = nil) throws -> Process {
                try session.start(URL(fileURLWithPath: "/usr/bin/git"), arguments, in: repository, environment: environment, output: output)
            }
            try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: false)
            #expect(try session.exitCode(of: git("init", "--quiet")) == 0)
            try Data("hello\n".utf8).write(to: repository.appendingPathComponent("hello.txt"))
            #expect(try session.exitCode(of: git("add", "hello.txt")) == 0)

            var commit = try git("commit")
            let state = try session.opened(message, mode: "wait")
            #expect(state["guide"] == "72")
            #expect(state["gutter"] == "0")
            try session.type("Never committed", in: message)
            try session.key("escape", in: message)
            #expect(try session.exitCode(of: commit) != 0)
            #expect(try session.exitCode(of: git("rev-parse", "--verify", "--quiet", "HEAD")) != 0)

            commit = try git("commit")
            _ = try session.opened(message, mode: "wait")
            try session.type("Add a greeting", in: message)
            try session.key("cmd+return", in: message)
            #expect(try session.exitCode(of: commit) == 0)
            let log = Pipe()
            #expect(try session.exitCode(of: git("log", "--format=%s", "--name-only", output: log)) == 0)
            #expect(String(decoding: log.fileHandleForReading.availableData, as: UTF8.self) == "Add a greeting\n\nhello.txt\n")
        }
    }
}
