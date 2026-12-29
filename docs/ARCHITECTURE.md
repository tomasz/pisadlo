# Architecture

Priorities, in order: launch speed, simplicity, stability, maintainability.
One SwiftPM package, Swift 6 language mode, no third-party dependencies, no
Xcode project, no storyboard or xib.

## Modules

```
PisadloWire ◄── PisadloCLI (executable `pisadlo`, in Brudnopis.app `brudnopis`)
     ▲  ▲
     │  └────────── PisadloIPC ◄──────────────┐
     │                                        │
PisadloAppCore ──► PisadloCore ◄── PisadloEditorKit ──► PisadloWire
     ▲                                  ▲     │
     └──────── PisadloAppKit ───────────┘ ◄───┤   (Pisadło.app)
     └──────── Brudnopis ───────────────┘ ◄───┘   (Brudnopis.app)
```

| Module | Contains | May import |
| --- | --- | --- |
| PisadloWire | Wire protocol messages and codec, the blocking client (`Wire.connect`, `Wire.perform`), CLI argument parser, socket path, exit codes | Swift stdlib, Darwin |
| PisadloCore | Pure text logic and its ports: document kinds, indent detection and the indent keys (`IndentEngine`), line endings, text codec, `.editorconfig`, `EditorConfiguration`; ports `FileSystem` and `SettingsStore` with their real adapters (`LocalFileSystem`, `UserDefaultsSettingsStore`) | Foundation |
| PisadloIPC | The app side of the wire protocol: `SocketServer`, `ClientConnection` | Dispatch, Darwin, PisadloWire |
| PisadloAppCore | Use cases: `SessionCoordinator` (open requests, wait bookkeeping), `DocumentLoader` (load, save, editor configuration resolution), `StatusText`/`TextPosition`. Reaches the UI only through ports | Foundation, Core, Wire |
| PisadloTestSupport | In-memory fakes of the Core ports; linked by test targets only | Foundation, Core |
| PisadloEditorKit | The `NSTextView`-based editor view (gutter, guides, status bar, indent keys) and `Theme`; the AppKit helpers both front ends need: `Activator`, `Benchmark`, and in DEBUG builds `Automation` | AppKit, Core, Wire (percent-encoding, for `Automation`) |
| PisadloAppKit | Pisadło, the AppKit front end: `NSDocument` subclasses, programmatic menu, `main.swift` | AppKit, AppCore, EditorKit, IPC |
| Brudnopis | Brudnopis, the SwiftUI front end: SwiftUI `App`, `WindowGroup`, commands and status bar around EditorKit's view (`NSViewRepresentable`) | SwiftUI, AppCore, EditorKit, IPC |
| PisadloCLI | The command of either app: `pisadlo`, or `brudnopis` when the file is named so | PisadloWire only |

Rules:

