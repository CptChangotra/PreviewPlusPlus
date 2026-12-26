import AppKit
import ImageIO
import PDFKit
import Synchronization
import Vision

public struct RecognizedTextLine: Equatable, Sendable {
    public let text: String
    /// PDF lines use page coordinates. Image lines use normalized coordinates with a bottom-left origin.
    public let bounds: CGRect
}

public enum DocumentTextRecognition {
    /// Everything read from one file so far. A search that is stopped keeps the pages it finished.
    private final class CachedText: Sendable {
        struct Pages {
            var text: [Int: String] = [:]
            /// Pages without text of their own. Empty when recognition found nothing.
            var scans: [Int: [RecognizedTextLine]] = [:]
        }
        let pages = Mutex(Pages())

        var cost: Int {
            pages.withLock { pages in
                pages.text.values.reduce(0) { $0 + $1.utf8.count + 40 }
                    + pages.scans.values.joined().reduce(0) { $0 + $1.text.utf8.count + 80 }
            }
        }
    }

    // NSCache synchronizes concurrent access across workspace and tab search workers.
    nonisolated(unsafe) private static let readDocuments: NSCache<NSString, CachedText> = {
        let cache = NSCache<NSString, CachedText>()
        cache.totalCostLimit = 64_000_000
        return cache
    }()

    public static func clearScanCache() {
        readDocuments.removeAllObjects()
    }

    /// Hands `body` what is already known about the file, and keeps what it adds, also when it throws.
    private static func withCachedText<Result>(at url: URL, _ body: (CachedText) throws -> Result) rethrows -> Result {
        let path = url.resolvingSymlinksInPath().path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attributes[.modificationDate] as? Date else { return try body(CachedText()) }
        let key = "\(path):\(date.timeIntervalSinceReferenceDate):\(attributes[.size] ?? 0)" as NSString
        let cached = readDocuments.object(forKey: key) ?? CachedText()
        // Stored before reading, so that two readers of one file share their pages.
        readDocuments.setObject(cached, forKey: key, cost: cached.cost)
        defer { readDocuments.setObject(cached, forKey: key, cost: cached.cost) }
        return try body(cached)
    }

    public static func imageLines(at url: URL) throws -> [RecognizedTextLine] {
        try withCachedText(at: url) { cached in
            if let lines = cached.pages.withLock({ $0.scans[0] }) { return lines }
            let lines = try recognizeImage(at: url)
            cached.pages.withLock { $0.scans[0] = lines }
            return lines
        }
    }

    private static func recognizeImage(at url: URL) throws -> [RecognizedTextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        if url.pathExtension.lowercased() == "svg" {
            // Vision only decodes bitmaps.
            guard let image = rasterizeVector(at: url) else { throw CocoaError(.fileReadCorruptFile) }
            try VNImageRequestHandler(cgImage: image).perform([request])
        } else {
            try VNImageRequestHandler(url: url).perform([request])
        }
        return lines(from: request)
    }

