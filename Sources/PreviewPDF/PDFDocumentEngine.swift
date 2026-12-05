import AppKit
import Foundation
import PDFKit
import PreviewCore

public enum PDFEngineError: Error, LocalizedError, Sendable {
    case unreadableDocument(URL)
    case invalidPageIndex(Int)
    case failedToRenderPage
    case failedToWriteDocument(URL)

    public var errorDescription: String? {
        switch self {
        case .unreadableDocument(let url): "Could not open PDF at \(url.lastPathComponent)."
        case .invalidPageIndex(let index): "Invalid PDF page index: \(index)."
        case .failedToRenderPage: "Failed to render PDF page."
        case .failedToWriteDocument(let url): "Failed to save PDF to \(url.lastPathComponent)."
        }
    }
}

public enum PDFBlankPageStyle: String, CaseIterable, Sendable, Identifiable {
    case blank
    case ruled
    case grid

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .blank: "Blank Page"
        case .ruled: "Ruled Notes"
        case .grid: "Grid Paper"
        }
    }
}

public enum PDFHighlightColor: String, CaseIterable, Sendable, Identifiable {
    case yellow
    case green
    case blue
    case pink

    public var id: String { rawValue }

    public var nsColor: NSColor {
        switch self {
        case .yellow: NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.35, alpha: 0.55)
        case .green: NSColor(calibratedRed: 0.52, green: 0.87, blue: 0.58, alpha: 0.45)
        case .blue: NSColor(calibratedRed: 0.45, green: 0.74, blue: 0.98, alpha: 0.45)
        case .pink: NSColor(calibratedRed: 0.96, green: 0.55, blue: 0.68, alpha: 0.45)
        }
    }
}

/// Pure PDFKit + CoreGraphics engine for viewing, annotating, and editing PDFs.
public final class PDFDocumentEngine: @unchecked Sendable {
    private let thumbnailCache = NSCache<NSString, NSImage>()

    public init() {
        thumbnailCache.countLimit = 120
    }

    public func openDocument(at url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else {
            throw PDFEngineError.unreadableDocument(url)
        }
        return document
    }