- PisadloCore and PisadloAppCore never import AppKit or SwiftUI.
- Nothing PisadloAppKit links may import SwiftUI.
- PisadloCLI links only libSystem, libswiftCore and (weakly, the compiler's own
  doing) libswift_Builtin_float. `make check` runs `otool -L` for both rules
  (the CLI rule on each bundle's copy), and CI runs it for each app. Loading
  Foundation costs about 0.9 ms of a 3 ms process start, which is why the
  protocol and its client live in their own Foundation-free module. The build
  system links Foundation into every executable regardless, so the CLI target
  passes `-dead_strip_dylibs`. Three things quietly pull in more libraries and
  are avoided in PisadloWire and PisadloCLI: Swift's `errno`, `stderr` and
  `fcntl` (overlay libraries), and top-level code in `main.swift` (main-actor
  isolated, so it loads the concurrency runtime).
- Dependencies are passed through initializers. Ports are protocols declared by
  the module that uses them: `FileSystem`, `SettingsStore` (Core);
  `DocumentPresenter`, `DocumentEvents`, `RequestReplying`, `AppActivating`
  (AppCore). UI and socket adapters live in the front ends and in PisadloIPC;
  the two Foundation-only adapters live next to their ports in PisadloCore.
  Two adapters are shared and adopt their AppCore port in each front end with an
  empty extension, so that their modules need not know AppCore:
  `ClientConnection` (IPC) is `RequestReplying`, `Activator` (EditorKit) is
  `AppActivating`.
- Product names must not differ only by case (`pisadlo` is the CLI, so no
  product is named `Pisadlo`); the Makefile renames the app executable when it
  assembles the bundle.

The system text engine is the wheel: editing, undo, the find bar, IME, spelling,
services and accessibility all come from `NSTextView`. Behavior conventions (CLI
flags, wait semantics, indent rules) follow BBEdit and Zed; none of their code is used.

## Launch sequence (AppKit front end)

Everything before the first window is on the critical path; everything else is deferred.

1. `main.swift` creates the delegate (the composition root: adapters, use cases,
   `DocumentController`) and starts listening on the socket. Only then does it
   create `NSApplication`, by hand (no `NSApplicationMain`, no nib): that alone
   takes about 45 ms, during which a CLI that launched the app can already
   connect and leave its request.
2. Documents arrive from the socket or from Launch Services (`open`, Finder,
   drag and drop, Open Recent). Both build the same `TextDocument`:
   `DocumentController.present` for the socket, the `make…Document` factories for
   AppKit. The window is shown with the text already loaded.
3. The main menu is built the first time the run loop goes idle, which is after
   the first window when a request was waiting.
4. State restoration is off (`isRestorable = false`); Open Recent is noted after
   the window is shown, and filled only when the menu opens.

### Launch time

`make bench` (`Support/bench.sh`; `make bench-<app>` for one) runs each release bundle's executable `RUNS`
times (default 20) per file with `PISADLO_BENCH=<file>`: the app opens the file
without taking focus, prints the milliseconds from process start (the kernel's
start time of the process) to the end of the first run-loop turn that leaves a
window on screen, its first frame committed, and exits (`Benchmark` in
EditorKit, the same code for both front ends).

Measured on an M-series Mac, macOS 27.3, medians of 15 to 20 runs; run-to-run
noise is about ±2 ms. The session's screen was locked during these runs, so the
frame was committed but not composited; expect somewhat different absolute
numbers on a visible desktop.

| | empty file | commit message | 1 MB, 16k lines |
| --- | --- | --- | --- |
| Pisadło (AppKit) | 128 ms | 132 ms | 138 ms |
| Brudnopis (SwiftUI) | 141 ms | 142 ms | 152 ms |

Brudnopis shows the same editor view 10 to 19 ms later (two runs of
`make bench`; 8 to 13 %): that is what loading SwiftUI and building the scene,
the hosting view and the menus cost on top of the AppKit launch both share. Its
executable is about 940 KB.

Where an empty file's 130 ms go: 4 ms to `main`, 4 ms composition root and
socket, 45 ms `NSApplication.shared`, 27 ms `finishLaunching`, 2 ms loading,
15 ms editor view, 13 ms window, 21 ms first layout, draw and commit. About
three quarters is AppKit starting up, which no build flag or design choice
here changes.

Decisions, each measured against the same build:

| Question | Numbers (empty / commit / 1 MB) | Decision |
| --- | --- | --- |
| `NSDocument` or a bare `NSWindow`? | 137 / 139 / 144 with, 130 / 131 / 137 without | Keep `NSDocument`: 7 ms buys the title and proxy icon, "Edited", the save panel, the unsaved-changes sheet, Open Recent and tabbing |
| TextKit 1 or 2? (gutter off for both) | TK1 135 / 140 / 142, TK2 135 / 140 / 146 | TextKit 1: no difference at launch, and its line fragments give the gutter exact geometry. Non-contiguous layout keeps large files from being laid out whole |
| Menu before or after the first window? | 137 / 139 / 144 before, 131 / 134 / 140 after | After (step 3) |
| Show the window before `finishLaunching`? | first frame 8 to 10 ms sooner, launch complete at the same time | No: it needs a nested run loop during launch for a 6 % gain |
| `-Osize` (empty / 1 MB) | 131 / 146 against 131 / 143 with `-O`, binary the same size | No |
| LTO (`-lto=llvm-thin`, `llvm-full`) | does not link: SwiftPM's per-module object link fails | No |
| `-dead_strip` | already passed by SwiftPM for release; adding it changes nothing | Nothing to add |

Pisadło's release executable is about 790 KB and links no SwiftUI.

## Brudnopis, the SwiftUI front end

`Brudnopis.app` (`make brudnopis`, bundle id `io.cudz.brudnopis`) is the same
program behind a SwiftUI shell. It uses the same ports, the same
`DocumentLoader` and the same `EditorView`. What is its own: the bundle id, and
with it the `UserDefaults` domain; its default socket (`io.cudz.brudnopis.sock`
in the per-user cache directory), so both apps can run side by side; and its
command, `brudnopis`.

Shape: `WindowGroup(for: Int.self)`, one window per document id, with its own
document model. `DocumentGroup` was ruled out: its document is created from a
`FileWrapper` without a URL (no `.editorconfig` lookup, no in-place save, no
document for a path that does not exist yet), and its API has no place to
decide how a close goes or to learn how it went, which wait mode needs.

| File | What it is |
| --- | --- |
| `BrudnopisApp.swift` | `main` (listen, then start SwiftUI), the scene, the application delegate |
| `AppModel.swift` | composition root and `DocumentPresenter`: the open documents, Open Recent, zoom |
| `Document.swift` | one open file: owns its `EditorView`, saves through `DocumentLoader`, wait-mode rules |
| `DocumentWindow.swift` | window content: the editor (`NSViewRepresentable`) over a SwiftUI status bar |
| `MenuCommands.swift` | Open, Open Recent, Save, Save As, zoom; the other menus are SwiftUI's own |

What is SwiftUI: the app lifecycle, windows and native tabbing (`WindowGroup`),
window titles, the menus (`Commands`, with the window's document as a focused
scene value), the status bar, and the question before closing an edited
document (`dismissalConfirmationDialog`). Where SwiftUI has nothing, the
smallest piece of AppKit stands in:

| Need | SwiftUI | Bridge |
| --- | --- | --- |
| Open a window for a socket request | `openWindow` exists only in the environment | the `App` reads it and hands it to `AppModel`; requests that come earlier are queued |
| Know that a window closed | `onDisappear` is about the view, not the window | `NSWindow.willCloseNotification` of the editor's window |
| Close without asking (Cmd+Return, Esc) | dismissing goes through the dialog | `NSWindow.close()` |
| "Edited" dot, proxy icon | no modifier outside `DocumentGroup` | `isDocumentEdited`, `representedURL` |
| Save panel, Open panel | `fileExporter`/`fileImporter` need a `FileDocument` or a window | `NSSavePanel` as a sheet, `NSOpenPanel` |
| Open Recent | only in `DocumentGroup` | `NSDocumentController`'s list in a SwiftUI `Menu` |
| Files from Finder | the scene would open an empty window per event | `application(_:open:)`; the scene handles no external events |
| Asking before quit | quits without asking | `applicationShouldTerminate` with one sheet |
| Listening before `NSApplication` exists | `App.main()` creates it | an own `main` that listens first |

What it does differently from the AppKit front end:

- Closing an edited ordinary document offers "Discard Changes" and "Cancel",
  not "Save": the dialog closes the window after any action, so a save that
  fails would lose the text. Quitting asks once for all such documents.
- The "Edited" dot and the question before closing mean "changed since the last
  save": undoing every change does not clear them (`NSDocument` follows the undo
  stack). What a close reports does not depend on that: there the text is
  compared with what was loaded or last saved, so Cmd+W after type-then-undo is
  `finished` in both front ends.
