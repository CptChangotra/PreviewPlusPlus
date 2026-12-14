import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Observation
import PDFKit
import PreviewCore
import UniformTypeIdentifiers

// MARK: - Metadata & Geometry

public struct ImageObjectMetadata: Codable, Equatable, Sendable {
    public static let annotationKey = PDFAnnotationKey(rawValue: "/PPPImageMeta")
    public static let currentVersion = 1

    public var version: Int
    /// Normalized [0..1] crop rectangle in CG image coordinates (bottom-left origin).
    public var cropRect: CGRect
    /// Counter-clockwise rotation angle in PDF page coordinates (degrees).
    public var rotation: Double
    /// Unrotated cropped display size in PDF points.
    public var displaySize: CGSize
    public var isJPEG: Bool

    public init(
        version: Int = currentVersion,
        cropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
        rotation: Double = 0,
        displaySize: CGSize,
        isJPEG: Bool = false
    ) {
        self.version = version
        self.cropRect = cropRect
        self.rotation = rotation
        self.displaySize = displaySize
        self.isJPEG = isJPEG
    }

    public func encodedJSON() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func decode(from annotation: PDFAnnotation) -> ImageObjectMetadata? {
        guard let raw = annotation.value(forAnnotationKey: annotationKey) as? String,
              let data = raw.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(ImageObjectMetadata.self, from: data)
    }
}

public final class ImageObjectSource: @unchecked Sendable, Equatable {
    public let id: UUID
    public let cgImage: CGImage
    public let jpegData: Data?
    public let pixelSize: CGSize
    public let pointSize: CGSize

    public init(
        id: UUID = UUID(),
        cgImage: CGImage,
        jpegData: Data? = nil,
        pointSize: CGSize? = nil
    ) {
        self.id = id
        self.cgImage = cgImage
        self.jpegData = jpegData
        let px = CGSize(width: cgImage.width, height: cgImage.height)
        self.pixelSize = px
        self.pointSize = pointSize ?? px
    }

    public convenience init(payload: ImagePastePayload) {
        self.init(
            cgImage: payload.cgImage,
            jpegData: payload.format == .jpeg ? payload.data : nil,
            pointSize: payload.pointSize
        )
    }

    public static func == (lhs: ImageObjectSource, rhs: ImageObjectSource) -> Bool {
        lhs.id == rhs.id && lhs.pixelSize == rhs.pixelSize && lhs.jpegData == rhs.jpegData
    }
}

public struct ImageObjectDraft: Equatable {
    public var image: ImageObjectSource
    /// Normalized [0..1] crop rect in CG image coordinates (bottom-left origin).
    public var cropRect: CGRect
    /// Counter-clockwise rotation angle in PDF page coordinates (degrees).
    public var rotation: Double
    /// Unrotated cropped display size in PDF points.
    public var size: CGSize
    /// Center point in PDF page coordinates.
    public var center: CGPoint
    public var pageIndex: Int

    public static let minimumDisplaySize: CGFloat = 12
    public static let minimumInitialShortSide: CGFloat = 24
    public static let minimumCropPixels: CGFloat = 8

    public init(
        image: ImageObjectSource,
        cropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
        rotation: Double = 0,
        size: CGSize,
        center: CGPoint,
        pageIndex: Int
    ) {
        self.image = image
        self.cropRect = cropRect
        self.rotation = rotation
        self.size = size
        self.center = center
        self.pageIndex = pageIndex
    }

    public var origin: CGPoint {
        get { bounds.origin }
        set {
            let aabb = Self.boundingBoxSize(for: size, rotation: rotation)
            center = CGPoint(x: newValue.x + aabb.width / 2, y: newValue.y + aabb.height / 2)
        }
    }

    public var bounds: CGRect {
        let aabb = Self.boundingBoxSize(for: size, rotation: rotation)
        return CGRect(
            x: center.x - aabb.width / 2,
            y: center.y - aabb.height / 2,
            width: aabb.width,
            height: aabb.height
        )
    }

    public static func boundingBoxSize(for size: CGSize, rotation degrees: Double) -> CGSize {
        let rad = degrees * .pi / 180.0
        let c = abs(cos(rad))
        let s = abs(sin(rad))
        return CGSize(
            width: max(1, size.width * CGFloat(c) + size.height * CGFloat(s)),
            height: max(1, size.width * CGFloat(s) + size.height * CGFloat(c))
        )
    }

