import AppKit
import PDFKit

extension PDFDocumentEngine {
    public func thumbnail(for document: PDFDocument, pageIndex: Int, size: CGSize = CGSize(width: 140, height: 180)) -> NSImage? {
        guard (0..<document.pageCount).contains(pageIndex), let page = document.page(at: pageIndex) else { return nil }
        return thumbnailCache.thumbnail(for: document, page: page, size: size)
    }

    public func thumbnail(for page: PDFPage, in document: PDFDocument, size: CGSize = CGSize(width: 140, height: 180)) -> NSImage {
        thumbnailCache.thumbnail(for: document, page: page, size: size)
    }

    public func clearThumbnailCache() {
        thumbnailCache.removeAll()
    }
}

final class PDFThumbnailCache {
    private let lock = NSLock()
    private let keyByDocument = NSMapTable<PDFDocument, NSString>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    private let images = NSCache<NSString, NSImage>()

    init() {
        images.countLimit = 120
    }

    func thumbnail(for document: PDFDocument, page: PDFPage, size: CGSize) -> NSImage {
        let identifier = lock.withLock {
            if let existing = keyByDocument.object(forKey: document) { return existing }
            let created = UUID().uuidString as NSString
            keyByDocument.setObject(created, forKey: document)
            return created
        }
        let pageIdentity = UInt(bitPattern: ObjectIdentifier(page))
        let key = "\(identifier)#\(pageIdentity)#r\(page.rotation)#\(size.width)x\(size.height)" as NSString
        if let cached = images.object(forKey: key) { return cached }

        let image = page.thumbnail(of: size, for: .cropBox)
        images.setObject(image, forKey: key)
        return image
    }

    func removeAll() {
        lock.withLock {
            keyByDocument.removeAllObjects()
            images.removeAllObjects()
        }
    }
}