- A file changed on disk by another program is overwritten on save without a
  warning.
- An untitled window SwiftUI opens itself (launch, New Window) is shown empty
  for one update and then given its document; `WindowGroup`'s `defaultValue` is
  not usable for this, because SwiftUI also calls it without opening a window.
- The Edit menu is SwiftUI's `TextEditingCommands`: it has Find, and also
  spelling, substitutions and speech, which the AppKit menu leaves out.
- The window's frame is remembered by SwiftUI under its own defaults key.

Wait mode is the same state machine: Cmd+Return and Esc are the text view's
`onFinish`/`onAbort`, Cmd+W closes a waiting document without the dialog, and
the outcome is decided when the window reports its close (`aborted` after Esc or
with unsaved changes).

## Wire protocol

One request per connection, over a `SOCK_STREAM` unix socket at
`$PISADLO_SOCKET`, or else `io.cudz.pisadlo.sock` in the per-user cache
directory (`confstr(_CS_DARWIN_USER_CACHE_DIR)`; Brudnopis's default
is `io.cudz.brudnopis.sock` there). Lines are UTF-8 and end with
`\n`; fields are separated by one space; paths and messages are percent-encoded
(every byte outside `A-Za-z0-9-._~/`), so they contain no spaces or newlines.
`0` stands for an absent line or column.

