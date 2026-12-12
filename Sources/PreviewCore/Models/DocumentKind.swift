import Foundation
import UniformTypeIdentifiers

// MARK: - Document Kind

/// Supported native document formats in Preview++.
public enum DocumentKind: String, Codable, Sendable {
    case pdf
    case markdown
    case epub
    case image
    case graph
    case unsupported

    public static let searchableKinds: [Self] = [.pdf, .markdown, .epub, .image]
    public static let defaultSearchKinds: Set<Self> = [.pdf, .markdown, .epub]
    private static let kindsByExtension = Dictionary(uniqueKeysWithValues:
        searchableKinds.flatMap { kind in kind.filenameExtensions.map { ($0, kind) } }
    )

    public var searchLabel: String {
        switch self {
        case .pdf: "PDF"
        case .markdown: "Markdown"
        case .epub: "EPUB"
        case .image: "Images"
        case .graph: "Graph"
        case .unsupported: "Unsupported"
        }
    }

    public var filenameExtensions: [String] {
        switch self {
        case .pdf: ["pdf"]
        case .markdown: ["md", "markdown", "mdown", "mkd"]
        case .epub: ["epub"]
        case .image: ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp", "svg"]
        case .graph: []
        case .unsupported: []
        }
    }

    public var systemImage: String {
        switch self {
        case .pdf: "doc.richtext"
        case .markdown: "doc.text"
        case .epub: "book.closed"
        case .image: "photo"
        case .graph: "point.3.connected.trianglepath.dotted"
        case .unsupported: "doc"
        }
    }

    public static func detect(for url: URL) -> DocumentKind {
        if url.scheme?.lowercased() == "previewpp", url.host?.lowercased() == "graph" {
            return .graph
        }
        let ext = url.pathExtension.lowercased()
        if let kind = kindsByExtension[ext] {
            return kind
        }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .pdf) { return .pdf }
            if type.conforms(to: .epub) { return .epub }
            if type.conforms(to: .image) { return .image }
        }
        return .unsupported
    }
}
