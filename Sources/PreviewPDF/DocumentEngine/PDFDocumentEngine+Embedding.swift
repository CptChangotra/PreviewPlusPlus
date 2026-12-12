import AppKit
import Foundation
import PDFKit
import PreviewCore

extension PDFDocumentEngine {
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
}