```
client → app                         app → client
pisadlo 1                            ok
open wait view      (flags, any)     closed 0 finished
file 12 1 /abs/path/COMMIT_EDITMSG   closed 1 aborted
file 0 0 /abs/other%20file.txt       (or, instead of ok:)
end                                  error unsupported%20version
```

- No `file` lines: come forward with an empty untitled document.
- Without `wait` the app closes the connection after `ok`.
- With `wait` the app sends one `closed <index> <finished|aborted>` per file and
  closes the connection after the last one.
- The types are `OpenRequest`, `FileTarget`, `ServerMessage`, `CloseOutcome`;
  the codec is `OpenRequest.encoded()` / `OpenRequest(decoding:)` and
  `ServerMessage.encoded()` / `ServerMessage(line:)`. A reader has a whole
  request once it has seen `\nend\n`.
- The app rejects (`error …`) another version, unknown flags, relative paths and
  anything else malformed (`WireError`).

`CLICommand.parse` turns arguments into an `OpenRequest`. A position is given as
`+LINE[:COL]` before a file or `:LINE[:COL]` after it; because file names may
contain colons, a path that exists as typed always wins over reading a suffix
as a position. `--wait` without a file is a usage error.

### Socket and server

`SocketServer` (PisadloIPC) is the app's listener; the front end creates one,
calls `start(onRequest:onDisconnect:)` and adopts `RequestReplying` on
`ClientConnection` with an empty extension.

- The default socket directory is the per-user cache directory, which the
  system creates with mode 0700; the socket itself is 0600 and the server drops
  connections from any other user id (`PISADLO_SOCKET` may point anywhere). Not
  the per-user temporary directory beside it: `dirhelper` removes files from
  that one that were not accessed for three days, connecting to a socket does
  not count as access, and an app left running would lose its socket and lock.
- Single instance: the server holds an exclusive `flock` on `<socket>.lock` for
  as long as it listens. A second `start` throws `ServerError.alreadyRunning`
  and touches nothing. The kernel drops the lock when the process dies, so a
  socket file left by a crash is simply replaced by the next start.
- A socket path must fit `sockaddr_un` (103 bytes); a longer one is an error on
  both sides, never truncated.
- Everything runs on the main queue (one read `DispatchSource` per descriptor):
  requests are tiny and are handled on the main thread anyway.
- `onRequest` gets each complete, valid request with its connection. `onDisconnect`
  is called when a client goes away after its request was delivered and before
  `finish()`; the front end passes that to `SessionCoordinator.clientDidDisconnect`.
  Invalid requests are answered with `error …` without reaching the app.

### The `pisadlo` command

One target and one product, `pisadlo`. Each bundle gets a copy under its own
command name, and the copy goes by the name of the file it really is (the real
path of the executable, so through any symlink): named `brudnopis` it uses
Brudnopis's socket, bundle id and name in messages, under any other name
Pisadło's (`isBrudnopis` in `Launch.swift`).

1. Parse the arguments; make every path absolute against the working directory
   (`.`, `..` and symlinks are left for the app to resolve).
2. Connect. If nobody listens, launch the app and retry: from 2 ms, doubling to
   50 ms, for at most 10 s.
3. Send the request and read the replies (`Wire.perform`).

The app to launch is `$PISADLO_APP`, or else the bundle the real path of the
executable lies in (so a symlink in `/usr/local/bin` works), or else whatever
Launch Services finds for the bundle id. It is started with
`/usr/bin/open -g … --args -PisadloLaunchedByCLI YES`: in the background, because
the app brings itself forward when it presents the document, exactly as when it
was already running, and with a marker in the `UserDefaults` argument domain so
the app knows a request follows and does not open its own untitled window.