    public static func clampedCenter(
        _ center: CGPoint,
        forSize size: CGSize,
        rotation degrees: Double,
        inside pageBounds: CGRect
    ) -> CGPoint {
        let aabb = boundingBoxSize(for: size, rotation: degrees)
        let halfW = min(aabb.width / 2, pageBounds.width / 2)
        let halfH = min(aabb.height / 2, pageBounds.height / 2)
        let minX = pageBounds.minX + halfW
        let maxX = max(minX, pageBounds.maxX - halfW)
        let minY = pageBounds.minY + halfH
        let maxY = max(minY, pageBounds.maxY - halfH)
        return CGPoint(
            x: min(max(center.x, minX), maxX),
            y: min(max(center.y, minY), maxY)
        )
    }

    public static func clampedSize(
        _ size: CGSize,
        rotation degrees: Double,
        inside pageBounds: CGRect,
        preserveAspect: Bool = false
    ) -> CGSize {
        var w = max(minimumDisplaySize, size.width)
        var h = max(minimumDisplaySize, size.height)
        let aabb = boundingBoxSize(for: CGSize(width: w, height: h), rotation: degrees)
        if aabb.width > pageBounds.width || aabb.height > pageBounds.height {
            let scaleX = aabb.width > 0 ? pageBounds.width / aabb.width : 1
            let scaleY = aabb.height > 0 ? pageBounds.height / aabb.height : 1
            let factor = max(0.01, min(scaleX, scaleY))
            if preserveAspect {
                w = max(min(minimumDisplaySize, pageBounds.width), w * factor)
                h = max(min(minimumDisplaySize, pageBounds.height), h * factor)
            } else {
                w = max(min(minimumDisplaySize, pageBounds.width), w * factor)
                h = max(min(minimumDisplaySize, pageBounds.height), h * factor)
            }
        }
        return CGSize(width: w, height: h)
    }

    public mutating func clamp(to pageBounds: CGRect, preserveAspect: Bool = false) {
        size = Self.clampedSize(size, rotation: rotation, inside: pageBounds, preserveAspect: preserveAspect)
        center = Self.clampedCenter(center, forSize: size, rotation: rotation, inside: pageBounds)
    }

    /// Initial placement size: image point size capped to 60% of page width/height, aspect preserved, min 24 pt short side.
    public static func initialDisplaySize(for pointSize: CGSize, pageBounds: CGRect, pageRotation: Int) -> CGSize {
        let rawW = max(1, pointSize.width)
        let rawH = max(1, pointSize.height)
        let isSwap = abs(pageRotation) % 180 == 90
        let visiblePageW = isSwap ? pageBounds.height : pageBounds.width
        let visiblePageH = isSwap ? pageBounds.width : pageBounds.height
        let maxW = max(1, visiblePageW * 0.60)
        let maxH = max(1, visiblePageH * 0.60)

        var w = rawW
        var h = rawH
        let downScale = min(1.0, min(maxW / w, maxH / h))
        w *= downScale
        h *= downScale

        let shortSide = min(w, h)
        if shortSide < minimumInitialShortSide {
            let upScale = minimumInitialShortSide / max(1, shortSide)
            let cappedUp = min(upScale, min(maxW / max(1, w), maxH / max(1, h)))
            w *= max(1, cappedUp)
            h *= max(1, cappedUp)
        }
        return CGSize(width: w, height: h)
    }

    /// Hit-tests `pagePoint` against the true rotated rectangle of the object (not just its AABB).
    public func contains(_ pagePoint: CGPoint, tolerance: CGFloat = 0) -> Bool {
        let local = toLocalPoint(pagePoint)
        return abs(local.x) <= size.width / 2 + tolerance
            && abs(local.y) <= size.height / 2 + tolerance
    }

    public func toLocalPoint(_ pagePoint: CGPoint) -> CGPoint {
        let dx = pagePoint.x - center.x
        let dy = pagePoint.y - center.y
        let rad = -rotation * .pi / 180.0
        let c = CGFloat(cos(rad))
        let s = CGFloat(sin(rad))
        return CGPoint(x: dx * c - dy * s, y: dx * s + dy * c)
    }

    public func toPagePoint(_ localPoint: CGPoint) -> CGPoint {
        let rad = rotation * .pi / 180.0
        let c = CGFloat(cos(rad))
        let s = CGFloat(sin(rad))
        return CGPoint(
            x: center.x + localPoint.x * c - localPoint.y * s,
            y: center.y + localPoint.x * s + localPoint.y * c
        )
    }

