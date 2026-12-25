import PDFKit
import PreviewCore
import PreviewPDF
import SwiftUI

/// One highlight or note in a workspace file. It holds only values, so it can leave the thread that read the file.
struct WorkspaceHighlight: Identifiable, Sendable {
    /// Matches the switches in Settings, "Left Pane Contents".
    enum Category: Sendable { case markup, note, textBox }

    let id: String
    let category: Category
    let location: SourceLocation
    var epubAnnotationID: UUID?
    let label: String
    let symbolName: String
    let excerpt: String
    let color: Color
}

struct WorkspaceHighlightFile: Identifiable, Sendable {
    let source: WorkspaceHighlightSource
    /// False for a PDF that forbids copying. Its text is shown but never copied.
    let canCopy: Bool
    var highlights: [WorkspaceHighlight]

    var id: String { source.path }
}

struct WorkspaceHighlightSource: Sendable {
    let url: URL
    /// The path inside the workspace, as search shows it.
    let name: String
    let kind: DocumentKind
    /// Symlinks resolved, so a file open under another path is still the same file.
    let path: String
}

/// Reads highlights and notes from files that are not open. Nothing here runs on the main actor.
enum WorkspaceHighlightScanner {
    private final class CachedFile: Sendable {
        let version: DocumentFileVersion
        let file: WorkspaceHighlightFile

        init(version: DocumentFileVersion, file: WorkspaceHighlightFile) {
            self.version = version
            self.file = file
        }
    }

    // NSCache is thread-safe and drops entries when memory is low.
    nonisolated(unsafe) private static let cache = NSCache<NSString, CachedFile>()

    @concurrent static func sources(root: URL?, files: [URL]) async -> [WorkspaceHighlightSource] {
        var seen = Set<String>()
        return FileSystemService()
            .searchWorkspaceFiles(query: "", in: root, additionalURLs: files, kinds: [.pdf, .epub], limit: Int.max)
            .compactMap { file in
                let path = WorkspaceScopeGate.resolveCanonicalURL(file.url).path
                guard !Task.isCancelled, seen.insert(path).inserted else { return nil }
                return WorkspaceHighlightSource(url: file.url, name: file.relativePath, kind: file.kind, path: path)
            }
    }

    /// Returns nil for a file that is locked or can't be read.
    @concurrent static func read(
        _ source: WorkspaceHighlightSource, engine: PDFDocumentEngine, store: WorkspaceStore
    ) async throws -> WorkspaceHighlightFile? {
        try Task.checkCancellation()
        if source.kind == .epub {
            guard let annotations = try? store.fetchEPUBAnnotations(forFilePath: source.url.path) else { return nil }
            return book(source, annotations: annotations)
        }
        guard let version = try? DocumentFileVersion.read(at: source.url, includeDigest: false) else { return nil }
        let key = source.path as NSString
        if let cached = cache.object(forKey: key), cached.version == version {
            return WorkspaceHighlightFile(source: source, canCopy: cached.file.canCopy, highlights: cached.file.highlights)
        }
        guard let document = PDFDocument(url: source.url), !document.isLocked else { return nil }
        var highlights: [WorkspaceHighlight] = []
        for page in 0..<document.pageCount {
            try Task.checkCancellation()
            autoreleasepool {
                highlights += self.highlights(onPage: page, of: document, path: source.path, engine: engine)
            }
        }
        let file = WorkspaceHighlightFile(source: source, canCopy: document.allowsCopying, highlights: highlights)
        // A file saved while it was being read is read again next time.
        if (try? DocumentFileVersion.read(at: source.url, includeDigest: false)) == version {
            cache.setObject(CachedFile(version: version, file: file), forKey: key)
        }
        return file
    }

    /// Links, ink, images, and shapes stay out: they have no text to search or quote.
    static func highlights(
        onPage page: Int, of document: PDFDocument, path: String, engine: PDFDocumentEngine
    ) -> [WorkspaceHighlight] {
        var repeats: [String: Int] = [:]
        return engine.collectAnnotations(in: document, pages: page..<(page + 1)).compactMap { entry in
            let category: WorkspaceHighlight.Category
            switch entry.annotation.type {
            case "Highlight", "Underline", "StrikeOut": category = .markup
            case "Text": category = .note
            case "FreeText": category = .textBox
            default: return nil
            }
            // PDF annotations have no identity of their own. This one survives a new scan, so a selection does too.
            let key = "\(path)#\(page):\(entry.kindLabel):\(entry.excerpt)"
            let count = repeats[key, default: 0]
            repeats[key] = count + 1
            return WorkspaceHighlight(
                id: "\(key):\(count)", category: category, location: .page(page), label: entry.kindLabel,
                symbolName: entry.symbolName, excerpt: entry.excerpt,
                color: Color(nsColor: entry.color.alphaComponent < 0.1 ? .secondaryLabelColor : entry.color)
            )
        }
    }

    static func book(_ source: WorkspaceHighlightSource, annotations: [EPUBAnnotation]) -> WorkspaceHighlightFile {
        WorkspaceHighlightFile(source: source, canCopy: true, highlights: annotations.map {
            WorkspaceHighlight(
                id: $0.id.uuidString, category: $0.kind == .note ? .note : .markup, location: .chapter($0.chapterIndex),
                epubAnnotationID: $0.id, label: $0.kind.displayName, symbolName: $0.kind.symbolName, excerpt: $0.displayExcerpt,
                color: $0.kind.usesFixedInkColor ? Color.primary.opacity(0.6) : Color(nsColor: $0.color.solidNSColor)
            )
        })
    }

    /// Keeps the entries that contain the query, or every entry of a file whose name does.
    @concurrent static func filter(
        _ files: [WorkspaceHighlightFile], query: String, showing categories: Set<WorkspaceHighlight.Category>
    ) async -> [WorkspaceHighlightFile] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return files.compactMap { file in
            guard !Task.isCancelled else { return nil }
            let matchesName = query.isEmpty || file.source.name.localizedStandardContains(query)
            var file = file
            file.highlights = file.highlights.filter {
                categories.contains($0.category) && (matchesName || $0.excerpt.localizedStandardContains(query))
            }
            return file.highlights.isEmpty ? nil : file
        }
    }
}
