import Foundation

/// The EditorConfig properties Pisadło honors, resolved for one file.
public struct EditorConfigProperties: Equatable, Sendable {
    public enum IndentSize: Equatable, Sendable {
        /// `indent_size = tab`: one level is one tab stop.
        case tab
        case columns(Int)
    }

    public var indentStyle: Indentation.Style?
    public var indentSize: IndentSize?
    public var tabWidth: Int?
    public var endOfLine: LineEnding?
    public var charset: TextEncoding?
    public var trimTrailingWhitespace: Bool?
    public var insertFinalNewline: Bool?

    public init() {}

    /// Unknown properties, unsupported values (`end_of_line = cr`) and `unset` all mean "not set".
    public init(_ properties: [String: String]) {
        func width(_ key: String) -> Int? {
            properties[key].flatMap(Int.init).flatMap { (1...64).contains($0) ? $0 : nil }
        }
        func flag(_ key: String) -> Bool? {
            switch properties[key] {
            case "true": true
            case "false": false
            default: nil
            }
        }
        switch properties["indent_style"] {
        case "tab": indentStyle = .tabs
        case "space": indentStyle = .spaces
        default: break
        }
        indentSize = properties["indent_size"] == "tab" ? .tab : width("indent_size").map(IndentSize.columns)
        tabWidth = width("tab_width")
        switch properties["end_of_line"] {
        case "lf": endOfLine = .lf
        case "crlf": endOfLine = .crlf
        default: break
        }
        switch properties["charset"] {
        case "utf-8": charset = TextEncoding()
        case "utf-8-bom": charset = TextEncoding(hasByteOrderMark: true)
        case "latin1": charset = TextEncoding(encoding: .isoLatin1)
        // Written with a BOM, because UTF-16 is only recognized by its BOM when read back.
        case "utf-16le": charset = TextEncoding(encoding: .utf16LittleEndian, hasByteOrderMark: true)
        case "utf-16be": charset = TextEncoding(encoding: .utf16BigEndian, hasByteOrderMark: true)
        default: break
        }
        trimTrailingWhitespace = flag("trim_trailing_whitespace")
        insertFinalNewline = flag("insert_final_newline")
    }

    /// Reads every `.editorconfig` from the file's directory up to the first one
    /// with `root = true` (or the file system root). Nearer files and later
    /// sections override.
    public static func resolve(for fileURL: URL, fileSystem: any FileSystem) -> EditorConfigProperties {
        let path = fileURL.standardizedFileURL.path
        var files: [(directory: String, file: EditorConfigFile)] = []
        var directory = (path as NSString).deletingLastPathComponent
        while true {
            let candidate = URL(fileURLWithPath: (directory as NSString).appendingPathComponent(".editorconfig"))
            if let data = try? fileSystem.read(candidate) {
                let file = EditorConfigFile(parsing: String(decoding: data, as: UTF8.self))
                files.append((directory, file))
                if file.isRoot { break }
            }
            let parent = (directory as NSString).deletingLastPathComponent
            if parent == directory || parent.isEmpty { break }
            directory = parent
        }

        var properties: [String: String] = [:]
        for (directory, file) in files.reversed() {
            let relative = String(path.dropFirst(directory == "/" ? 1 : directory.count + 1))
            for section in file.sections where EditorConfigGlob.matches(section.glob, path: relative) {
                properties.merge(section.properties) { _, new in new }
            }
        }
        return EditorConfigProperties(properties)
    }
}
