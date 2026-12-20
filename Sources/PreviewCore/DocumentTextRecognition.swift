import AppKit
import ImageIO
import PDFKit
import Vision

public struct RecognizedTextLine: Equatable, Sendable {
    public let text: String
    /// PDF lines use page coordinates. Image lines use normalized coordinates with a bottom-left origin.
    public let bounds: CGRect
}

public enum DocumentTextRecognition {
    private final class CachedScan {
        let pages: [Int: [RecognizedTextLine]]
        init(_ pages: [Int: [RecognizedTextLine]]) { self.pages = pages }
    }

    // NSCache synchronizes concurrent access across workspace and tab search workers.
    nonisolated(unsafe) private static let scannedDocuments: NSCache<NSString, CachedScan> = {
        let cache = NSCache<NSString, CachedScan>()
        cache.countLimit = 32
        cache.totalCostLimit = 2_000_000
        return cache
    }()

    public static func clearScanCache() {
        scannedDocuments.removeAllObjects()
    }

    public static func imageLines(at url: URL) throws -> [RecognizedTextLine] {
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
        at url: URL, recognizeScanned: Bool = true,
        visit: (Int, String, Bool) -> Bool
    ) throws {
        guard let document = PDFDocument(url: url), !document.isLocked else {
            throw CocoaError(.fileReadCorruptFile)
        }
        _ = try scan(document, at: url, recognizeScanned: recognizeScanned, visit: visit)
    }

    public static func scannedPDFPages(at url: URL) throws -> [Int: [RecognizedTextLine]] {
        guard let document = PDFDocument(url: url), !document.isLocked else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try scan(document, at: url, recognizeScanned: true, scansOnly: true) { _, _, _ in true }
    }

    private static func scan(
        _ document: PDFDocument, at url: URL, recognizeScanned: Bool,
        scansOnly: Bool = false, visit: (Int, String, Bool) -> Bool
    ) throws -> [Int: [RecognizedTextLine]] {
        let metadata = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let key = metadata?.contentModificationDate.map { date in
            "\(url.standardizedFileURL.path):\(date.timeIntervalSinceReferenceDate):\(metadata?.fileSize ?? 0)" as NSString
        }
        let cached = recognizeScanned ? key.flatMap { scannedDocuments.object(forKey: $0) } : nil
        if let cached, scansOnly { return cached.pages }
        let allowsCopying = document.allowsCopying
        var result = cached?.pages ?? [:]
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            let keepGoing = try autoreleasepool {
                guard let page = document.page(at: index) else { return visit(index, "", allowsCopying) }
                let text = page.string ?? ""
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return visit(index, text, allowsCopying)
                }
                if recognizeScanned, cached == nil {
                    let lines = try pdfLines(on: page)
                    if !lines.isEmpty { result[index] = lines }
                }
                return scansOnly || visit(index, result[index]?.map(\.text).joined(separator: "\n") ?? "", allowsCopying)
            }
            // Never cache partial OCR as a complete scan.
            if !keepGoing { return result }
        }
        if recognizeScanned, cached == nil, let key {
            let cost = result.values.joined().reduce(0) { $0 + $1.text.utf8.count + 40 }
            scannedDocuments.setObject(CachedScan(result), forKey: key, cost: cost)
        }
        return result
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