    /// Full uncropped image rectangle in local coordinates relative to `center`.
    public var fullImageLocalRect: CGRect {
        let cw = max(0.0001, cropRect.width)
        let ch = max(0.0001, cropRect.height)
        let fullW = size.width / cw
        let fullH = size.height / ch
        return CGRect(
            x: -size.width / 2 - cropRect.minX * fullW,
            y: -size.height / 2 - cropRect.minY * fullH,
            width: fullW,
            height: fullH
        )
    }

    /// Clamps a proposed normalized crop rect to `[0, 1]` and at least 8 px of source image.
    public func clampedCropRect(_ proposed: CGRect) -> CGRect {
        let minW = min(1.0, Self.minimumCropPixels / max(1, image.pixelSize.width))
        let minH = min(1.0, Self.minimumCropPixels / max(1, image.pixelSize.height))
        let w = min(1.0, max(minW, proposed.width))
        let h = min(1.0, max(minH, proposed.height))
        let x = min(max(0.0, proposed.minX), 1.0 - w)
        let y = min(max(0.0, proposed.minY), 1.0 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Updates `cropRect`, `size`, and `center` together so uncropped pixels stay pinned in place on the page.
    public mutating func applyCrop(_ newCrop: CGRect, clampedTo pageBounds: CGRect) {
        let clamped = clampedCropRect(newCrop)
        let full = fullImageLocalRect
        let newSize = CGSize(width: clamped.width * full.width, height: clamped.height * full.height)
        let deltaLocal = CGPoint(
            x: (clamped.midX - cropRect.midX) * full.width,
            y: (clamped.midY - cropRect.midY) * full.height
        )
        let newCenter = toPagePoint(deltaLocal)
        cropRect = clamped
        size = newSize
        center = newCenter
        clamp(to: pageBounds)
    }

    /// Restores full `[0, 0, 1, 1]` crop while keeping the center and current point-per-pixel scale.
    public mutating func resetCrop(clampedTo pageBounds: CGRect) {
        applyCrop(CGRect(x: 0, y: 0, width: 1, height: 1), clampedTo: pageBounds)
    }

    public func metadata() -> ImageObjectMetadata {
        ImageObjectMetadata(
            cropRect: cropRect,
            rotation: rotation,
            displaySize: size,
            isJPEG: image.jpegData != nil
        )
    }
}

// MARK: - Stamp Annotation & Compiler

public final class PDFImageStampAnnotation: PDFAnnotation {
    public var source: ImageObjectSource?
    public var metadata: ImageObjectMetadata?

    public override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let source, let metadata,
              metadata.displaySize.width > 0, metadata.displaySize.height > 0,
              metadata.cropRect.width > 0, metadata.cropRect.height > 0 else {
            super.draw(with: box, in: context)
            return
        }
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: CGFloat(metadata.rotation) * .pi / 180.0)

        let cw = metadata.displaySize.width
        let ch = metadata.displaySize.height
        let clipRect = CGRect(x: -cw / 2, y: -ch / 2, width: cw, height: ch)
        context.clip(to: clipRect)

        let fullW = cw / metadata.cropRect.width
        let fullH = ch / metadata.cropRect.height
        let fullX = -cw / 2 - metadata.cropRect.minX * fullW
        let fullY = -ch / 2 - metadata.cropRect.minY * fullH
        context.draw(source.cgImage, in: CGRect(x: fullX, y: fullY, width: fullW, height: fullH))
        context.restoreGState()
    }
}

@MainActor
public enum PDFImageStampStore {
    private final class SourceBox {
        let source: ImageObjectSource
        let ownerDocument: PDFDocument?
        init(_ source: ImageObjectSource, ownerDocument: PDFDocument? = nil) {
            self.source = source
            self.ownerDocument = ownerDocument
        }
    }

    private static let cache = NSMapTable<PDFAnnotation, SourceBox>.weakToStrongObjects()

    nonisolated public static func isPreviewPlusPlusImage(_ annotation: PDFAnnotation) -> Bool {
        annotation.type == "Stamp" && annotation.value(forAnnotationKey: ImageObjectMetadata.annotationKey) != nil
    }

    public static func draft(from annotation: PDFAnnotation, on page: PDFPage, pageIndex: Int) -> ImageObjectDraft? {
        guard let meta = ImageObjectMetadata.decode(from: annotation),
              let source = resolveSource(for: annotation, on: page) else {
            return nil
        }
        let bounds = annotation.bounds
        return ImageObjectDraft(
            image: source,
            cropRect: meta.cropRect,
            rotation: meta.rotation,
            size: meta.displaySize,
            center: CGPoint(x: bounds.midX, y: bounds.midY),
            pageIndex: pageIndex
        )
    }

