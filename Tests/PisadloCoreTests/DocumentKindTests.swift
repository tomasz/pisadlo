import PisadloCore
import Testing

@Suite struct DocumentKindTests {
    @Test(arguments: [
        ("COMMIT_EDITMSG", DocumentKind.commitMessage),
        ("MERGE_MSG", .commitMessage),
        ("TAG_EDITMSG", .commitMessage),
        ("SQUASH_MSG", .commitMessage),
        ("EDIT_DESCRIPTION", .commitMessage),
        ("git-rebase-todo", .plainText),
        ("addp-hunk-edit.diff", .patch),
        ("fix.patch", .patch),
        ("FIX.PATCH", .patch),
        ("0001-core-add-thing.patch", .patch),
        ("Makefile", .makefile),
        ("makefile", .makefile),
        ("GNUmakefile", .makefile),
        ("Makefile.am", .makefile),
        ("rules.mk", .makefile),
        ("build.MAK", .makefile),
        // Near misses.
        ("commit_editmsg", .plainText),
        ("COMMIT_EDITMSG.txt", .plainText),
        ("COMMIT_EDITMSG~", .plainText),
        ("notes.txt", .plainText),
        ("git-rebase-todo.backup", .plainText),
        ("diff", .plainText),
        ("patch.txt", .plainText),
        ("Makefile2", .plainText),
        ("mk", .plainText),
        ("README.md", .plainText),
        ("readme", .plainText),
        ("", .plainText),
        ("Pisadło.txt", .plainText),
    ])
    func kindFromFileName(fileName: String, kind: DocumentKind) {
        #expect(DocumentKind(fileName: fileName) == kind)
    }
}
