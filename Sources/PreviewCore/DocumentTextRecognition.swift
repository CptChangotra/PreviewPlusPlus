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

    public static func imageLines(at url: URL) throws -> [RecognizedTextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(url: url).perform([request])
        return lines(from: request)
    }

    /// Returns native text where available and operates on raster pixels for scanned pages.
    public static func pdfText(at url: URL, recognizeScanned: Bool = true) throws -> [String] {
        guard let document = PDFDocument(url: url), !document.isLocked else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let scans = recognizeScanned ? try scannedPDFPages(in: document, at: url) : [:]
        return try (0..<document.pageCount).map { index in
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { return "" }
            if let text = page.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
            return scans[index]?.map(\.text).joined(separator: "\n") ?? ""
        }
    }

    public static func scannedPDFPages(at url: URL) throws -> [Int: [RecognizedTextLine]] {
        guard let document = PDFDocument(url: url), !document.isLocked else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try scannedPDFPages(in: document, at: url)
    }

    private static func scannedPDFPages(in document: PDFDocument, at url: URL) throws -> [Int: [RecognizedTextLine]] {
        let metadata = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let key = metadata?.contentModificationDate.map { date in
            "\(url.standardizedFileURL.path):\(date.timeIntervalSinceReferenceDate):\(metadata?.fileSize ?? 0)" as NSString
        }
        if let key, let cached = scannedDocuments.object(forKey: key) { return cached.pages }
        var result: [Int: [RecognizedTextLine]] = [:]
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index),
                  (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let lines = try pdfLines(on: page)
            if !lines.isEmpty { result[index] = lines }
        }
        if let key {
            let cost = result.values.flatMap { $0 }.reduce(0) { $0 + $1.text.utf8.count + 40 }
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