    public static func resolveSource(for annotation: PDFAnnotation, on page: PDFPage) -> ImageObjectSource? {
        if let boxed = cache.object(forKey: annotation) {
            return boxed.source
        }
        if let stamp = annotation as? PDFImageStampAnnotation, let source = stamp.source {
            cache.setObject(SourceBox(source), forKey: annotation)
            return source
        }
        if let extracted = extractSourceFromPageRef(annotation: annotation, on: page) {
            cache.setObject(SourceBox(extracted), forKey: annotation)
            return extracted
        }
        return nil
    }

    /// Compiles a native `PDFAnnotation` (`.stamp`) with serialized `/AP /N` Form XObject and `/PPPImageMeta`
    /// so live rendering and reopened rendering are identical across all page rotations and PDF viewers.
    public static func compileAnnotation(for draft: ImageObjectDraft, matching page: PDFPage) -> PDFAnnotation {
        let mediaBox = page.bounds(for: .mediaBox)
        let cropBox = page.bounds(for: .cropBox)
        var box = mediaBox
        let pdfData = NSMutableData()
        if let consumer = CGDataConsumer(data: pdfData as CFMutableData),
           let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) {
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
            ctx.closePDF()
        }
        if let scratch = PDFDocument(data: pdfData as Data), let scratchPage = scratch.page(at: 0) {
            scratchPage.setBounds(cropBox, for: .cropBox)
            scratchPage.rotation = page.rotation
            let meta = draft.metadata()
            let stamp = PDFImageStampAnnotation(bounds: draft.bounds, forType: .stamp, withProperties: nil)
            stamp.source = draft.image
            stamp.metadata = meta
            if let json = meta.encodedJSON() {
                stamp.setValue(json, forAnnotationKey: ImageObjectMetadata.annotationKey)
            }
            scratchPage.addAnnotation(stamp)
            if let serialized = scratch.dataRepresentation(),
               let compiledDoc = PDFDocument(data: serialized),
               let compiled = compiledDoc.page(at: 0)?.annotations.first {
                compiledDoc.page(at: 0)?.removeAnnotation(compiled)
                cache.setObject(SourceBox(draft.image, ownerDocument: compiledDoc), forKey: compiled)
                return compiled
            }
        }

