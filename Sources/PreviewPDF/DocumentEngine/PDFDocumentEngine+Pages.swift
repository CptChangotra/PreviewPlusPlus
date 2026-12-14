import AppKit
import Foundation
import PDFKit
import PreviewCore

extension PDFDocumentEngine {
    // MARK: - Page Editing (Add, Rotate, Delete, Reorder)

    @discardableResult
    public func addPage(
        style: PDFBlankPageStyle = .blank,
        size: CGSize? = nil,
        at index: Int? = nil,
        in document: PDFDocument
    ) throws -> PDFPage {
        let targetSize = size ?? document.page(at: max(0, document.pageCount - 1))?.bounds(for: .mediaBox).size ?? CGSize(width: 612, height: 792)
        let page = try createStyledPage(size: targetSize, style: style)
        let insertionIndex = min(max(0, index ?? document.pageCount), document.pageCount)
        document.insert(page, at: insertionIndex)
        return page
    }

    public func rotatePage(at index: Int, by deltaDegrees: Int, in document: PDFDocument) throws {
        guard let page = document.page(at: index) else {
            throw PDFEngineError.invalidPageIndex(index)
        }
        rotatePages([page], by: deltaDegrees, in: document)
    }

    @discardableResult
    public func rotatePages(_ pages: [PDFPage], by deltaDegrees: Int, in document: PDFDocument) -> [PDFPage] {
        var rotated: [PDFPage] = []
        var seen: Set<ObjectIdentifier> = []
        for page in pages {
            let oid = ObjectIdentifier(page)
            guard !seen.contains(oid), document.index(for: page) != NSNotFound else { continue }
            seen.insert(oid)
            page.rotation = ((page.rotation + deltaDegrees) % 360 + 360) % 360
            rotated.append(page)
        }
        return rotated
    }

