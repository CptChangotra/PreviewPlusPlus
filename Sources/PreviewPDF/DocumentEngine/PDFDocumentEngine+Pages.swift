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
        let next = ((page.rotation + deltaDegrees) % 360 + 360) % 360
        page.rotation = next
    }

    public func deletePage(at index: Int, in document: PDFDocument) throws {
        guard index >= 0, index < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(index)
        }
        document.removePage(at: index)
    }

    public func movePage(from sourceIndex: Int, to destinationIndex: Int, in document: PDFDocument) throws {
        guard sourceIndex >= 0, sourceIndex < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(sourceIndex)
        }
        guard destinationIndex >= 0, destinationIndex < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(destinationIndex)
        }
        guard sourceIndex != destinationIndex, let page = document.page(at: sourceIndex) else { return }
        document.removePage(at: sourceIndex)
        document.insert(page, at: destinationIndex)
    }

    // MARK: - Merge & Slide-In Pages

    /// Appends all pages from `source` to the end of `target`. Returns number of pages inserted.
    @discardableResult
    public func merge(document source: PDFDocument, into target: PDFDocument) -> Int {
        let indices = IndexSet(integersIn: 0..<source.pageCount)
        return slideInPages(from: source, pageIndices: indices, into: target, at: target.pageCount)
    }

    /// Slides selected pages from `source` into `target` at `insertionIndex`.
    @discardableResult
    public func slideInPages(
        from source: PDFDocument,
        pageIndices: IndexSet,
        into target: PDFDocument,
        at insertionIndex: Int
    ) -> Int {
        var cursor = min(max(0, insertionIndex), target.pageCount)
        var inserted = 0
        for index in pageIndices.sorted() {
            guard index >= 0, index < source.pageCount, let page = source.page(at: index) else {
                continue
            }
            if let copied = page.copy() as? PDFPage {
                target.insert(copied, at: cursor)
            } else {
                target.insert(page, at: cursor)
            }
            cursor += 1
            inserted += 1
        }
        return inserted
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
