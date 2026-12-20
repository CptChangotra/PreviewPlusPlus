import CoreGraphics
import Foundation
import PDFKit

/// PDFKit renders complete tiles and does not expose the individual images it painted.
/// Track image placements with Quartz's content scanner in unrotated PDF coordinates.
enum PDFImageRegions {
    // NSCache synchronizes lookups and insertions. Entries hold immutable geometry.
    nonisolated(unsafe) private static let cache: NSCache<NSNumber, Entry> = {
        let cache = NSCache<NSNumber, Entry>()
        cache.countLimit = 128
        return cache
    }()

    static func path(for page: PDFPage) -> CGPath? {
        var regions = embeddedImages(on: page)
        for annotation in page.annotations where annotation.shouldDisplay && PDFImageStampStore.isPreviewPlusPlusImage(annotation) {
            guard let metadata = ImageObjectMetadata.decode(from: annotation),
                  metadata.rotation.isFinite,
                  metadata.displaySize.width.isFinite, metadata.displaySize.width > 0,
                  metadata.displaySize.height.isFinite, metadata.displaySize.height > 0 else { continue }
            let size = metadata.displaySize
            let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            var transform = CGAffineTransform(translationX: annotation.bounds.midX, y: annotation.bounds.midY)
                .rotated(by: metadata.rotation * .pi / 180)
            guard transform.isFinite else { continue }
            let stamp = CGPath(rect: rect, transform: &transform)
            regions = regions.map { $0.union(stamp) } ?? stamp
        }
        return regions
    }

    static func embeddedImages(on page: PDFPage) -> CGPath? {
        guard let pageRef = page.pageRef else { return nil }
        let key = NSNumber(value: UInt(bitPattern: ObjectIdentifier(page)))
        if let entry = cache.object(forKey: key), entry.page === page {
            return entry.path
        }
        let path = union(pictures(in: Scanner.images(on: pageRef), on: pageRef)[...])
        cache.setObject(Entry(page: page, path: path), forKey: key)
        return path
    }

    private static func union(_ paths: ArraySlice<CGPath>) -> CGPath {
        if paths.count <= 1 { return paths.first ?? CGMutablePath() }
        let mid = paths.index(paths.startIndex, offsetBy: paths.count / 2)
        return union(paths[..<mid]).union(union(paths[mid...]))
    }

