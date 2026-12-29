import Foundation
import PisadloCore

/// A document as a front end receives it: text to edit and how to edit it.
public struct LoadedDocument: Equatable, Sendable {
    /// Line endings normalized to LF (as found, if the file mixes LF and CRLF).
    public var text: String
    public var configuration: EditorConfiguration
}

public enum DocumentError: Error, Equatable, LocalizedError {
    /// A directory, device, pipe or socket.
    case notAFile(URL)

    public var errorDescription: String? {
        switch self {
        case .notAFile(let url): "“\(url.lastPathComponent)” is not a file."
        }
    }
}

/// Loads and saves documents, resolving each one's `EditorConfiguration` from the
/// file's kind, its own content and `Settings`. What the file already has (line
/// endings, encoding) is never converted; a new or empty file is UTF-8 with LF.
public struct DocumentLoader: Sendable {
    private let fileSystem: any FileSystem
    private let settingsStore: any SettingsStore

    /// Indent width (and the width of a tab) when the file's content does not show one.
    private static let indentWidth = 4
    private static let commitGuideColumn = 72
    private static let subjectColumn = 50

    public init(fileSystem: any FileSystem, settingsStore: any SettingsStore) {
        self.fileSystem = fileSystem
        self.settingsStore = settingsStore
    }

    /// - Parameters:
    ///   - fileURL: `nil` for an untitled document; a path where nothing exists yet
    ///     gives an empty document that is created on save.
    ///   - viewOnly: opened with `--view`.
    public func load(_ fileURL: URL?, viewOnly: Bool = false) throws -> LoadedDocument {
        guard let fileURL else {
            return document(TextCodec.decode(Data()), fileURL: nil, readOnly: viewOnly ? .viewOnly : nil)
        }
        guard let info = fileSystem.info(at: fileURL) else {
            let directory = fileSystem.info(at: fileURL.deletingLastPathComponent())
            let readOnly: ReadOnlyReason? = viewOnly ? .viewOnly : directory?.isWritable == true ? nil : .unwritable
            return document(TextCodec.decode(Data()), fileURL: fileURL, readOnly: readOnly)
        }
        guard info.isRegularFile else { throw DocumentError.notAFile(fileURL) }

        let decoded = TextCodec.decode(try fileSystem.read(fileURL))
        let readOnly: ReadOnlyReason? =
            if decoded.isBinary { .binary }
            else if info.size > TextCodec.largeFileSize { .tooLarge }
            else if viewOnly { .viewOnly }
            else if !info.isWritable { .unwritable }
            else { nil }
        return document(decoded, fileURL: fileURL, readOnly: readOnly)
    }

    /// Adds a missing final newline, encodes and writes. Returns the text as saved
    /// (before encoding), so the editor can adopt the added newline.
    @discardableResult
    public func save(_ text: String, to fileURL: URL, configuration: EditorConfiguration) throws -> String {
        let text = SaveTransform.ensuringFinalNewline(text)
        let data = try TextCodec.encode(text, encoding: configuration.encoding, lineEnding: configuration.lineEnding)
        try fileSystem.write(data, to: fileURL)
        return text
    }

    private func document(_ decoded: DecodedText, fileURL: URL?, readOnly: ReadOnlyReason?) -> LoadedDocument {
        let kind = fileURL.map { DocumentKind(fileName: $0.lastPathComponent) } ?? .plainText
        let isCommitMessage = kind == .commitMessage
        // Recipes must start with a tab, whatever the rest of a Makefile looks like.
        let indentation =
            switch kind == .makefile ? .tabs : Indentation.detect(in: decoded.text) {
            case .tabs: Indentation(style: .tabs, width: Self.indentWidth)
            case .spaces(let width): Indentation(style: .spaces, width: width, tabWidth: Self.indentWidth)
            case nil: Indentation(style: .spaces, width: Self.indentWidth)
            }
        let configuration = EditorConfiguration(
            indentation: indentation,
            lineEnding: decoded.lineEnding ?? .lf,
            encoding: decoded.encoding,
            fontSize: settingsStore.load().fontSize,
            showsLineNumbers: !isCommitMessage,
            guideColumn: isCommitMessage ? Self.commitGuideColumn : nil,
            subjectColumn: isCommitMessage ? Self.subjectColumn : nil,
            readOnly: readOnly
        )
        return LoadedDocument(text: decoded.text, configuration: configuration)
    }
}