    private static func rasterizeVector(at url: URL) -> CGImage? {
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = 2400 / max(image.size.width, image.size.height)
        let rect = CGRect(x: 0, y: 0, width: max(1, (image.size.width * scale).rounded()),
                          height: max(1, (image.size.height * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor.white)
        context.fill(rect)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: rect)
        return context.makeImage()
    }

    /// Returns native text where available and operates on raster pixels for scanned pages.
    public static func pdfText(at url: URL, recognizeScanned: Bool = true) throws -> [String] {
        var pages: [String] = []
        try visitPDFText(at: url, recognizeScanned: recognizeScanned) { _, text, _ in
            pages.append(text)
            return true
        }
        return pages
    }

    /// One page of an open document, recognized only when it has no text of its own. Empty for a page out of range.
    public static func pdfPageText(at index: Int, in document: PDFDocument) throws -> String {
        guard (0..<document.pageCount).contains(index), let page = document.page(at: index) else { return "" }
        let text = page.string ?? ""
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        try Task.checkCancellation()
        return try pdfLines(on: page).map(\.text).joined(separator: "\n")
    }

    /// Visit pages in Find order. Returning false stops before the next page, including its OCR.
    public static func visitPDFText(
        at url: URL, from firstPage: Int = 0, recognizeScanned: Bool = true,
        visit: (Int, String, Bool) -> Bool
    ) throws {
        try visitPages(at: url, from: firstPage) { index, page, allowsCopying in
            if let text = page.text { return visit(index, text, allowsCopying) }
            return visit(index, recognizeScanned ? try page.recognize().map(\.text).joined(separator: "\n") : "", allowsCopying)
        }
    }

    /// Like `visitPDFText`, but a scanned page that nobody has recognized yet comes back as nil instead of being recognized.
    public static func visitReadyPDFText(at url: URL, visit: (Int, String?, Bool) -> Bool) throws {
        try visitPages(at: url) { index, page, allowsCopying in
            visit(index, page.text ?? page.recognized?.map(\.text).joined(separator: "\n"), allowsCopying)
        }
    }

    public static func scannedPDFPages(at url: URL) throws -> [Int: [RecognizedTextLine]] {
        var result: [Int: [RecognizedTextLine]] = [:]
        try visitPages(at: url) { index, page, _ in
            guard page.text == nil else { return true }
            let lines = try page.recognize()
            if !lines.isEmpty { result[index] = lines }
            return true
        }
        return result
    }

    private struct PageReader {
        /// Nil when the page has no text of its own.
        let text: String?
        let recognized: [RecognizedTextLine]?
        let recognize: () throws -> [RecognizedTextLine]
    }

    private static func visitPages(at url: URL, from firstPage: Int = 0, visit: (Int, PageReader, Bool) throws -> Bool) throws {
        try withCachedText(at: url) { cached in
            // Opened after the file's date is noted, so a file replaced meanwhile never keeps its old text.
            guard let document = PDFDocument(url: url), !document.isLocked else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let allowsCopying = document.allowsCopying
            for index in firstPage..<max(firstPage, document.pageCount) {
                try Task.checkCancellation()
                let keepGoing = try autoreleasepool {
                    let (known, recognized) = cached.pages.withLock { ($0.text[index], $0.scans[index]) }
                    let text = known ?? document.page(at: index)?.string ?? ""
                    if known == nil { cached.pages.withLock { $0.text[index] = text } }
                    let isScan = text.allSatisfy(\.isWhitespace)
                    return try visit(index, PageReader(text: isScan ? nil : text, recognized: recognized) {
                        if let recognized { return recognized }
                        let lines = try document.page(at: index).map(pdfLines) ?? []
                        cached.pages.withLock { $0.scans[index] = lines }
                        return lines
                    }, allowsCopying)
                }
                if !keepGoing { return }
            }
        }
    }

    public static func pdfLines(on page: PDFPage) throws -> [RecognizedTextLine] {
        guard let raster = rasterize(page) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: raster.image).perform([request])
        let pixelTransform = CGAffineTransform(scaleX: CGFloat(raster.image.width), y: CGFloat(raster.image.height))
        return lines(from: request).map { line in
            RecognizedTextLine(text: line.text, bounds: line.bounds.applying(pixelTransform).applying(raster.pageToRaster.inverted()))
        }
    }

    public static func rasterize(_ page: PDFPage) -> (image: CGImage, pageToRaster: CGAffineTransform)? {
        guard let source = page.pageRef else { return nil }
        let bounds = source.getBoxRect(.cropBox)
        let rotated = abs(source.rotationAngle) % 180 == 90
        let natural = rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        guard natural.width > 0, natural.height > 0 else { return nil }
        let scale = min(3, 2400 / max(natural.width, natural.height))
        let width = max(1, Int((natural.width * scale).rounded()))
        let height = max(1, Int((natural.height * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let transform = source.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true)
        context.setFillColor(CGColor.white)
        context.fill(rect)
        context.concatenate(transform)
        context.drawPDFPage(source)
        return context.makeImage().map { ($0, transform) }
    }

    public static func bounds(for range: NSRange, in lines: [RecognizedTextLine]) -> CGRect? {
        var offset = 0
        var rect = CGRect.null
        for line in lines {
            let textRange = NSRange(location: offset, length: line.text.utf16.count)
            if NSIntersectionRange(textRange, range).length > 0 { rect = rect.union(line.bounds) }
            offset = textRange.upperBound + 1
        }
        return rect.isNull ? nil : rect
    }

    private static func lines(from request: VNRecognizeTextRequest) -> [RecognizedTextLine] {
        (request.results ?? []).compactMap { observation in
            observation.topCandidates(1).first.map {
                RecognizedTextLine(text: $0.string, bounds: observation.boundingBox)
            }
        }
    }
}
