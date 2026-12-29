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
keeps its own and new lines get LF. Return keeps the indentation, Tab and Shift-Tab
indent and outdent, Backspace in leading spaces goes back one indent stop.
Indentation is detected from the file; Makefiles get tabs. Cmd-plus, Cmd-minus
and Cmd-0 change the font size and remember it.

Files named `COMMIT_EDITMSG`, `MERGE_MSG`, `TAG_EDITMSG`, `SQUASH_MSG` or
`EDIT_DESCRIPTION` are commit messages: guides instead of line numbers.

### .editorconfig

`.editorconfig` files are read from the file's directory upwards and take
precedence over detection and settings: `indent_style`, `indent_size`,
`tab_width`, `trim_trailing_whitespace`, `insert_final_newline` (on unless set
to `false`), and, only for new or empty files, `end_of_line` (`lf`, `crlf`) and
`charset` (`utf-8`, `utf-8-bom`, `latin1`, `utf-16le`, `utf-16be`). Whitespace
is never trimmed in `.diff` and `.patch` files.

### Settings

There is no settings window. Set values with `defaults`; they apply to
documents opened afterwards.

    defaults write io.cudz.pisadlo WrapLines -bool false
    defaults delete io.cudz.pisadlo WrapLines

| Key | Type | Default | |
| --- | --- | --- | --- |
| `FontName` | string | system monospaced | PostScript name, such as `Menlo-Regular` |
| `FontSize` | number | 13 | 6 to 72; also written by Cmd-plus and Cmd-minus, removed by Cmd-0 |
| `IndentWidth` | integer | 4 | 1 to 16; when neither `.editorconfig` nor the file's content decides |
| `InsertSpaces` | bool | true | `false` indents with tabs; same precedence |
| `WrapLines` | bool | true | `false` scrolls horizontally |
| `ShowLineNumbers` | bool | true | |
| `ShowStatusBar` | bool | true | |
| `CommitGuideColumn` | integer | 72 | the guide in commit messages |
| `SubjectColumn` | integer | 50 | the mark on a commit message's first line |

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