`open` was chosen over calling Launch Services directly after measuring both
with a background-only stub app (five launches each): the API had the socket up
after about 38 ms, `open` after about 45 ms, but linking CoreServices adds about
0.7 ms to every start, including the common warm one. The release CLI itself
starts and exits in about 0.25 ms more than an empty C program.

## Wait mode

Per document opened with `--wait` (`DocumentMode.wait`):

```
                 Cmd+S (save, stay)
                    ┌──────┐
                    ▼      │
  presented ──► editing ───┴─► closed: finished   Cmd+Return (save, close)
                    │                             Cmd+W with nothing unsaved
                    └────────► closed: aborted    Esc, Cmd+W with unsaved changes
                                                  (discarded, no sheet), app quit
```

One rule decides what a close is reported as, in both front ends:
`CloseOutcome(aborted:hasUnsavedChanges:)` (AppCore, unit-tested). Save As is
disabled while a document waits, because the client waits for the file it named.
Cmd+Return does nothing while an input method composes, and counts only Command,
Shift, Option and Control as modifiers (Caps Lock and the keypad's flags do not
stop it).

Other documents follow ordinary macOS rules, including the unsaved-changes
sheet. A wait request for a file that is already open as an ordinary document
does not turn that document into a waiting one. If it has unsaved changes it
stays ordinary (they were typed under the promise of a question before they are
lost) and the client waits for it to close: `finished` if saved, `aborted` if
discarded. If it has none it is closed and the file is opened afresh, because it
may have changed on disk since: git rewrites `COMMIT_EDITMSG` for every commit,
and a window left by an interrupted one must not put its old text back.

Quitting reviews ordinary documents only. Waiting ones are left alone until the
quit is certain and are then reported `aborted`; a cancelled quit leaves them
open with their text and their clients waiting. When the last document of a wait request closes, the app re-activates the
application that was frontmost when the request arrived (`AppActivating`). If the
client disconnects first, its documents stay open and become ordinary documents
(`DocumentPresenter.setMode`), unless another client still waits for them.
(A document that was already waiting when a second wait request named it is
reused as it is; both clients hear of its close.)

`SessionCoordinator` keeps these books; the front end owns the documents:

- Every document has a `DocumentID` from `SessionCoordinator.makeDocumentID()`,
  including those the front end opens itself (Finder, drag and drop).
- `DocumentPresenter.present` returns the id of the document now showing the
  file: the offered id for a newly opened one (also when an unedited ordinary
  document was closed to reopen the file), the existing id when the open
  document was kept. Two clients waiting for one file are both told when it closes.
- The front end reports every close with `documentDidClose(id, outcome)`; a file
  that cannot be opened is a close with `aborted`.
- `applicationWillTerminate` tells every waiter `aborted` for what is still open.

In the AppKit front end these rules are two methods and two overrides in
`TextDocument` (`finish`, `abort`; `canClose`, `close`) and one override in
`DocumentController`: `reviewUnsavedDocuments` takes the waiting documents off
the controller's list while AppKit reviews the others and puts them back when
the review has answered, passing the answer on to AppKit. The keys themselves are `EditorTextView.onFinish` / `onAbort`, set
only while a document waits. Esc first closes a visible find bar, does nothing
while an input method composes, and never reaches the text view while a
completion list is open (the list has its own window).

Exit codes of `pisadlo` (`ExitCode`):

| Code | Meaning |
| --- | --- |
| 0 | Opened; with `--wait`, every file closed `finished` |
| 1 | Some file closed `aborted`, or the connection dropped while waiting |
| 2 | Usage error |
| 3 | The app could not be found, launched or reached, or it refused the request |

Errors are one line on stderr, prefixed `pisadlo: `; a usage error is followed
by the usage text.

## Documents

A front end loads and saves through `DocumentLoader` (AppCore), which returns
the text, normalized to LF (unless the file mixes LF and CRLF, see below), with
its resolved `EditorConfiguration`:

