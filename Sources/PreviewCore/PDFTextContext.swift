import Foundation
import PDFKit
import Synchronization

/// The text around a page that gives a reader with no other access to the PDF enough to go on:
/// the whole document when it is short, otherwise the chapter, otherwise the pages nearby.
public struct PDFTextContext: Equatable, Sendable {
    public enum Scope: Equatable, Sendable {
        case document, chapter(String), pages
    }

    /// Every page starts with its number. Empty when no page has text.
    public let text: String
    /// Zero-based.
    public let pages: ClosedRange<Int>
    public let scope: Scope

    /// Recognizing a page takes a good part of a second, so a long scan is read only around the page.
    public static let scanLimit = 30
    /// An outline that lists single slides or short sections says nothing useful about chapters.
    private static let shortestChapter = 3

    // The same scan is often asked about several times. Entries go away with their page.
    // PDFPage is not Sendable, so the mutex guards the table instead of holding it.
    nonisolated(unsafe) private static let recognized = NSMapTable<PDFPage, NSString>.weakToStrongObjects()
    private static let recognizedLock = Mutex(())

    /// Returns `nil` for a page out of range. Call it off the main thread.
    public static func read(around index: Int, in document: PDFDocument, limit: Int) throws -> PDFTextContext? {
        let all = 0..<document.pageCount
        guard all.contains(index) else { return nil }
        var native: [Int: String] = [:]
        func nativeText(_ page: Int) -> String {
            if let known = native[page] { return known }
            let text = autoreleasepool { document.page(at: page)?.string ?? "" }
                .trimmingCharacters(in: .whitespacesAndNewlines)
            native[page] = text
            return text
        }

        var length = 0
        var scans = 0
        var isShort = true
        for page in all {
            try Task.checkCancellation()
            let text = nativeText(page)
            length += text.isEmpty ? 0 : entry(page, text).count
            if text.isEmpty { scans += 1 }
            if length > limit || scans > scanLimit { isShort = false; break }
        }

        let chapter = isShort ? nil : chapter(around: index, in: document)
        let bounds = chapter?.pages ?? all
        scans = 0
        length = 0
        var entries: [Int: String] = [:]
        /// Returns false once the page no longer fits. The page itself is always taken.
        func take(_ page: Int) throws -> Bool {
            try Task.checkCancellation()
            var text = nativeText(page)
            if text.isEmpty {
                guard scans < scanLimit else { return false }
                scans += 1
                text = try recognizedText(at: page, in: document)
            }
            let added = text.isEmpty ? "" : entry(page, text)
            guard page == index || length + added.count <= limit else { return false }
            length += added.count
            entries[page] = added
            return true
        }

        _ = try take(index)
        var first = index
        var last = index
        var growsDown = true
        var growsUp = true
        while growsDown || growsUp {
            if growsDown {
                growsDown = try last + 1 < bounds.upperBound && take(last + 1)
                if growsDown { last += 1 }
            }
            if growsUp {
                growsUp = try first > bounds.lowerBound && take(first - 1)
                if growsUp { first -= 1 }
            }
        }

        let scope: Scope
        if first == 0, last == all.upperBound - 1 {
            scope = .document
        } else if let chapter, first == bounds.lowerBound, last == bounds.upperBound - 1 {
            scope = .chapter(chapter.title)
        } else {
            scope = .pages
        }
        let text = (first...last).compactMap { entries[$0] }.filter { !$0.isEmpty }.joined()
        return PDFTextContext(text: text.trimmingCharacters(in: .whitespacesAndNewlines), pages: first...last, scope: scope)
    }

    private static func entry(_ page: Int, _ text: String) -> String { "[Page \(page + 1)]\n\(text)\n\n" }

    private static func recognizedText(at index: Int, in document: PDFDocument) throws -> String {
        guard let page = document.page(at: index) else { return "" }
        if let known = recognizedLock.withLock({ _ in recognized.object(forKey: page) as String? }) { return known }
        let text = try autoreleasepool { try DocumentTextRecognition.pdfPageText(at: index, in: document) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        recognizedLock.withLock { _ in recognized.setObject(text as NSString, forKey: page) }
        return text
    }

    /// The outermost outline entry around the page that is not simply the whole book.
    static func chapter(around index: Int, in document: PDFDocument) -> (title: String, pages: Range<Int>)? {
        var parent = document.outlineRoot
        var bounds = 0..<document.pageCount
        while let level = parent {
            let entries = (0..<level.numberOfChildren).compactMap { position -> (outline: PDFOutline, start: Int)? in
                guard let child = level.child(at: position), let page = child.destination?.page,
                      page.document === document else { return nil }
                return (child, document.index(for: page))
            }.sorted { $0.start < $1.start }
            guard let position = entries.lastIndex(where: { $0.start <= index }) else { return nil }
            let entry = entries[position]
            // Entries can share a page, so end at the next one that starts later.
            let end = entries[position...].first { $0.start > entry.start }?.start ?? bounds.upperBound
            let pages = entry.start..<max(entry.start + 1, end)
            if entries.count == 1, entry.outline.numberOfChildren > 0 {
                // A lone top entry is the book's own title.
                parent = entry.outline
                bounds = pages
                continue
            }
            guard pages.count >= shortestChapter else { return nil }
            let title = (entry.outline.label ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return (title, pages)
        }
        return nil
    }
}
