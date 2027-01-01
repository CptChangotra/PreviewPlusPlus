import Foundation
import UniformTypeIdentifiers

// MARK: - Document Kind

/// Supported native document formats in Preview++.
public enum DocumentKind: String, Codable, Sendable {
    case pdf
    case markdown
    case text
    case rtf
    case json
    case epub
    case image
    case graph
    /// A document's translation, read from the document each time.
    case translation
    case unsupported

    public static let searchableKinds: [Self] = [.pdf, .markdown, .text, .rtf, .json, .epub, .image]
    public static let defaultSearchKinds: Set<Self> = [.pdf, .markdown, .epub]
    private static let kindsByExtension = Dictionary(uniqueKeysWithValues:
        searchableKinds.flatMap { kind in kind.filenameExtensions.map { ($0, kind) } }
    )

    /// Source and data files whose type macOS doesn't know, or, like `.ts`, takes for something else.
    private static let otherTextExtensions: Set<String> = [
        "bib", "cfg", "clj", "cls", "cmake", "conf", "dart", "env", "erl", "ex", "exs", "go", "gradle", "hs", "ini", "ipynb",
        "jl", "jsx", "kt", "kts", "less", "lock", "lua", "ml", "nim", "properties", "proto", "r", "rs", "sass", "scala",
        "scss", "sol", "srt", "sty", "svelte", "tex", "toml", "ts", "tsx", "vb", "vtt", "vue", "zig"
    ]

    public static var otherTextTypes: [UTType] { otherTextExtensions.compactMap { UTType(filenameExtension: $0) } }

    /// A text file other than a plain `.txt`, such as code or CSV. It is shown as written: no spelling corrections.
    public static func isSourceText(_ url: URL) -> Bool {
        detect(for: url) == .text && !DocumentKind.text.filenameExtensions.contains(url.pathExtension.lowercased())
    }

    public var isEditableText: Bool {
        self == .markdown || self == .text || self == .rtf || self == .json
    }

    /// The graph and translations are tabs without a file of their own.
    public var isFile: Bool { self != .graph && self != .translation }

    public var searchLabel: String {
        switch self {
        case .pdf: "PDF"
        case .markdown: "Markdown"
        case .text: "Text"
        case .rtf: "RTF"
        case .json: "JSON"
        case .epub: "EPUB"
        case .image: "Images"
        case .graph: "Graph"
        case .translation: "Translation"
        case .unsupported: "Unsupported"
        }
    }

    public var filenameExtensions: [String] {
        switch self {
        case .pdf: ["pdf"]
        case .markdown: ["md", "markdown", "mdown", "mkd"]
        case .text: ["txt", "text"]
        case .rtf: ["rtf"]
        case .json: ["json"]
        case .epub: ["epub"]
        case .image: ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp", "svg"]
        case .graph: []
        case .translation: []
        case .unsupported: []
        }
    }

    public var systemImage: String {
        switch self {
        case .pdf: "doc.richtext"
        case .markdown: "doc.text"
        case .text: "doc.plaintext"
        case .rtf: "doc.richtext"
        case .json: "curlybraces"
        case .epub: "book.closed"
        case .image: "photo"
        case .graph: "point.3.connected.trianglepath.dotted"
        case .translation: "translate"
        case .unsupported: "doc"
        }
    }

    public static func detect(for url: URL) -> DocumentKind {
        if url.scheme?.lowercased() == "previewpp", url.host?.lowercased() == "graph" {
            return .graph
        }
        if url.scheme?.lowercased() == "previewpp", url.host?.lowercased() == "translation" {
            return .translation
        }
        let ext = url.pathExtension.lowercased()
        if let kind = kindsByExtension[ext] {
            return kind
        }
        if otherTextExtensions.contains(ext) { return .text }
        // Text to macOS as well, but a double-click runs them. A link must never lead to one.
        if ext == "command" || ext == "tool" { return .unsupported }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .pdf) { return .pdf }
            if type.conforms(to: .json) { return .json }
            if type.conforms(to: .epub) { return .epub }
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .text), !type.conforms(to: .rtf) { return .text }
        }
        return .unsupported
    }

    /// Whether a name ends in a file extension. `Notes v1.2` only has a dot in it.
    public static func hasFileExtension(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty else { return false }
        return detect(for: URL(fileURLWithPath: "a." + ext)) != .unsupported || UTType(filenameExtension: ext)?.isDynamic == false
    }
}