| Aspect | Decided by, first match wins |
| --- | --- |
| Indent style and width | `.editorconfig`; Makefile → tabs; detected from content; `Settings` |
| Line endings | the file's terminator (LF for a file that mixes LF and CRLF); `end_of_line`; LF |
| Encoding | the file's (UTF-8, UTF-8 with BOM, UTF-16 with BOM, else ISO Latin 1); for new or empty files `charset`; UTF-8 |
| Trim trailing whitespace on save | never for patches; `trim_trailing_whitespace`; off |
| Final newline on save | `insert_final_newline`; on |
| Read-only | binary (NUL in the first 8000 bytes); larger than 10 MB; `--view`; not writable |
| Guides, gutter | commit messages: columns 72 and 50, no line numbers; others: line numbers, no guides |

- Decoding never fails and never loses bytes: ISO Latin 1 maps every byte to a
  character and back. Saving text the file's encoding cannot represent is an
  error, not a silent conversion.
- Existing files are never converted: `end_of_line` and `charset` only apply
  where the file has nothing to preserve. A file that mixes LF and CRLF is not
  normalized: its CRs stay in the text as characters and it is saved as LF, so
  every line keeps the terminator it had and new lines get LF.
- `FileSystem.write` overwrites in place instead of renaming a temporary file
  over the target, so symbolic links, hard links and permissions survive and git
  finds its `COMMIT_EDITMSG` changed under the path it handed out.
- Directories and devices are refused (`DocumentError.notAFile`); a path where
  nothing exists is an empty document created on save.

The indent keys are pure functions in `IndentEngine` (Core): (text, selection)
→ `TextEdit` in UTF-16 offsets, or `nil` for "let `NSTextView` do its default".
EditorKit only forwards the key and applies the edit as one undo step.

### Editor view

`EditorView` (EditorKit) is a scroll view with an `EditorTextView` and the status
bar, positioned with autoresizing masks (no Auto Layout on the launch path).
The column guides are drawn in `drawBackground`, behind the text, at
`textOrigin + column × advance` (`EditorMetrics`, the advance of a space in the
editor font, which also sets the tab stops). The gutter is an `NSRulerView`
that numbers line starts among the visible line fragments through `LineIndex`,
which counts from its last answer instead of from the top, and numbers the
empty last line only when it is on screen. The status bar's position is
computed only when the bar is shown, by one scan from the top of the text
(about 0.6 ms per MB); past 10 000 UTF-16 units into a line the column is that
distance instead of a count of characters. Text is saved in place through
`NSDocument.writeSafely`, and what a save changed (trimmed whitespace, final
newline) comes back into the view as one undoable edit that keeps the selection
on its text, does not scroll, and does not leave the document "Edited". New
windows are cascaded by hand, since they do not come from a nib.

## App bundle

`make pisadlo` assembles `build/Pisadło.app` from the SwiftPM release build and
signs it ad hoc (`make pisadlo CONFIG=debug` gives `build/debug/Pisadło.app`,
with the automation hook); `make brudnopis` does the same for `Brudnopis.app`.
Each builds only its own app product and the CLI, never the other app. One set
of rules in the Makefile serves both, from a three-line table per app (bundle
name, SwiftPM product, executable name) and the one `Support/Info.plist`
template; `check-<app>`, `bench-<app>`, `e2e-<app>`, `install-<app>` and
`uninstall-<app>` are the same rules per app.

```
Pisadło.app/Contents/Info.plist          from Support/Info.plist: name, id io.cudz.pisadlo, version from Wire.productVersion
                     MacOS/Pisadlo       the PisadloAppKit product, renamed
                     Helpers/pisadlo     the CLI; `make install-pisadlo` links it into BINDIR
Brudnopis.app/Contents/Info.plist        the same template, id io.cudz.brudnopis
                       MacOS/Brudnopis   the Brudnopis product
                       Helpers/brudnopis the same CLI, renamed; `make install-brudnopis` links it
```

The CLI is not in `MacOS` because `pisadlo` and `Pisadlo` are one name on a
case-insensitive volume. `Info.plist` declares `public.text` (editor) and
`public.data` (viewer), both with rank Alternate: offered in "Open With", never
taking a file type over. In code every file is one document type
(`TextDocument.typeName`); what the bytes are is `DocumentLoader`'s decision.

## Testing

All tests use Swift Testing (`import Testing`); `swift test` runs everything
except end-to-end.

- **Unit** — `PisadloWireTests`, `PisadloCoreTests`, `PisadloAppCoreTests`:
  pure logic and use cases against in-memory fakes of the ports. No disk, no
  sockets, no windows. `PisadloEditorKitTests` puts the real AppKit views into
  windows that are never shown, so it needs a window server.