        let fallback = PDFImageStampAnnotation(bounds: draft.bounds, forType: .stamp, withProperties: nil)
        let meta = draft.metadata()
        fallback.source = draft.image
        fallback.metadata = meta
        if let json = meta.encodedJSON() {
            fallback.setValue(json, forAnnotationKey: ImageObjectMetadata.annotationKey)
        }
        cache.setObject(SourceBox(draft.image), forKey: fallback)
        return fallback
    }

    private static func extractSourceFromPageRef(annotation: PDFAnnotation, on page: PDFPage) -> ImageObjectSource? {
        guard let pageDict = page.pageRef?.dictionary else { return nil }
        var annotsArray: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(pageDict, "Annots", &annotsArray), let annotsArray else { return nil }

        let targetMeta = annotation.value(forAnnotationKey: ImageObjectMetadata.annotationKey) as? String
        let targetRect = annotation.bounds
        let count = CGPDFArrayGetCount(annotsArray)

        for idx in 0..<count {
            var annotDict: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(annotsArray, idx, &annotDict), let annotDict else { continue }
            var subtypePtr: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(annotDict, "Subtype", &subtypePtr),
                  let subtypePtr, String(cString: subtypePtr) == "Stamp" else { continue }

            if let targetMeta {
                var metaStr: CGPDFStringRef?
                if CGPDFDictionaryGetString(annotDict, "PPPImageMeta", &metaStr), let metaStr,
                   let cfStr = CGPDFStringCopyTextString(metaStr) as String?, cfStr != targetMeta {
                    continue
                }
            }
            var rectArray: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(annotDict, "Rect", &rectArray), let rectArray,
               CGPDFArrayGetCount(rectArray) == 4 {
                var x1: CGPDFReal = 0, y1: CGPDFReal = 0, x2: CGPDFReal = 0, y2: CGPDFReal = 0
                CGPDFArrayGetNumber(rectArray, 0, &x1)
                CGPDFArrayGetNumber(rectArray, 1, &y1)
                CGPDFArrayGetNumber(rectArray, 2, &x2)
                CGPDFArrayGetNumber(rectArray, 3, &y2)
                let rect = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
                if abs(rect.minX - targetRect.minX) > 1.0 || abs(rect.minY - targetRect.minY) > 1.0
                    || abs(rect.width - targetRect.width) > 1.0 || abs(rect.height - targetRect.height) > 1.0 {
                    continue
                }
            }

            if let source = extractImageFromAnnotDict(annotDict) {
                return source
            }
        }
        return nil
    }

    private static func extractImageFromAnnotDict(_ annotDict: CGPDFDictionaryRef) -> ImageObjectSource? {
        var apDict: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(annotDict, "AP", &apDict), let apDict else { return nil }
        var nStream: CGPDFStreamRef?
        guard CGPDFDictionaryGetStream(apDict, "N", &nStream), let nStream else { return nil }
        return extractImage(fromFormStream: nStream, depth: 0)
    }

    private static func extractImage(fromFormStream stream: CGPDFStreamRef, depth: Int) -> ImageObjectSource? {
        guard depth < 6, let dict = CGPDFStreamGetDictionary(stream) else { return nil }
        var resDict: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dict, "Resources", &resDict), let resDict else { return nil }
        var xobjDict: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resDict, "XObject", &xobjDict), let xobjDict else { return nil }

        var found: ImageObjectSource?
        CGPDFDictionaryApplyBlock(xobjDict, { _, obj, _ in
            guard found == nil else { return false }
            var childStream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(obj, .stream, &childStream), let childStream,
                  let childDict = CGPDFStreamGetDictionary(childStream) else {
                return true
            }
            var subtypePtr: UnsafePointer<CChar>?
            if CGPDFDictionaryGetName(childDict, "Subtype", &subtypePtr), let subtypePtr {
                let subtype = String(cString: subtypePtr)
                if subtype == "Form" {
                    if let nested = extractImage(fromFormStream: childStream, depth: depth + 1) {
                        found = nested
                        return false
                    }
                    return true
                }
            }
            if let source = buildImageSource(from: childStream) {
                found = source
                return false
            }
            return true
        }, nil)
        return found
    }

    private static func buildImageSource(from imgStream: CGPDFStreamRef) -> ImageObjectSource? {
        guard let imgDict = CGPDFStreamGetDictionary(imgStream) else { return nil }
        var w: CGPDFInteger = 0, h: CGPDFInteger = 0, bpc: CGPDFInteger = 8
        guard CGPDFDictionaryGetInteger(imgDict, "Width", &w),
              CGPDFDictionaryGetInteger(imgDict, "Height", &h),
              w > 0, h > 0 else { return nil }
        _ = CGPDFDictionaryGetInteger(imgDict, "BitsPerComponent", &bpc)

        var csObj: CGPDFObjectRef?
        let colorSpace: CGColorSpace = if CGPDFDictionaryGetObject(imgDict, "ColorSpace", &csObj), let csObj,
                                          let parsed = cgColorSpace(from: csObj) {
            parsed
        } else {
            CGColorSpaceCreateDeviceRGB()
        }

        var format: CGPDFDataFormat = .raw
        guard let data = CGPDFStreamCopyData(imgStream, &format) as Data? else { return nil }

        if format == .jpegEncoded {
            if let src = CGImageSourceCreateWithData(data as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                return ImageObjectSource(cgImage: cg, jpegData: data)
            }
        }

        let components = max(1, colorSpace.numberOfComponents)
        let bytesPerRow = (Int(w) * components * Int(bpc) + 7) / 8
        guard let provider = CGDataProvider(data: data as CFData),
              let baseImage = CGImage(
                  width: Int(w), height: Int(h), bitsPerComponent: Int(bpc),
                  bitsPerPixel: components * Int(bpc), bytesPerRow: bytesPerRow,
                  space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }

        var smaskStream: CGPDFStreamRef?
        if CGPDFDictionaryGetStream(imgDict, "SMask", &smaskStream), let smaskStream {
            var sFmt: CGPDFDataFormat = .raw
            if let sData = CGPDFStreamCopyData(smaskStream, &sFmt) as Data?,
               let baseData = baseImage.dataProvider?.data as Data?,
               sData.count == Int(w) * Int(h),
               components == 3, baseData.count == Int(w) * Int(h) * 3 {
                var rgba = [UInt8](repeating: 0, count: Int(w) * Int(h) * 4)
                for i in 0..<(Int(w) * Int(h)) {
                    rgba[i * 4 + 0] = baseData[i * 3 + 0]
                    rgba[i * 4 + 1] = baseData[i * 3 + 1]
                    rgba[i * 4 + 2] = baseData[i * 3 + 2]
                    rgba[i * 4 + 3] = sData[i]
                }
                if let rgbaProv = CGDataProvider(data: Data(rgba) as CFData),
                   let composed = CGImage(
                       width: Int(w), height: Int(h), bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: Int(w) * 4, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: rgbaProv, decode: nil, shouldInterpolate: true, intent: .defaultIntent
                   ) {
                    return ImageObjectSource(cgImage: composed, jpegData: nil)
                }
            }
        }
        return ImageObjectSource(cgImage: baseImage, jpegData: nil)
    }

    private static func cgColorSpace(from pdfObj: CGPDFObjectRef) -> CGColorSpace? {
        var namePtr: UnsafePointer<CChar>?
        if CGPDFObjectGetValue(pdfObj, .name, &namePtr), let namePtr {
            switch String(cString: namePtr) {
            case "DeviceRGB": return CGColorSpaceCreateDeviceRGB()
            case "DeviceGray": return CGColorSpaceCreateDeviceGray()
            case "DeviceCMYK": return CGColorSpaceCreateDeviceCMYK()
            default: return nil
            }
        }
        var array: CGPDFArrayRef?
        guard CGPDFObjectGetValue(pdfObj, .array, &array), let array,
              CGPDFArrayGetCount(array) >= 2 else { return nil }
        var csNamePtr: UnsafePointer<CChar>?
        guard CGPDFArrayGetName(array, 0, &csNamePtr), let csNamePtr,
              String(cString: csNamePtr) == "ICCBased" else { return nil }
        var iccStream: CGPDFStreamRef?
        guard CGPDFArrayGetStream(array, 1, &iccStream), let iccStream else { return nil }
        var fmt: CGPDFDataFormat = .raw
        guard let iccData = CGPDFStreamCopyData(iccStream, &fmt) as Data? else { return nil }
        return CGColorSpace(iccData: iccData as CFData)
    }
}

