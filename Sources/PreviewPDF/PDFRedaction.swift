import AppKit
import PDFKit

/// A pending mark in unrotated PDF page coordinates.
public struct PDFRedaction {
    public let page: PDFPage
    public let bounds: CGRect

    public init(page: PDFPage, bounds: CGRect) {
        self.page = page
        self.bounds = bounds.standardized
    }
}

public enum PDFRedactionError: LocalizedError {
    case invalidRegion
    case unsupportedDocument
    case couldNotRender(Int)
    case couldNotWrite

    public var errorDescription: String? {
        switch self {
        case .invalidRegion: "A marked area no longer belongs to a visible PDF page. Clear the marks and try again."
        case .unsupportedDocument: "This PDF cannot be exported as a redacted copy."
        case .couldNotRender(let page): "Could not render page \(page). No redacted copy was written."
        case .couldNotWrite: "Could not write the redacted copy."
        }
    }
}

public extension PDFDocumentEngine {
    /// Build a new, image-only PDF. Only masked pixel buffers cross into the new file.
    func exportRedactedCopy(of document: PDFDocument, redactions: [PDFRedaction], to destination: URL) throws {
        guard !document.isEncrypted, !document.isLocked, document.pageCount > 0 else {
            throw PDFRedactionError.unsupportedDocument
        }
        let target = destination.resolvingSymlinksInPath()
        if let source = document.documentURL, source.resolvingSymlinksInPath().path == target.path {
            throw PDFRedactionError.couldNotWrite
        }
        guard !redactions.isEmpty else { throw PDFRedactionError.invalidRegion }
        var marksByPage: [Int: [CGRect]] = [:]
        for mark in redactions {
            let index = document.index(for: mark.page)
            let area = mark.bounds
            guard index >= 0, index < document.pageCount,
                  document.page(at: index) === mark.page,
                  area.minX.isFinite, area.minY.isFinite, area.width.isFinite, area.height.isFinite,
                  !area.isEmpty else { throw PDFRedactionError.invalidRegion }
            marksByPage[index, default: []].append(area)
        }

        let temporary = target.deletingLastPathComponent().appendingPathComponent(".\(UUID()).pdf.tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let output = CGContext(temporary as CFURL, mediaBox: nil, nil) else {
            throw PDFRedactionError.couldNotWrite
        }
        do {
            for index in 0..<document.pageCount {
                try autoreleasepool {
                    guard let pdfPage = document.page(at: index), let page = pdfPage.pageRef else {
                        throw PDFRedactionError.couldNotRender(index + 1)
                    }
                    try writeRasterPage(page, rotation: pdfPage.rotation, marks: marksByPage[index, default: []], index: index, to: output)
                }
            }
        } catch {
            output.closePDF()
            throw error
        }
        output.closePDF()
        guard CGPDFDocument(temporary as CFURL)?.numberOfPages == document.pageCount else {
            throw PDFRedactionError.couldNotWrite
        }
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: target)
        }
    }

    private func writeRasterPage(_ page: CGPDFPage, rotation: Int, marks: [CGRect], index: Int, to output: CGContext) throws {
        let crop = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
        let rotated = !rotation.isMultiple(of: 180)
        let size = rotated ? CGSize(width: crop.height, height: crop.width) : crop.size
        guard rotation.isMultiple(of: 90),
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            throw PDFRedactionError.couldNotRender(index + 1)
        }
        // Target 216 dpi and bound working memory even for oversized sheets.
        let scale = min(3, 5_000 / max(size.width, size.height))
        let width = Int(ceil(size.width * scale))
        let height = Int(ceil(size.height * scale))
        guard let raster = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw PDFRedactionError.couldNotRender(index + 1) }
        let pixels = CGRect(x: 0, y: 0, width: width, height: height)
        let orientation: CGAffineTransform
        switch ((rotation % 360) + 360) % 360 {
        case 90:
            orientation = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: -crop.minY, ty: crop.maxX)
        case 180:
            orientation = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: crop.maxX, ty: crop.maxY)
        case 270:
            orientation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: crop.maxY, ty: -crop.minX)
        default:
            orientation = CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
        }
        let transform = orientation.concatenating(
            CGAffineTransform(scaleX: pixels.width / size.width, y: pixels.height / size.height)
        )
        raster.setFillColor(CGColor.white)
        raster.fill(pixels)
        raster.saveGState()
        raster.concatenate(transform)
        raster.clip(to: crop)
        raster.drawPDFPage(page)
        raster.restoreGState()

        raster.setBlendMode(.copy)
        raster.setShouldAntialias(false)
        raster.setFillColor(CGColor.black)
        for mark in marks {
            let visible = mark.intersection(crop)
            guard !visible.isNull, !visible.isEmpty else { throw PDFRedactionError.invalidRegion }
            let mask = visible.applying(transform).integral.insetBy(dx: -1, dy: -1).intersection(pixels)
            guard !mask.isNull, !mask.isEmpty else { throw PDFRedactionError.invalidRegion }
            raster.fill(mask)
        }

        guard let image = raster.makeImage() else { throw PDFRedactionError.couldNotRender(index + 1) }
        var mediaBox = CGRect(origin: .zero, size: size)
        let pageInfo = [kCGPDFContextMediaBox as String: Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)]
        output.beginPDFPage(pageInfo as CFDictionary)
        output.draw(image, in: mediaBox)
        output.endPDFPage()
    }
}