- **Integration** — `PisadloIPCTests` and `LocalFileSystemTests`: real unix
  sockets and real files in a per-test temporary directory, plus the built
  `pisadlo` binary against a `SocketServer` standing in for the app. They never
  use the user's own socket and never launch an app: `PISADLO_SOCKET` and
  `PISADLO_APP` always point into the test's directory. Waiting is done on
  conditions (`FakeApp.until`), not sleeps.
- **End-to-end** — `PisadloE2ETests`: both assembled debug bundles, each driven
  through its bundled CLI and the automation hook; every test runs for both
  front ends. Skipped unless `PISADLO_E2E` names an app (`pisadlo`,
  `brudnopis`), which `make e2e-<app>` does after building that app's debug
  bundle; `make e2e` is one after the other. Each test has its own directory in the per-user
  temporary directory, with its files and its socket, and its own app instance
  (`Session`), which it quits when done (and kills if that fails); tests run one
  at a time. The app is started directly, except in the cold-launch test, where
  the CLI starts it. Covered: cold launch and warm open with a position; finish
  (typed text saved; UTF-16, CRLF and `.editorconfig`'s final-newline and
  trimming rules kept); abort by Esc and by Cmd+W; clean close; Cmd+S then
  close; two files in one request; quit while waiting, and a cancelled quit;
  a wait request for a file that is already open, edited or not; Save As while
  waiting; window placement; `--view`; and a real
  `git commit`, aborted and completed, with the CLI as `GIT_EDITOR` and none of
  the user's git configuration. Waiting is done on conditions (`poll`), with a
  timeout, never on sleeps.

`.github/workflows/ci.yml` runs on GitHub's `xcode-27` runner (macOS 27) with
Xcode 27.3: one job with `make build` and `make test`, and one job per app with
`make check-<app>` and `make e2e-<app>`. All of them must pass.

### Automation hook

Compiled only under `#if DEBUG` (`SocketServer.onAutomation`,
`PisadloEditorKit/Automation.swift`, to which each front end hands its documents);
a release build answers such a request with
`error malformed…`. It stands in for the keyboard and for looking at the
screen, so tests need neither synthetic system keystrokes nor screen-recording
permission. One command per connection, on the app's ordinary socket:

```
client → app                                    app → client
automation                                      ok [key=value …]
<command> [<absolute path> [<argument>]]        (or) error <message>
end
```

Fields are separated by one space and percent-encoded like the wire protocol;
so are the values in the reply.

| Command | Effect |
| --- | --- |
| `app` | `pid`, `documents` (count) |
| `state <path>` | `edited mode readonly gutter guide sheet selection origin tabs status` of the document showing that file (`origin`: the window's top left corner) |
| `text <path>` | the editor's text (up to what fits one socket buffer, 8 KB) |
| `type <path> <text>` | each character as a key event |
| `key <path> <chord>` | a key: `[cmd+][shift+][alt+]` and `return`, `escape`, `tab`, `backspace`, `plus` or a character |
| `button <path> <title>` | clicks the button with that title in the sheet on the document's window |
| `quit` | terminates the app |

Keys take the real route: plain keys are posted to the application's event queue
(so undo groups close as they do for typing); Command chords go to the window's
views and then to the main-menu item with that key equivalent, validated and
sent along the window's responder chain, because an inactive app has no key
window to route them. SwiftUI builds the menu items that act on a window (Close,
and its commands that read a focused value: Save, Save As) only for a key
window, so for those the hook calls what the item would call
(`performClose`, `Automation.Document.unbuiltMenuItems`): in an inactive app
SwiftUI's wiring of these three items is not exercised. Keys are handled after
the reply, from a timer rather than the main queue (a quit that asks runs a
modal session, under which the main queue, and the socket with it, would stand
still), so a client polls `state`. A plain key goes to the application's key
window whatever window its event names, so the hook makes the document's
window key first.

Started with `PISADLO_BACKGROUND=1` (DEBUG only), the app never activates
itself, shows no modal error alerts and records no recent documents. A DEBUG
build of the CLI passes that variable on to the app it launches.