// MARK: - ImageObjectController

@MainActor
@Observable
public final class ImageObjectController {
    public enum TransformKind: Equatable, Sendable {
        case move, resize, rotate
    }

    public enum Phase: Equatable {
        case idle
        case placed
        case transforming(TransformKind)
        case cropping
        case committing
    }

    public struct Selection {
        public let tabID: UUID
        public var annotation: PDFAnnotation
    }

    public struct ActiveSession {
        public let id = UUID()
        public let tabID: UUID
        public let sourcePage: PDFPage
        public var page: PDFPage
        public let annotation: PDFAnnotation?
        public var draft: ImageObjectDraft
        public let initial: ImageObjectDraft?
        public let displayBox: PDFDisplayBox
    }

    public private(set) var phase: Phase = .idle
    public private(set) var selection: Selection?
    public private(set) var activeSession: ActiveSession?

    public init() {}

    public func selectedAnnotation(in tabID: UUID, document: PDFDocument?) -> PDFAnnotation? {
        guard let selection, selection.tabID == tabID,
              let page = selection.annotation.page,
              let document, page.document === document else {
            return nil
        }
        return selection.annotation
    }

    public func clearSelection() {
        selection = nil
        if activeSession == nil, phase == .placed {
            phase = .idle
        }
    }

    public func select(_ annotation: PDFAnnotation?, in tabID: UUID) {
        guard let annotation, annotation.page?.document != nil,
              PDFImageStampStore.isPreviewPlusPlusImage(annotation) else {
            if selection?.tabID == tabID {
                clearSelection()
            }
            return
        }
        selection = Selection(tabID: tabID, annotation: annotation)
        if activeSession == nil {
            phase = .placed
        }
    }