    /// Leaves out images that are mostly blank paper, such as scanned pages, diagrams and screenshots
    /// of text. They belong to the page: keeping them white would leave glaring boxes on dark paper.
    private static func pictures(in images: [CGPath], on page: CGPDFPage) -> [CGPath] {
        let area = images.reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) }
            .intersection(page.getBoxRect(.mediaBox))
        guard area.width > 0, area.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return images }
        let scale = min(4, 320 / max(area.width, area.height))
        let width = max(1, Int(area.width * scale)), height = max(1, Int(area.height * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ), let data = context.data else { return images }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .low
        context.scaleBy(x: CGFloat(width) / area.width, y: CGFloat(height) / area.height)
        context.translateBy(x: -area.minX, y: -area.minY)
        context.drawPDFPage(page)
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        return images.filter { image in
            let box = image.boundingBoxOfPath.intersection(area)
            guard !box.isEmpty else { return true }
            let columns = max(0, Int((box.minX - area.minX) * scale))..<min(width, Int(((box.maxX - area.minX) * scale).rounded(.up)))
            // Bitmap rows run from the top of the page down.
            let rows = max(0, Int((area.maxY - box.maxY) * scale))..<min(height, Int(((area.maxY - box.minY) * scale).rounded(.up)))
            var blank = 0
            for y in rows {
                for x in columns {
                    let p = pixels + (y * width + x) * 4
                    let low = min(p[0], p[1], p[2]), high = max(p[0], p[1], p[2])
                    if low >= 190, high - low <= 45 { blank += 1 }
                }
            }
            return Double(blank) < 0.6 * Double(rows.count * columns.count)
        }
    }

    private final class Entry {
        weak var page: PDFPage?
        let path: CGPath

        init(page: PDFPage, path: CGPath) {
            self.page = page
            self.path = path
        }
    }

    private final class Scanner {
        private struct GraphicsState {
            var transform = CGAffineTransform.identity
            var clip: CGPath?
        }

        private var state: GraphicsState
        private var savedStates: [GraphicsState] = []
        private var currentPath = CGMutablePath()
        private var clippingRule: CGPathFillRule?
        private var images: [CGPath] = []
        private let resources: CGPDFDictionaryRef?
        private let ancestors: [CGPDFStreamRef]

        private init(state: GraphicsState, resources: CGPDFDictionaryRef?, ancestors: [CGPDFStreamRef]) {
            self.state = state
            self.resources = resources
            self.ancestors = ancestors
        }

        static func images(on page: CGPDFPage) -> [CGPath] {
            let stream = CGPDFContentStreamCreateWithPage(page)
            defer { CGPDFContentStreamRelease(stream) }
            let reader = Scanner(state: GraphicsState(), resources: pageResources(page.dictionary), ancestors: [])
            reader.scan(stream)
            return reader.images
        }

        private static func pageResources(_ page: CGPDFDictionaryRef?) -> CGPDFDictionaryRef? {
            var candidate = page
            for _ in 0..<32 {
                guard let dictionary = candidate else { break }
                var resources: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources) { return resources }
                candidate = nil
                CGPDFDictionaryGetDictionary(dictionary, "Parent", &candidate)
            }
            return nil
        }

        private func scan(_ stream: CGPDFContentStreamRef) {
            guard let operators = CGPDFOperatorTableCreate() else { return }
            defer { CGPDFOperatorTableRelease(operators) }
            Self.configure(operators)
            let scanner = CGPDFScannerCreate(stream, operators, Unmanaged.passUnretained(self).toOpaque())
            defer { CGPDFScannerRelease(scanner) }
            withExtendedLifetime(self) { _ = CGPDFScannerScan(scanner) }
        }

        private static func reader(_ info: UnsafeMutableRawPointer?) -> Scanner? {
            info.map { Unmanaged<Scanner>.fromOpaque($0).takeUnretainedValue() }
        }

        private static func configure(_ table: CGPDFOperatorTableRef) {
            CGPDFOperatorTableSetCallback(table, "q") { _, info in
                guard let reader = Scanner.reader(info) else { return }
                reader.savedStates.append(reader.state)
            }
            CGPDFOperatorTableSetCallback(table, "Q") { _, info in
                guard let reader = Scanner.reader(info), let state = reader.savedStates.popLast() else { return }
                reader.state = state
            }
            CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
                guard let reader = Scanner.reader(info), let v = Scanner.operands(6, from: scanner) else { return }
                reader.state.transform = Scanner.matrix(v).concatenating(reader.state.transform)
            }
            CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
                Scanner.reader(info)?.readXObject(scanner)
            }
            CGPDFOperatorTableSetCallback(table, "EI") { _, info in
                Scanner.reader(info)?.recordImage()
            }
            CGPDFOperatorTableSetCallback(table, "re") { scanner, info in
                guard let reader = Scanner.reader(info), let v = Scanner.operands(4, from: scanner) else { return }
                let rect = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
                reader.currentPath.addRect(rect, transform: reader.state.transform)
            }
            CGPDFOperatorTableSetCallback(table, "m") { scanner, info in
                guard let reader = Scanner.reader(info), let v = Scanner.operands(2, from: scanner) else { return }
                reader.currentPath.move(to: reader.point(v, 0))
            }
            CGPDFOperatorTableSetCallback(table, "l") { scanner, info in
                guard let reader = Scanner.reader(info), let v = Scanner.operands(2, from: scanner) else { return }
                reader.currentPath.addLine(to: reader.point(v, 0))
            }
            CGPDFOperatorTableSetCallback(table, "c") { scanner, info in
                guard let reader = Scanner.reader(info), let v = Scanner.operands(6, from: scanner) else { return }
                reader.currentPath.addCurve(to: reader.point(v, 4), control1: reader.point(v, 0), control2: reader.point(v, 2))
            }
            CGPDFOperatorTableSetCallback(table, "v") { scanner, info in
                guard let reader = Scanner.reader(info), let v = Scanner.operands(4, from: scanner) else { return }
                reader.currentPath.addCurve(to: reader.point(v, 2), control1: reader.currentPath.currentPoint, control2: reader.point(v, 0))
            }
            CGPDFOperatorTableSetCallback(table, "y") { scanner, info in
                guard let reader = Scanner.reader(info), let v = Scanner.operands(4, from: scanner) else { return }
                let end = reader.point(v, 2)
                reader.currentPath.addCurve(to: end, control1: reader.point(v, 0), control2: end)
            }
            CGPDFOperatorTableSetCallback(table, "h") { _, info in Scanner.reader(info)?.currentPath.closeSubpath() }
            CGPDFOperatorTableSetCallback(table, "W") { _, info in Scanner.reader(info)?.clippingRule = .winding }
            CGPDFOperatorTableSetCallback(table, "W*") { _, info in Scanner.reader(info)?.clippingRule = .evenOdd }
            for op in ["n", "S", "s", "f", "F", "f*", "B", "B*", "b", "b*"] {
                CGPDFOperatorTableSetCallback(table, op) { _, info in Scanner.reader(info)?.finishPath() }
            }
        }

        private func finishPath() {
            if let clippingRule {
                let clip = currentPath.normalized(using: clippingRule)
                state.clip = state.clip.map { $0.intersection(clip) } ?? clip
            }
            clippingRule = nil
            currentPath = CGMutablePath()
        }

        private func point(_ values: [CGFloat], _ index: Int) -> CGPoint {
            CGPoint(x: values[index], y: values[index + 1]).applying(state.transform)
        }

        private func recordImage() {
            var transform = state.transform
            guard transform.isFinite else { return }
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: &transform)
            guard !path.boundingBoxOfPath.isEmpty else { return }
            let footprint = state.clip.map { path.intersection($0) } ?? path
            if !footprint.isEmpty { images.append(footprint) }
        }

        private func readXObject(_ scanner: CGPDFScannerRef) {
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            let parent = CGPDFScannerGetContentStream(scanner)
            guard let object = CGPDFContentStreamGetResource(parent, "XObject", name) else { return }
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream) else { return }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return }
            switch String(cString: subtype) {
            case "Image":
                var stencil: CGPDFBoolean = 0
                CGPDFDictionaryGetBoolean(dictionary, "ImageMask", &stencil)
                if stencil == 0 { recordImage() }
            case "Form":
                scanForm(stream, dictionary: dictionary, parent: parent)
            default:
                break
            }
        }

        private func scanForm(_ form: CGPDFStreamRef, dictionary: CGPDFDictionaryRef, parent: CGPDFContentStreamRef) {
            guard ancestors.count < 24, !ancestors.contains(form) else { return }
            var formResources: CGPDFDictionaryRef?
            CGPDFDictionaryGetDictionary(dictionary, "Resources", &formResources)
            guard let formResources = formResources ?? resources else { return }
            var childState = state
            if let values = Self.numbers("Matrix", count: 6, from: dictionary) {
                childState.transform = Self.matrix(values).concatenating(state.transform)
            }
            guard childState.transform.isFinite else { return }
            if let v = Self.numbers("BBox", count: 4, from: dictionary) {
                var transform = childState.transform
                let bounds = CGRect(x: v[0], y: v[1], width: v[2] - v[0], height: v[3] - v[1])
                let clip = CGPath(rect: bounds, transform: &transform)
                childState.clip = state.clip.map { $0.intersection(clip) } ?? clip
            }
            let content = CGPDFContentStreamCreateWithStream(form, formResources, parent)
            defer { CGPDFContentStreamRelease(content) }
            let child = Scanner(state: childState, resources: formResources, ancestors: ancestors + [form])
            child.scan(content)
            images.append(contentsOf: child.images)
        }

        private static func matrix(_ v: [CGFloat]) -> CGAffineTransform {
            CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
        }

        private static func operands(_ count: Int, from scanner: CGPDFScannerRef) -> [CGFloat]? {
            var values = [CGFloat](repeating: 0, count: count)
            for index in values.indices.reversed() {
                guard CGPDFScannerPopNumber(scanner, &values[index]), values[index].isFinite else { return nil }
            }
            return values
        }

        private static func numbers(_ key: String, count: Int, from dictionary: CGPDFDictionaryRef) -> [CGFloat]? {
            var array: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dictionary, key, &array), let array, CGPDFArrayGetCount(array) == count else { return nil }
            var values = [CGFloat](repeating: 0, count: count)
            for index in values.indices {
                guard CGPDFArrayGetNumber(array, index, &values[index]), values[index].isFinite else { return nil }
            }
            return values
        }
    }
}

private extension CGAffineTransform {
    var isFinite: Bool {
        a.isFinite && b.isFinite && c.isFinite && d.isFinite && tx.isFinite && ty.isFinite
    }
}
