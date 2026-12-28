/// What a file is, judged from its name alone. Drives per-kind defaults:
/// commit messages get the column guides and no gutter, Makefiles get tabs.
public enum DocumentKind: Equatable, Sendable, CaseIterable {
    /// COMMIT_EDITMSG, MERGE_MSG, TAG_EDITMSG, SQUASH_MSG, EDIT_DESCRIPTION
    case commitMessage
    /// addp-hunk-edit.diff, *.diff, *.patch
    case patch
    case makefile
    case plainText
}

extension DocumentKind {
    /// Git's names are matched exactly (git always writes them in upper case);
    /// Makefile names and extensions are matched without regard to case.
    public init(fileName: String) {
        let lowercased = fileName.lowercased()
        switch fileName {
        case "COMMIT_EDITMSG", "MERGE_MSG", "TAG_EDITMSG", "SQUASH_MSG", "EDIT_DESCRIPTION":
            self = .commitMessage
        case _ where lowercased.hasSuffix(".diff") || lowercased.hasSuffix(".patch"):
            self = .patch
        case _ where ["makefile", "gnumakefile"].contains(lowercased) || lowercased.hasPrefix("makefile.")
            || lowercased.hasSuffix(".mk") || lowercased.hasSuffix(".mak"):
            self = .makefile
        default:
            self = .plainText
        }
    }
}
