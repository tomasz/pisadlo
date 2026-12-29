# Pisadło

Pisadło is the lightest possible native macOS plain-text editor: built to be
git's editor and a quick file previewer, and to be on screen before you notice
it launching (about 130 ms from process start to first window on an Apple
silicon Mac). It is the system text view in a window, with a line-number gutter, a status bar and, for commit messages, the
72- and 50-column guides. There is no syntax highlighting, no settings window
and no theme: fonts and colors are the system's.

It comes with a tiny command, `pisadlo`, that hands files to the running app
and can block until you are done with them.

The same package builds a second app, Brudnopis: the same editor behind a
SwiftUI shell instead of an AppKit one, with its own command `brudnopis`, its
own socket and its own settings (`io.cudz.brudnopis`). The two are built,
installed and run independently; what follows describes Pisadło and holds for
Brudnopis with the names swapped.

Requires macOS 26 or later.

## Install

Building needs Swift 6.4 (Xcode 27.3). There are no dependencies.

    make install-pisadlo

This builds `Pisadło.app`, signs it ad hoc, copies it to `/Applications` and
links the command into `/usr/local/bin`. Use `PREFIX=…` and `BINDIR=…` for other
places (`sudo` if they are not yours to write), and `make uninstall-pisadlo` to
undo. `make install-brudnopis` does the same for `Brudnopis.app` and `brudnopis`.

## Git

    git config --global core.editor "pisadlo --wait"

`git commit` then opens the message in Pisadło and continues when you close it:

| Key | In a document opened with `--wait` | `pisadlo` exits with |
| --- | --- | --- |
| Cmd+Return | save and close | 0 |
| Cmd+S | save, keep open | |
| Cmd+W | close; unsaved changes are discarded without asking | 0 if nothing was unsaved, else 1 |
| Esc | discard and close, without asking | 1 |
| Cmd+Q | quit; waiting documents are discarded | 1 |

Esc first closes the find bar if it is open. Git treats exit 1 as "commit
aborted". When the last document of a request closes, the application that was
in front before (your terminal) comes forward again. Cmd+Q asks about ordinary
documents first; if you cancel, waiting documents stay as they were. Save As is
off while a document waits. Documents opened without `--wait` behave like any
macOS document and ask before losing changes.

A file that is already open is opened afresh for `--wait`, so you edit what is
on disk now. If it has unsaved changes it stays an ordinary document instead,
with the usual question before anything is lost, and `pisadlo` waits until it
is closed: 0 if saved, 1 if the changes were discarded.

## Command

    pisadlo [-w|--wait] [--view] [+LINE[:COL]] FILE[:LINE[:COL]] ...

    pisadlo notes.txt             open (the app is started if it is not running)
    pisadlo main.c:120:8          open at line 120, column 8 (or: +120:8 main.c)
    pisadlo --view server.log     open read-only
    pisadlo --wait a.txt b.txt    return when both are closed
    pisadlo                       a new, untitled document

A file that does not exist yet is created on the first save. Files you cannot
write, binary files and files over 10 MB open read-only, with a lock and the
reason in the status bar. Exit codes: 0 opened (with `--wait`: every file
closed saved), 1 a file was closed discarded, 2 usage error, 3 the app could
not be reached.

Three environment variables exist for testing: `PISADLO_SOCKET` (the unix socket
the command and the app meet on), `PISADLO_APP` (the app bundle to launch) and
`PISADLO_BENCH` (a file the app opens to print its launch time and exit; `make bench`).

## Editing

One window per file, with native window tabs. Line endings (LF, CRLF) and
encoding (UTF-8 with or without a byte order mark, UTF-16 with one, otherwise
ISO Latin 1) are kept as found; in a file that mixes LF and CRLF every line
keeps its own and new lines get LF. New files are UTF-8 with LF. Saving adds a
missing final newline and changes nothing else. Return keeps the indentation,
Tab and Shift-Tab indent and outdent. Indentation is detected from the file,
4 spaces when it shows none; Makefiles get tabs. Lines wrap. Cmd-plus,
Cmd-minus and Cmd-0 change the font size and remember it.

Files named `COMMIT_EDITMSG`, `MERGE_MSG`, `TAG_EDITMSG`, `SQUASH_MSG` or
`EDIT_DESCRIPTION` are commit messages: guides instead of line numbers.

### Settings

There is no settings window and one setting: the font size, 13 points unless
changed. Cmd-plus and Cmd-minus write it and Cmd-0 removes it; by hand
(6 to 72, for documents opened afterwards):

    defaults write io.cudz.pisadlo FontSize 15
    defaults delete io.cudz.pisadlo FontSize

## Development

    make build        release build of everything
    make test         unit and integration tests (Swift Testing)
    make pisadlo      build/Pisadło.app, with the command in Contents/Helpers
    make brudnopis    build/Brudnopis.app, likewise
    make check        both bundles, and that their binaries link only what they may
    make e2e          end-to-end tests: debug apps driven through the real command
    make bench        launch time, process start to first window (RUNS=20)
    make clean

`check`, `e2e`, `bench`, `install` and `uninstall` exist per app, as
`check-pisadlo`, `e2e-brudnopis` and so on; `make check`, `make e2e` and
`make bench` run both. Building one app's bundle does not compile the other
app; `e2e-<app>` does, since `swift test` compiles the whole package. `make e2e` opens windows, without taking focus, in private app instances
on their own socket, so it can run next to the app you are using.

How it is built, the wire protocol between command and app, and what launch
costs: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## License

MIT, see [LICENSE](LICENSE).
