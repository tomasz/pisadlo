import Foundation

/// One parsed `.editorconfig` file (https://spec.editorconfig.org).
public struct EditorConfigFile: Equatable, Sendable {
    public struct Section: Equatable, Sendable {
        public var glob: String
        /// Keys and values are lowercased.
        public var properties: [String: String]
    }

    /// `root = true` in the preamble: stop looking in parent directories.
    public var isRoot = false
    public var sections: [Section] = []

    public init(parsing text: String) {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: Self.blanks)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            if line.hasPrefix("["), line.hasSuffix("]"), line.count > 2 {
                sections.append(Section(glob: String(line.dropFirst().dropLast()), properties: [:]))
                continue
            }
            guard let separator = line.firstIndex(of: "=") else { continue }
            let key = line[..<separator].trimmingCharacters(in: Self.blanks).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: Self.blanks).lowercased()
            guard !key.isEmpty else { continue }
            if sections.isEmpty {
                if key == "root" { isRoot = value == "true" }
            } else {
                sections[sections.count - 1].properties[key] = value
            }
        }
    }

    // A byte order mark counts as blank so a file saved with one still parses.
    private static let blanks = CharacterSet(charactersIn: " \t\u{FEFF}")
}
