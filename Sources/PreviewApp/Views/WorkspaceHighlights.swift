import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

/// One highlight or note in a workspace file. It holds only values, so it can leave the thread that read the file.
struct WorkspaceHighlight: Identifiable, Sendable {
    /// Matches the switches in Settings, "Left Pane Contents".
    enum Category: Sendable { case bookmark, markup, note, textBox }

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

    /// The file's content is in iCloud or another cloud service and not on this Mac.
    struct NotDownloaded: Error {}

    /// Asking for the flags doesn't download the file. Opening it would.
    static func isOffloaded(_ url: URL) -> Bool {
        var info = stat()
        return stat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// Returns nil for a file that is locked or can't be read, and throws `NotDownloaded` rather than download one.
    @concurrent static func read(
        _ source: WorkspaceHighlightSource, engine: PDFDocumentEngine, store: WorkspaceStore,
        isOffloaded: @Sendable (URL) -> Bool = WorkspaceHighlightScanner.isOffloaded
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
        guard !isOffloaded(source.url) else { throw NotDownloaded() }
        guard let document = PDFDocument(url: source.url), !document.isLocked else { return nil }
        var highlights = bookmarks(of: document, path: source.path)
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

    static func bookmarks(of document: PDFDocument, path: String) -> [WorkspaceHighlight] {
        PDFPageBookmark.all(in: document).map {
            WorkspaceHighlight(
                id: "\(path)#\($0.pageIndex):Bookmark", category: .bookmark, location: .page($0.pageIndex),
                label: EPUBAnnotationKind.bookmark.displayName, symbolName: EPUBAnnotationKind.bookmark.symbolName,
                excerpt: $0.title, color: Color.primary.opacity(0.6)
            )
        }
    }

    /// Links, ink, images, and shapes stay out: they have no text to search or quote.
    static func highlights(
        onPage page: Int, of document: PDFDocument, path: String, engine: PDFDocumentEngine
    ) -> [WorkspaceHighlight] {
        var found: [(entry: PDFAnnotationEntry, category: WorkspaceHighlight.Category, last: PDFAnnotation, excerpt: String)] = []
        for entry in engine.collectAnnotations(in: document, pages: page..<(page + 1)) {
            let category: WorkspaceHighlight.Category
            switch entry.annotation.type {
            case "Highlight", "Underline", "StrikeOut": category = .markup
            case "Text": category = .note
            case "FreeText": category = .textBox
            default: continue
            }
            if category == .markup, let previous = found.last, previous.category == .markup,
               let excerpt = joinedText(from: previous.entry.annotation, through: previous.last, to: entry.annotation) {
                found[found.count - 1].last = entry.annotation
                found[found.count - 1].excerpt = excerpt
            } else {
                found.append((entry, category, entry.annotation, entry.excerpt))
            }
        }

        var repeats: [String: Int] = [:]
        return found.map { entry, category, _, excerpt in
            // PDF annotations have no identity of their own. This one survives a new scan, so a selection does too.
            let key = "\(path)#\(page):\(entry.kindLabel):\(excerpt)"
            let count = repeats[key, default: 0]
            repeats[key] = count + 1
            return WorkspaceHighlight(
                id: "\(key):\(count)", category: category, location: .page(page), label: entry.kindLabel,
                symbolName: entry.symbolName, excerpt: excerpt,
                color: Color(nsColor: entry.color.alphaComponent < 0.1 ? .secondaryLabelColor : entry.color)
            )
        }
    }

    /// A highlight over several lines is saved as one annotation per line. Returns the whole text when `next` goes on
    /// where `last` stops, and nil when it is a highlight of its own.
    private static func joinedText(
        from first: PDFAnnotation, through last: PDFAnnotation, to next: PDFAnnotation
    ) -> String? {
        guard next.type == last.type, next.color == last.color, let page = next.page, let text = page.string as NSString?,
              abs(next.bounds.midY - last.bounds.midY) > min(next.bounds.height, last.bounds.height) / 2,
              let start = textRange(of: first, on: page), let end = textRange(of: last, on: page),
              let added = textRange(of: next, on: page),
              start.location <= end.location, end.upperBound <= added.location, added.upperBound <= text.length,
              text.substring(with: NSRange(location: end.upperBound, length: added.location - end.upperBound))
                .allSatisfy(\.isWhitespace) else { return nil }
        return text.substring(with: NSRange(location: start.location, length: added.upperBound - start.location))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func textRange(of annotation: PDFAnnotation, on page: PDFPage) -> NSRange? {
        // The middle of the line, because the edges can touch the lines above and below.
        let middle = annotation.bounds.insetBy(dx: 0, dy: annotation.bounds.height * 0.3)
        guard let selection = page.selection(for: middle) else { return nil }
        let ranges = (0..<selection.numberOfTextRanges(on: page)).map { selection.range(at: $0, on: page) }
        return ranges.dropFirst().reduce(ranges.first) { $0?.union($1) }
    }

    /// The contents list's title for each chapter. Empty for a book that can't be read, or that would have to be downloaded.
    @concurrent static func chapterTitles(in book: URL, isOffloaded: @Sendable (URL) -> Bool) async -> [String?] {
        guard !isOffloaded(book), let document = try? EPUBDocumentEngine().openEPUB(at: book) else { return [] }
        return document.chapters.map(\.contentsTitle)
    }

    static func book(_ source: WorkspaceHighlightSource, annotations: [EPUBAnnotation]) -> WorkspaceHighlightFile {
        // Bookmarks first, as in a PDF.
        let sorted = annotations.filter { $0.kind == .bookmark } + annotations.filter { $0.kind != .bookmark }
        return WorkspaceHighlightFile(source: source, canCopy: true, highlights: sorted.map {
            let category: WorkspaceHighlight.Category = switch $0.kind {
            case .bookmark: .bookmark
            case .note: .note
            case .highlight, .underline, .strikeOut: .markup
            }
            return WorkspaceHighlight(
                id: $0.id.uuidString, category: category, location: .chapter($0.chapterIndex),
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