    public func deletePage(at index: Int, in document: PDFDocument) throws {
        guard index >= 0, index < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(index)
        }
        document.removePage(at: index)
    }

    /// Resolves all page identities against `document`, deletes them in descending index order,
    /// and returns `(originalIndex, page)` pairs in ascending index order for exact undo restoration.
    public func deletePages(_ pages: [PDFPage], in document: PDFDocument) throws -> [(index: Int, page: PDFPage)] {
        var resolvedByIndex: [Int: PDFPage] = [:]
        for page in pages {
            let idx = document.index(for: page)
            guard idx != NSNotFound, idx >= 0, idx < document.pageCount else { continue }
            resolvedByIndex[idx] = page
        }
        let ordered = resolvedByIndex.sorted { $0.key < $1.key }.map { (index: $0.key, page: $0.value) }
        guard !ordered.isEmpty else { return [] }
        guard document.pageCount - ordered.count >= 1 else {
            throw PDFEngineError.invalidPageIndex(ordered[0].index)
        }
        for item in ordered.reversed() {
            document.removePage(at: item.index)
        }
        return ordered
    }

    public func movePage(from sourceIndex: Int, to destinationIndex: Int, in document: PDFDocument) throws {
        guard sourceIndex >= 0, sourceIndex < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(sourceIndex)
        }
        guard destinationIndex >= 0, destinationIndex < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(destinationIndex)
        }
        guard sourceIndex != destinationIndex, let page = document.page(at: sourceIndex) else { return }
        try movePage(page, to: destinationIndex, in: document)
    }

    public func movePage(_ page: PDFPage, to destinationIndex: Int, in document: PDFDocument) throws {
        let sourceIndex = document.index(for: page)
        guard sourceIndex != NSNotFound, sourceIndex >= 0, sourceIndex < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(sourceIndex)
        }
        guard destinationIndex >= 0, destinationIndex < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(destinationIndex)
        }
        guard sourceIndex != destinationIndex else { return }
        document.removePage(at: sourceIndex)
        let clampedDest = min(max(0, destinationIndex), document.pageCount)
        document.insert(page, at: clampedDest)
    }

    public func duplicatePages(_ pages: [PDFPage], in document: PDFDocument) -> [(index: Int, page: PDFPage)] {
        var resolved: [(Int, PDFPage)] = []
        var seen: Set<ObjectIdentifier> = []
        for page in pages {
            let oid = ObjectIdentifier(page)
            let idx = document.index(for: page)
            guard !seen.contains(oid), idx != NSNotFound else { continue }
            seen.insert(oid)
            resolved.append((idx, page))
        }
        resolved.sort { $0.0 < $1.0 }
        var inserted: [(index: Int, page: PDFPage)] = []
        var offset = 0
        for (originalIndex, sourcePage) in resolved {
            guard let copy = copyPage(sourcePage) else { continue }
            let insertAt = min(originalIndex + 1 + offset, document.pageCount)
            document.insert(copy, at: insertAt)
            inserted.append((index: insertAt, page: copy))
            offset += 1
        }
        return inserted
    }

    public func extractPages(_ pages: [PDFPage], from document: PDFDocument) -> PDFDocument {
        var resolved: [(Int, PDFPage)] = []
        var seen: Set<ObjectIdentifier> = []
        for page in pages {
            let oid = ObjectIdentifier(page)
            let idx = document.index(for: page)
            guard !seen.contains(oid), idx != NSNotFound else { continue }
            seen.insert(oid)
            resolved.append((idx, page))
        }
        resolved.sort { $0.0 < $1.0 }
        let extracted = PDFDocument()
        for (_, page) in resolved {
            guard let copy = copyPage(page) else { continue }
            extracted.insert(copy, at: extracted.pageCount)
        }
        return extracted
    }

    // MARK: - Merge & Slide-In Pages

    /// Appends copies of all pages from `source` to the end of `target`. Returns number of pages inserted.
    @discardableResult
    public func merge(document source: PDFDocument, into target: PDFDocument) -> Int {
        guard !source.isLocked else { return 0 }
        let indices = IndexSet(integersIn: 0..<source.pageCount)
        return slideInPages(from: source, pageIndices: indices, into: target, at: target.pageCount)
    }

    /// Copies selected pages from `source` into `target` at `insertionIndex`.
    /// Never moves live `PDFPage` instances out of `source`.
    @discardableResult
    public func slideInPages(
        from source: PDFDocument,
        pageIndices: IndexSet,
        into target: PDFDocument,
        at insertionIndex: Int
    ) -> Int {
        guard !source.isLocked else { return 0 }
        var cursor = min(max(0, insertionIndex), target.pageCount)
        var inserted = 0
        for index in pageIndices.sorted() {
            guard index >= 0, index < source.pageCount, let page = source.page(at: index),
                  let copied = copyPage(page) else {
                continue
            }
            target.insert(copied, at: cursor)
            cursor += 1
            inserted += 1
        }
        return inserted
    }

    private func copyPage(_ page: PDFPage) -> PDFPage? {
        if let copied = page.copy() as? PDFPage {
            return copied
        }
        if let data = page.dataRepresentation,
           let singleDoc = PDFDocument(data: data),
           let copied = singleDoc.page(at: 0) {
            return copied
        }
        return nil
    }

    /// Merges multiple PDF files on disk into a single PDF file at `outputURL`.
    public func mergeFiles(urls: [URL], outputURL: URL) throws {
        let merged = PDFDocument()
        for url in urls {
            let source = try openDocument(at: url)
            merge(document: source, into: merged)
        }
        try save(merged, to: outputURL)
    }

    // MARK: - Private Vector Page Generators

    private func createStyledPage(size: CGSize, style: PDFBlankPageStyle) throws -> PDFPage {
        var mediaBox = CGRect(origin: .zero, size: size)
        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw PDFEngineError.failedToRenderPage
        }

        ctx.beginPDFPage(nil)
        // Warm paper-white background soothing on the eyes
        ctx.setFillColor(CGColor(red: 0.99, green: 0.988, blue: 0.975, alpha: 1.0))
        ctx.fill(mediaBox)

        switch style {
        case .blank:
            break
        case .ruled:
            ctx.setStrokeColor(CGColor(red: 0.80, green: 0.84, blue: 0.89, alpha: 0.85))
            ctx.setLineWidth(0.6)
            let spacing: CGFloat = 26
            var y = size.height - 64
            while y > 44 {
                ctx.move(to: CGPoint(x: 44, y: y))
                ctx.addLine(to: CGPoint(x: size.width - 44, y: y))
                y -= spacing
            }
            ctx.strokePath()

            // Subtle margin rule
            ctx.setStrokeColor(CGColor(red: 0.88, green: 0.65, blue: 0.65, alpha: 0.65))
            ctx.move(to: CGPoint(x: 72, y: 36))
            ctx.addLine(to: CGPoint(x: 72, y: size.height - 36))
            ctx.strokePath()
        case .grid:
            ctx.setStrokeColor(CGColor(red: 0.83, green: 0.86, blue: 0.89, alpha: 0.7))
            ctx.setLineWidth(0.5)
            let step: CGFloat = 22
            var x: CGFloat = 36
            while x <= size.width - 36 {
                ctx.move(to: CGPoint(x: x, y: 36))
                ctx.addLine(to: CGPoint(x: x, y: size.height - 36))
                x += step
            }
            var y: CGFloat = 36
            while y <= size.height - 36 {
                ctx.move(to: CGPoint(x: 36, y: y))
                ctx.addLine(to: CGPoint(x: size.width - 36, y: y))
                y += step
            }
            ctx.strokePath()
        }

        ctx.endPDFPage()
        ctx.closePDF()

        guard let doc = PDFDocument(data: pdfData as Data), let page = doc.page(at: 0) else {
            throw PDFEngineError.failedToRenderPage
        }
        return page
    }
}
