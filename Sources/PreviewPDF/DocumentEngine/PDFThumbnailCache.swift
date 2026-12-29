import AppKit
import PDFKit

extension PDFDocumentEngine {
    public func thumbnail(for document: PDFDocument, pageIndex: Int, size: CGSize = CGSize(width: 140, height: 180)) -> NSImage? {
        guard (0..<document.pageCount).contains(pageIndex), let page = document.page(at: pageIndex) else { return nil }
        return thumbnailCache.thumbnail(for: document, page: page, size: size)
    }

    public func thumbnail(
        for page: PDFPage, in document: PDFDocument, size: CGSize = CGSize(width: 140, height: 180),
        usesDarkPages: Bool = false
    ) -> NSImage {
        thumbnailCache.thumbnail(for: document, page: page, size: size, usesDarkPages: usesDarkPages)
    }

    @MainActor
    public func readerThumbnail(
        for page: PDFPage, in document: PDFDocument, size: CGSize, usesDarkPages: Bool,
        box: PDFDisplayBox = .cropBox
    ) async -> NSImage? {
        let request = ReaderThumbnailRequest(page: page, document: document)
        let task = Task.detached(priority: .userInitiated) { [self] () -> NSImage? in
            guard !Task.isCancelled else { return nil }
            if box != .cropBox { return request.page.thumbnail(of: size, for: box) }
            return thumbnail(for: request.page, in: request.document, size: size, usesDarkPages: usesDarkPages)
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    public func clearThumbnailCache() {
        thumbnailCache.removeAll()
    }
}

/// Retain the original PDFKit page for background drawing, as PDFKit does for its
/// own tiles. The request only renders the page and never mutates document state.
private struct ReaderThumbnailRequest: @unchecked Sendable {
    let page: PDFPage
    let document: PDFDocument
}

final class PDFThumbnailCache {
    private let lock = NSLock()
    private let keyByDocument = NSMapTable<PDFDocument, NSString>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    private let images = NSCache<NSString, NSImage>()

    init() {
        images.countLimit = 120
        images.totalCostLimit = 24 * 1024 * 1024
    }

    func thumbnail(for document: PDFDocument, page: PDFPage, size: CGSize, usesDarkPages: Bool = false) -> NSImage {
        let identifier = lock.withLock {
            if let existing = keyByDocument.object(forKey: document) { return existing }
            let created = UUID().uuidString as NSString
            keyByDocument.setObject(created, forKey: document)
            return created
        }
        let pageIdentity = UInt(bitPattern: ObjectIdentifier(page))
        let crop = page.bounds(for: .cropBox)
        let key = "\(identifier)#\(pageIdentity)#r\(page.rotation)#\(crop)#\(size.width)x\(size.height)#\(usesDarkPages)" as NSString
        if let cached = images.object(forKey: key) { return cached }

        // PDFKit's own thumbnails also show the fields a form has hidden.
        let hidesFields = page.annotations.contains { $0.type == "Widget" && !$0.shouldDisplay }
        let image = usesDarkPages || hidesFields
            ? drawnThumbnail(for: page, crop: crop, size: size, isDark: usesDarkPages)
            : page.thumbnail(of: size, for: .cropBox)
        // Gallery and Retina thumbnails vary dramatically in size. Charge pixels, not points.
        let cost = image.representations.reduce(0) { total, rep in
            total + max(0, rep.pixelsWide) * max(0, rep.pixelsHigh) * 4
        }
        if !Task.isCancelled, cost > 0, cost <= images.totalCostLimit {
            lock.withLock {
                // A concurrent edit or purge can invalidate the request while PDFKit draws.
                guard keyByDocument.object(forKey: document) == identifier else { return }
                images.setObject(image, forKey: key, cost: cost)
            }
        }
        return image
    }

    private func drawnThumbnail(for page: PDFPage, crop: CGRect, size: CGSize, isDark: Bool) -> NSImage {
        let paper = crop.applying(page.transform(for: .cropBox))
        guard paper.width > 0, paper.height > 0, size.width > 0, size.height > 0 else {
            return page.thumbnail(of: size, for: .cropBox)
        }
        let scale = min(size.width / paper.width, size.height / paper.height)
        let pixels = CGSize(width: ceil(paper.width * scale * 2), height: ceil(paper.height * scale * 2))
        guard let width = Int(exactly: pixels.width), let height = Int(exactly: pixels.height),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height,
                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return page.thumbnail(of: size, for: .cropBox)
        }
        context.scaleBy(x: pixels.width / paper.width, y: pixels.height / paper.height)
        context.translateBy(x: -paper.minX, y: -paper.minY)
        PDFPageRendering(isDark: isDark).draw(page, to: context)
        guard let image = context.makeImage() else { return page.thumbnail(of: size, for: .cropBox) }
        return NSImage(cgImage: image, size: CGSize(width: paper.width * scale, height: paper.height * scale))
    }

    func removeAll() {
        lock.withLock {
            keyByDocument.removeAllObjects()
            images.removeAllObjects()
        }
    }
}