    /// Pastes one or more image payloads onto the target page, committing all of them in one undo step.
    @discardableResult
    public func paste(
        payloads: [ImagePastePayload],
        tabID: UUID,
        document: PDFDocument,
        pageIndex: Int,
        centerInPage: CGPoint,
        displayBox: PDFDisplayBox = .cropBox,
        undoManager: UndoManager,
        onChange: @escaping () -> Void
    ) -> [PDFAnnotation] {
        guard !payloads.isEmpty,
              phase != .committing,
              !document.isEncrypted, !document.isLocked, document.allowsCommenting,
              (0..<document.pageCount).contains(pageIndex),
              let page = document.page(at: pageIndex) else {
            return []
        }

        let pageBounds = page.bounds(for: displayBox)
        let uprightRotation = Double(((page.rotation % 360) + 360) % 360)

        undoManager.beginUndoGrouping()
        var created: [PDFAnnotation] = []
        for (idx, payload) in payloads.enumerated() {
            let source = ImageObjectSource(payload: payload)
            let initialSize = ImageObjectDraft.initialDisplaySize(
                for: payload.pointSize,
                pageBounds: pageBounds,
                pageRotation: page.rotation
            )
            let offset = CGFloat(idx) * 18.0
            let viewerDelta = CGPoint(x: offset, y: -offset)
            let pageDelta = Self.viewerDeltaToPageDelta(viewerDelta, pageRotation: page.rotation)
            var draft = ImageObjectDraft(
                image: source,
                cropRect: CGRect(x: 0, y: 0, width: 1, height: 1),
                rotation: uprightRotation,
                size: initialSize,
                center: CGPoint(x: centerInPage.x + pageDelta.x, y: centerInPage.y + pageDelta.y),
                pageIndex: pageIndex
            )
            draft.clamp(to: pageBounds)

            let compiled = PDFImageStampStore.compileAnnotation(for: draft, matching: page)
            perform(
                current: nil,
                next: compiled,
                on: page,
                in: document,
                undoManager: undoManager,
                action: payloads.count > 1 ? "Paste Images" : "Paste Image",
                tabID: tabID,
                onChange: onChange
            )
            created.append(compiled)
        }
        undoManager.endUndoGrouping()

        if let last = created.last {
            select(last, in: tabID)
        }
        return created
    }

    @discardableResult
    public func beginTransform(
        _ kind: TransformKind,
        annotation: PDFAnnotation,
        tabID: UUID,
        document: PDFDocument,
        displayBox: PDFDisplayBox = .cropBox
    ) -> Bool {
        guard phase != .committing, activeSession == nil,
              !document.isEncrypted, !document.isLocked, document.allowsCommenting,
              let page = annotation.page, page.document === document else {
            return false
        }
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound,
              let draft = PDFImageStampStore.draft(from: annotation, on: page, pageIndex: pageIndex) else {
            return false
        }
        select(annotation, in: tabID)
        activeSession = ActiveSession(
            tabID: tabID,
            sourcePage: page,
            page: page,
            annotation: annotation,
            draft: draft,
            initial: draft,
            displayBox: displayBox
        )
        phase = .transforming(kind)
        return true
    }

    @discardableResult
    public func beginCrop(
        annotation: PDFAnnotation,
        tabID: UUID,
        document: PDFDocument,
        displayBox: PDFDisplayBox = .cropBox
    ) -> Bool {
        guard phase != .committing, activeSession == nil,
              !document.isEncrypted, !document.isLocked, document.allowsCommenting,
              let page = annotation.page, page.document === document else {
            return false
        }
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound,
              let draft = PDFImageStampStore.draft(from: annotation, on: page, pageIndex: pageIndex) else {
            return false
        }
        select(annotation, in: tabID)
        activeSession = ActiveSession(
            tabID: tabID,
            sourcePage: page,
            page: page,
            annotation: annotation,
            draft: draft,
            initial: draft,
            displayBox: displayBox
        )
        phase = .cropping
        return true
    }

    public func updateDraft(on targetPage: PDFPage? = nil, _ mutate: (inout ImageObjectDraft) -> Void) {
        guard var session = activeSession else { return }
        if let targetPage {
            session.page = targetPage
        }
        mutate(&session.draft)
        session.draft.clamp(to: session.page.bounds(for: session.displayBox))
        activeSession = session
    }

    public func cancel() {
        activeSession = nil
        phase = selection == nil ? .idle : .placed
    }

    @discardableResult
    public func commit(
        document: PDFDocument,
        undoManager: UndoManager,
        actionName: String? = nil,
        onChange: @escaping () -> Void
    ) -> PDFAnnotation? {
        guard let session = activeSession else { return nil }
        let currentPhase = phase
        phase = .committing
        activeSession = nil
        defer { phase = selection == nil ? .idle : .placed }

        guard session.page.document === document, session.sourcePage.document === document else { return nil }
        if let existing = session.annotation, existing.page !== session.sourcePage { return nil }

        var finalDraft = session.draft
        finalDraft.clamp(to: session.page.bounds(for: session.displayBox))

        if finalDraft == session.initial && session.page === session.sourcePage {
            return session.annotation
        }

        let resolvedName: String = actionName ?? {
            switch currentPhase {
            case .cropping: return "Crop Image"
            case .transforming(.move): return "Move Image"
            case .transforming(.resize): return "Resize Image"
            case .transforming(.rotate): return "Rotate Image"
            default: return "Edit Image"
            }
        }()

        let compiled = PDFImageStampStore.compileAnnotation(for: finalDraft, matching: session.page)
        perform(
            current: session.annotation,
            from: session.sourcePage,
            next: compiled,
            on: session.page,
            in: document,
            undoManager: undoManager,
            action: resolvedName,
            tabID: session.tabID,
            onChange: onChange
        )
        select(compiled, in: session.tabID)
        return compiled
    }

