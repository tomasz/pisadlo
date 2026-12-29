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

/// Loads and saves documents, resolving each one's `EditorConfiguration` from, in
/// order of precedence: `.editorconfig`, the file's own content, its kind, `Settings`.
/// What the file already has (line endings, encoding) is never converted;
/// `end_of_line` and `charset` only decide for files that are new or have no line breaks.
public struct DocumentLoader: Sendable {
    private let fileSystem: any FileSystem
    private let settingsStore: any SettingsStore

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
            return document(TextCodec.decode(Data()), fileURL: nil, isNew: true, readOnly: viewOnly ? .viewOnly : nil)
        }
        guard let info = fileSystem.info(at: fileURL) else {
            let directory = fileSystem.info(at: fileURL.deletingLastPathComponent())
            let readOnly: ReadOnlyReason? = viewOnly ? .viewOnly : directory?.isWritable == true ? nil : .unwritable
            return document(TextCodec.decode(Data()), fileURL: fileURL, isNew: true, readOnly: readOnly)
        }
        guard info.isRegularFile else { throw DocumentError.notAFile(fileURL) }

        let decoded = decode(try fileSystem.read(fileURL), kind: DocumentKind(fileName: fileURL.lastPathComponent))
        let readOnly: ReadOnlyReason? =
            if decoded.isBinary { .binary }
            else if info.size > TextCodec.largeFileSize { .tooLarge }
            else if viewOnly { .viewOnly }
            else if !info.isWritable { .unwritable }
            else { nil }
        return document(decoded, fileURL: fileURL, isNew: info.size == 0, readOnly: readOnly)
    }

    /// Applies the save-time transforms, encodes and writes. Returns the text as
    /// saved (before encoding), so the editor can adopt it when a transform changed it.
    @discardableResult
    public func save(_ text: String, to fileURL: URL, configuration: EditorConfiguration) throws -> String {
        var text = text
        if configuration.trimsTrailingWhitespace { text = SaveTransform.trimmingTrailingWhitespace(text) }
        if configuration.insertsFinalNewline { text = SaveTransform.ensuringFinalNewline(text) }
        let data = try TextCodec.encode(text, encoding: configuration.encoding, lineEnding: configuration.lineEnding)
        try fileSystem.write(data, to: fileURL)
        return text
    }

    /// For Save As: `configuration` with the indentation and the save rules that `load`
    /// would give a file with this text at `fileURL`.
    public func configuration(
        _ configuration: EditorConfiguration, for text: String, movedTo fileURL: URL
    ) -> EditorConfiguration {
        var content = TextCodec.decode(Data())
        content.text = text
        let opened = document(content, fileURL: fileURL, isNew: false, readOnly: nil).configuration
        var moved = configuration
        moved.indentation = opened.indentation
        moved.trimsTrailingWhitespace = opened.trimsTrailingWhitespace
        moved.insertsFinalNewline = opened.insertsFinalNewline
        return moved
    }

    /// `git commit -v` puts a diff, in whatever encoding the files have, under a scissors
    /// line and drops it afterwards. It must not decide the encoding of the message above.
    private func decode(_ data: Data, kind: DocumentKind) -> DecodedText {
        let decoded = TextCodec.decode(data)
        guard kind == .commitMessage, decoded.encoding.encoding == .isoLatin1,
              let scissors = data.range(of: Data("------------------------ >8 ------------------------".utf8)),
              String(data: data[..<scissors.lowerBound], encoding: .utf8) != nil
        else { return decoded }
        return TextCodec.decode(Data(String(decoding: data, as: UTF8.self).utf8))
    }

    private func document(
        _ decoded: DecodedText, fileURL: URL?, isNew: Bool, readOnly: ReadOnlyReason?
    ) -> LoadedDocument {
        let settings = settingsStore.load()
        let kind = fileURL.map { DocumentKind(fileName: $0.lastPathComponent) } ?? .plainText
        var editorConfig = fileURL.map { EditorConfigProperties.resolve(for: $0, fileSystem: fileSystem) }
            ?? EditorConfigProperties()
        let isCommitMessage = kind == .commitMessage
        if isCommitMessage {
            // Git's file, not the project's: a byte order mark would end up in the subject.
            editorConfig.charset = nil
            editorConfig.endOfLine = nil
        }

        let configuration = EditorConfiguration(
            indentation: indentation(kind: kind, text: decoded.text, editorConfig: editorConfig, settings: settings),
            lineEnding: decoded.lineEnding ?? editorConfig.endOfLine ?? .lf,
            encoding: isNew ? editorConfig.charset ?? decoded.encoding : decoded.encoding,
            // Trailing spaces are part of a patch (an empty context line is a single space).
            trimsTrailingWhitespace: kind != .patch && editorConfig.trimTrailingWhitespace == true,
            insertsFinalNewline: editorConfig.insertFinalNewline ?? true,
            fontName: settings.fontName,
            fontSize: settings.fontSize,
            wrapsLines: settings.wrapLines,
            showsLineNumbers: settings.showLineNumbers && !isCommitMessage,
            showsStatusBar: settings.showStatusBar,
            guideColumn: isCommitMessage ? settings.commitGuideColumn : nil,
            subjectColumn: isCommitMessage ? settings.subjectColumn : nil,
            readOnly: readOnly
        )
        return LoadedDocument(text: decoded.text, configuration: configuration)
    }

    private func indentation(
        kind: DocumentKind, text: String, editorConfig: EditorConfigProperties, settings: Settings
    ) -> Indentation {
        // Recipes must start with a tab, whatever the rest of a Makefile looks like.
        let detected = kind == .makefile ? .tabs : Indentation.detect(in: text)
        let detectedWidth: Int? = if case .spaces(let width) = detected { width } else { nil }

        let style = editorConfig.indentStyle
            ?? (detected == .tabs ? .tabs : detectedWidth != nil ? .spaces : nil)
            ?? (settings.insertSpaces ? .spaces : .tabs)
        let configuredWidth: Int? = if case .columns(let width) = editorConfig.indentSize { width } else { nil }
        let tabWidth = editorConfig.tabWidth ?? configuredWidth ?? settings.indentWidth
        let width = editorConfig.indentSize == .tab || style == .tabs && configuredWidth == nil
            ? tabWidth
            : configuredWidth ?? detectedWidth ?? settings.indentWidth
        return Indentation(style: style, width: width, tabWidth: tabWidth)
    }
}