    public func save(_ document: PDFDocument, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(UUID().uuidString).pdf.tmp")
        guard document.write(to: tempURL) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw PDFEngineError.failedToWriteDocument(url)
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw PDFEngineError.failedToWriteDocument(url)
        }
    }

    // MARK: - Thumbnails

    public func thumbnail(for document: PDFDocument, pageIndex: Int, size: CGSize = CGSize(width: 140, height: 180)) -> NSImage? {
        guard pageIndex >= 0, pageIndex < document.pageCount,
              let page = document.page(at: pageIndex) else {
            return nil
        }
        let docID = document.documentURL?.path ?? "mem"
        let key = "\(docID)#\(pageIndex)#\(Int(size.width))x\(Int(size.height))" as NSString
        if let cached = thumbnailCache.object(forKey: key) {
            return cached
        }
        let image = page.thumbnail(of: size, for: .cropBox)
        thumbnailCache.setObject(image, forKey: key)
        return image
    }

    // MARK: - Annotations (Preview Parity)

    @discardableResult
    public func addMarkup(
        subtype: PDFAnnotationSubtype,
        for selection: PDFSelection,
        color: PDFHighlightColor = .yellow,
        in document: PDFDocument
    ) -> [PDFAnnotation] {
        var added: [PDFAnnotation] = []
        for lineSelection in selection.selectionsByLine() {
            for page in lineSelection.pages {
                let bounds = lineSelection.bounds(for: page)
                guard !bounds.isEmpty else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                annotation.color = subtype == .highlight ? color.nsColor : color.nsColor.withAlphaComponent(0.95)
                page.addAnnotation(annotation)
                added.append(annotation)
            }
        }
        return added
    }

    @discardableResult
    public func addStickyNote(
        text: String,
        at point: CGPoint,
        onPageAt pageIndex: Int,
        in document: PDFDocument,
        color: NSColor = NSColor(calibratedRed: 0.99, green: 0.87, blue: 0.42, alpha: 1.0)
    ) throws -> PDFAnnotation {
        guard let page = document.page(at: pageIndex) else {
            throw PDFEngineError.invalidPageIndex(pageIndex)
        }
        let bounds = CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)
        let annotation = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
        annotation.contents = text
        annotation.color = color
        page.addAnnotation(annotation)
        return annotation
    }

    @discardableResult
    public func addFreeText(
        _ text: String,
        bounds: CGRect,
        onPageAt pageIndex: Int,
        in document: PDFDocument,
        fontSize: CGFloat = 14,
        textColor: NSColor = .labelColor
    ) throws -> PDFAnnotation {
        guard let page = document.page(at: pageIndex) else {
            throw PDFEngineError.invalidPageIndex(pageIndex)
        }
        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = text
        annotation.font = NSFont.systemFont(ofSize: fontSize)
        annotation.fontColor = textColor
        annotation.color = NSColor.clear
        page.addAnnotation(annotation)
        return annotation
    }

    @discardableResult
    public func addInkStroke(
        points: [CGPoint],
        onPageAt pageIndex: Int,
        in document: PDFDocument,
        color: NSColor = .systemBlue,
        lineWidth: CGFloat = 2.5
    ) throws -> PDFAnnotation {
        guard let page = document.page(at: pageIndex) else {
            throw PDFEngineError.invalidPageIndex(pageIndex)
        }
        guard points.count >= 2 else {
            throw PDFEngineError.failedToRenderPage
        }

        var minX = points[0].x, maxX = points[0].x
        var minY = points[0].y, maxY = points[0].y
        for p in points {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        let padding = lineWidth * 2
        let bounds = CGRect(
            x: minX - padding,
            y: minY - padding,
            width: max(4, (maxX - minX) + padding * 2),
            height: max(4, (maxY - minY) + padding * 2)
        )

        let path = NSBezierPath()
        path.move(to: CGPoint(x: points[0].x - bounds.minX, y: points[0].y - bounds.minY))
        for p in points.dropFirst() {
            path.line(to: CGPoint(x: p.x - bounds.minX, y: p.y - bounds.minY))
        }

        let border = PDFBorder()
        border.lineWidth = lineWidth

        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.color = color
        annotation.border = border
        annotation.add(path)
        page.addAnnotation(annotation)
        return annotation
    }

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

    // MARK: - Image & Signature Embedding (Standard PDF Page Compositing)

    /// Embeds an image onto the specified PDF page at `pageRect` (in PDF page coordinates),
    /// preserving existing page content and annotations cleanly so all PDF viewers render it.
    @discardableResult
    public func embedImage(
        _ image: NSImage,
        onPageAt pageIndex: Int,
        pageRect: CGRect,
        in document: PDFDocument
    ) throws -> PDFPage {
        guard let existingPage = document.page(at: pageIndex) else {
            throw PDFEngineError.invalidPageIndex(pageIndex)
        }
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw PDFEngineError.failedToRenderPage
        }

        var mediaBox = existingPage.bounds(for: .mediaBox)
        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw PDFEngineError.failedToRenderPage
        }

        let existingAnnotations = existingPage.annotations

        ctx.beginPDFPage(nil)
        if let pageRef = existingPage.pageRef {
            ctx.saveGState()
            ctx.drawPDFPage(pageRef)
            ctx.restoreGState()
        }
        ctx.draw(cgImage, in: pageRect)
        ctx.endPDFPage()
        ctx.closePDF()

        guard let tempDoc = PDFDocument(data: pdfData as Data),
              let newPage = tempDoc.page(at: 0) else {
            throw PDFEngineError.failedToRenderPage
        }

        for annotation in existingAnnotations {
            newPage.addAnnotation(annotation)
        }
        newPage.rotation = existingPage.rotation

        document.removePage(at: pageIndex)
        document.insert(newPage, at: pageIndex)
        return newPage
    }

    /// Embeds a saved signature PNG onto a PDF page at the requested rectangle.
    @discardableResult
    public func embedSignature(
        _ signature: SavedSignature,
        onPageAt pageIndex: Int,
        pageRect: CGRect,
        in document: PDFDocument
    ) throws -> PDFPage {
        guard let image = NSImage(data: signature.pngData) else {
            throw PDFEngineError.failedToRenderPage
        }
        return try embedImage(image, onPageAt: pageIndex, pageRect: pageRect, in: document)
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