    public func applyImmediateChange(
        to annotation: PDFAnnotation,
        tabID: UUID,
        document: PDFDocument,
        displayBox: PDFDisplayBox = .cropBox,
        actionName: String,
        undoManager: UndoManager,
        onChange: @escaping () -> Void,
        mutate: (inout ImageObjectDraft, CGRect) -> Void
    ) {
        guard phase != .committing, activeSession == nil,
              !document.isEncrypted, !document.isLocked, document.allowsCommenting,
              let page = annotation.page, page.document === document else {
            return
        }
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound,
              let initial = PDFImageStampStore.draft(from: annotation, on: page, pageIndex: pageIndex) else {
            return
        }
        let pageBounds = page.bounds(for: displayBox)
        var draft = initial
        mutate(&draft, pageBounds)
        draft.clamp(to: pageBounds)
        guard draft != initial else { return }

        let compiled = PDFImageStampStore.compileAnnotation(for: draft, matching: page)
        perform(
            current: annotation,
            next: compiled,
            on: page,
            in: document,
            undoManager: undoManager,
            action: actionName,
            tabID: tabID,
            onChange: onChange
        )
        select(compiled, in: tabID)
    }

    public func delete(
        _ annotation: PDFAnnotation,
        tabID: UUID,
        document: PDFDocument,
        undoManager: UndoManager,
        onChange: @escaping () -> Void
    ) {
        guard !document.isEncrypted, !document.isLocked, document.allowsCommenting,
              let page = annotation.page, page.document === document else {
            return
        }
        if activeSession?.annotation === annotation {
            cancel()
        }
        perform(
            current: annotation,
            next: nil,
            on: page,
            in: document,
            undoManager: undoManager,
            action: "Delete Image",
            tabID: tabID,
            onChange: onChange
        )
        if selection?.annotation === annotation {
            clearSelection()
        }
    }

    public static func viewerDeltaToPageDelta(_ delta: CGPoint, pageRotation: Int) -> CGPoint {
        let r = ((pageRotation % 360) + 360) % 360
        switch r {
        case 90: return CGPoint(x: -delta.y, y: delta.x)
        case 180: return CGPoint(x: -delta.x, y: -delta.y)
        case 270: return CGPoint(x: delta.y, y: -delta.x)
        default: return delta
        }
    }

    // MARK: - Shared UndoAction Helper

    private func perform(
        current: PDFAnnotation?,
        from sourcePage: PDFPage? = nil,
        next: PDFAnnotation?,
        on page: PDFPage,
        in document: PDFDocument,
        undoManager: UndoManager,
        action: String,
        tabID: UUID,
        onChange: @escaping () -> Void
    ) {
        let removePage = sourcePage ?? page
        guard page.document === document, removePage.document === document else { return }
        if let current, current.page !== removePage { return }

        if let current {
            removePage.removeAnnotation(current)
        }
        if let next {
            page.addAnnotation(next)
        }
        if selection?.tabID == tabID {
            if let next {
                selection = Selection(tabID: tabID, annotation: next)
                if activeSession == nil { phase = .placed }
            } else if selection?.annotation === current {
                selection = nil
                if activeSession == nil { phase = .idle }
            }
        }

        let ownsGroup = undoManager.groupingLevel == 0 && !undoManager.isUndoing && !undoManager.isRedoing
        if ownsGroup { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { [weak undoManager, weak document] controller in
            guard let undoManager, let document else { return }
            MainActor.assumeIsolated {
                controller.perform(
                    current: next,
                    from: page,
                    next: current,
                    on: removePage,
                    in: document,
                    undoManager: undoManager,
                    action: action,
                    tabID: tabID,
                    onChange: onChange
                )
            }
        }
        undoManager.setActionName(action)
        if ownsGroup { undoManager.endUndoGrouping() }
        onChange()
    }
}
