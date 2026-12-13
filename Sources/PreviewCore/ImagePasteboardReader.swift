import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImagePasteFormat: String, Codable, Sendable, Equatable {
    case png
    case jpeg

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        }
    }

    public var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        }
    }
}

public struct ImagePastePayload: @unchecked Sendable, Equatable {
    /// Encoded image bytes (original JPEG/PNG bytes when available, or PNG converted from TIFF/HEIC/GIF/WebP).
    public let data: Data
    public let format: ImagePasteFormat
    /// Original file extension when copied as a JPEG file (e.g. "jpeg" vs "jpg"), otherwise `format.fileExtension`.
    public let preferredExtension: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    /// Point size derived from DPI/scale metadata (72 DPI => 1 px = 1 pt; 144 DPI => 2 px = 1 pt).
    public let pointSize: CGSize
    public let dpiX: Double
    public let dpiY: Double
    public let cgImage: CGImage
    public let sourceURL: URL?

    public static func == (lhs: ImagePastePayload, rhs: ImagePastePayload) -> Bool {
        lhs.data == rhs.data
            && lhs.format == rhs.format
            && lhs.preferredExtension == rhs.preferredExtension
            && lhs.pixelWidth == rhs.pixelWidth
            && lhs.pixelHeight == rhs.pixelHeight
            && lhs.pointSize == rhs.pointSize
            && lhs.sourceURL == rhs.sourceURL
    }
}

public enum ImagePasteError: LocalizedError, Equatable, Sendable {
    case undecodableImage(String?)
    case unsupportedVectorOrAnimated

    public var errorDescription: String? {
        switch self {
        case .undecodableImage(let name):
            if let name {
                return "Could not decode image “\(name)”."
            }
            return "The clipboard image data could not be decoded."
        case .unsupportedVectorOrAnimated:
            return "Vector or animated clipboard formats are not supported for image paste."
        }
    }
}

public enum ImagePasteReadResult: Equatable, @unchecked Sendable {
    /// Supported image payload(s) ready to paste.
    case images([ImagePastePayload])
    /// Clipboard has text alongside image, text only, PDF/SVG, or non-image content -> fall through to default paste.
    case fallthroughToDefault
    /// Clipboard claimed to contain image bytes or an image file URL that could not be decoded.
    case error(ImagePasteError)
}

public enum ImagePasteFocusContext: Sendable, Equatable {
    case markdownEditor
    case pdfCanvas(isEditingTextBox: Bool, isReadOnly: Bool)
    case other
}

public enum ImagePasteRoute: Sendable, Equatable {
    case markdownImagePaste
    case pdfImagePaste
    case defaultPaste
    case disabled(reason: String?)
}

public enum ImagePasteboardReader {
    public static let webPType = NSPasteboard.PasteboardType("org.webmproject.webp")
    public static let heicType = NSPasteboard.PasteboardType("public.heic")
    public static let heifType = NSPasteboard.PasteboardType("public.heif")
    public static let jpegType = NSPasteboard.PasteboardType("public.jpeg")
    public static let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")
    public static let svgType = NSPasteboard.PasteboardType("public.svg-image")

    public static let supportedBitmapPasteboardTypes: [NSPasteboard.PasteboardType] = [
        .png,
        jpegType,
        heicType,
        heifType,
        gifType,
        webPType,
        .tiff
    ]

    private static let excludedExtensions: Set<String> = ["pdf", "svg", "svgz", "eps", "ai"]

    public static func route(for pasteboard: NSPasteboard, focus: ImagePasteFocusContext) -> ImagePasteRoute {
        switch focus {
        case .markdownEditor:
            if hasSupportedImagePaste(on: pasteboard, allowWithPlainText: false) {
                return .markdownImagePaste
            }
            return .defaultPaste

        case .pdfCanvas(let isEditingTextBox, let isReadOnly):
            if isEditingTextBox {
                return .defaultPaste
            }
            guard hasSupportedImagePaste(on: pasteboard, allowWithPlainText: false) else {
                return .disabled(reason: nil)
            }
            if isReadOnly {
                return .disabled(reason: "This PDF does not allow editing.")
            }
            return .pdfImagePaste

        case .other:
            return .disabled(reason: nil)
        }
    }

    public static func hasSupportedImagePaste(on pasteboard: NSPasteboard, allowWithPlainText: Bool = false) -> Bool {
        let urls = fileURLs(on: pasteboard)
        if !urls.isEmpty {
            let imageURLs = urls.filter { isSupportedImageFileURL($0) }
            return !imageURLs.isEmpty && imageURLs.count == urls.count
        }

        // Vector/PDF on pasteboard without file URLs falls through to default paste.
        if pasteboard.availableType(from: [.pdf, svgType]) != nil
            && pasteboard.availableType(from: supportedBitmapPasteboardTypes) == nil {
            return false
        }

        if !allowWithPlainText && hasTextPayload(on: pasteboard) {
            return false
        }

        return pasteboard.availableType(from: supportedBitmapPasteboardTypes) != nil
    }

    public static func read(from pasteboard: NSPasteboard, allowWithPlainText: Bool = false) -> ImagePasteReadResult {
        let urls = fileURLs(on: pasteboard)
        if !urls.isEmpty {
            let imageURLs = urls.filter { isSupportedImageFileURL($0) }
            guard !imageURLs.isEmpty, imageURLs.count == urls.count else {
                return .fallthroughToDefault
            }
            var payloads: [ImagePastePayload] = []
            for url in imageURLs {
                do {
                    payloads.append(try decodeFile(at: url))
                } catch let error as ImagePasteError {
                    return .error(error)
                } catch {
                    return .error(.undecodableImage(url.lastPathComponent))
                }
            }
            return payloads.isEmpty ? .fallthroughToDefault : .images(payloads)
        }

        if !allowWithPlainText && hasTextPayload(on: pasteboard) {
            return .fallthroughToDefault
        }

        // Read in fidelity order: PNG -> JPEG -> HEIC -> HEIF -> GIF -> WebP -> TIFF
        for pbType in supportedBitmapPasteboardTypes {
            guard pasteboard.availableType(from: [pbType]) != nil,
                  let rawData = pasteboard.data(forType: pbType) else {
                continue
            }
            let expectedType = UTType(pbType.rawValue)
            do {
                let payload = try decodeData(rawData, sourceType: expectedType, sourceURL: nil)
                return .images([payload])
            } catch let error as ImagePasteError {
                return .error(error)
            } catch {
                return .error(.undecodableImage(nil))
            }
        }

        return .fallthroughToDefault
    }

    public static func isSupportedImageFileURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty, !excludedExtensions.contains(ext) else { return false }
        guard let utType = UTType(filenameExtension: ext) else { return false }
        if utType.conforms(to: .pdf) || utType.conforms(to: .svg) {
            return false
        }
        return utType.conforms(to: .image)
    }

    public static func decodeFile(at url: URL) throws -> ImagePastePayload {
        let data = try Data(contentsOf: url)
        let extType = UTType(filenameExtension: url.pathExtension.lowercased())
        return try decodeData(data, sourceType: extType, sourceURL: url)
    }

    public static func decodeData(
        _ data: Data,
        sourceType: UTType? = nil,
        sourceURL: URL? = nil
    ) throws -> ImagePastePayload {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw ImagePasteError.undecodableImage(sourceURL?.lastPathComponent)
        }

        let detectedIdentifier = (CGImageSourceGetType(source) as String?) ?? sourceType?.identifier
        let detectedType = detectedIdentifier.flatMap(UTType.init)

        if let detectedType, detectedType.conforms(to: .pdf) || detectedType.conforms(to: .svg) {
            throw ImagePasteError.unsupportedVectorOrAnimated
        }

        // Reject unsupported types unless ImageIO can decode index 0.
        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        guard let rawCG = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImagePasteError.undecodableImage(sourceURL?.lastPathComponent)
        }

        let orientationRaw = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let (dpiX, dpiY) = resolvedDPI(from: props)

        let isJPEG = detectedType?.conforms(to: .jpeg) == true
        let isPNG = detectedType?.conforms(to: .png) == true

        let outputData: Data
        let outputFormat: ImagePasteFormat
        let preferredExt: String
        let finalCG: CGImage

        if isJPEG {
            // Preserve exact original JPEG bytes (never lossy-to-lossy re-encode).
            outputData = data
            outputFormat = .jpeg
            let rawExt = sourceURL?.pathExtension.lowercased() ?? ""
            preferredExt = (rawExt == "jpeg" || rawExt == "jpg") ? rawExt : "jpg"
            finalCG = applyEXIFOrientationIfNeeded(rawCG, orientation: orientationRaw)
        } else if isPNG {
            // Preserve exact original PNG bytes.
            outputData = data
            outputFormat = .png
            preferredExt = "png"
            finalCG = applyEXIFOrientationIfNeeded(rawCG, orientation: orientationRaw)
        } else {
            // Convert TIFF, HEIC, GIF (first frame), WebP, etc. to lossless PNG, preserving DPI & color profile.
            finalCG = applyEXIFOrientationIfNeeded(rawCG, orientation: orientationRaw)
            outputData = try encodePNG(finalCG, dpiX: dpiX, dpiY: dpiY)
            outputFormat = .png
            preferredExt = "png"
        }

        let pxW = finalCG.width
        let pxH = finalCG.height
        let ptW = CGFloat(pxW) * 72.0 / CGFloat(dpiX)
        let ptH = CGFloat(pxH) * 72.0 / CGFloat(dpiY)

        return ImagePastePayload(
            data: outputData,
            format: outputFormat,
            preferredExtension: preferredExt,
            pixelWidth: pxW,
            pixelHeight: pxH,
            pointSize: CGSize(width: ptW, height: ptH),
            dpiX: dpiX,
            dpiY: dpiY,
            cgImage: finalCG,
            sourceURL: sourceURL
        )
    }

    private static func hasTextPayload(on pasteboard: NSPasteboard) -> Bool {
        let textTypes: [NSPasteboard.PasteboardType] = [
            .string,
            .rtf,
            .rtfd,
            .html
        ]
        for type in textTypes {
            if pasteboard.availableType(from: [type]) != nil {
                if type == .string, let str = pasteboard.string(forType: .string), str.isEmpty {
                    continue
                }
                return true
            }
        }
        return false
    }

    private static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    private static func resolvedDPI(from props: [CFString: Any]) -> (Double, Double) {
        let rawX = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
        let rawY = (props[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? 0
        let dpiX = rawX > 1 ? rawX : 72.0
        let dpiY = rawY > 1 ? rawY : dpiX
        return (dpiX, dpiY)
    }

    private static func applyEXIFOrientationIfNeeded(_ image: CGImage, orientation: UInt32) -> CGImage {
        guard orientation != 1, (2...8).contains(orientation) else { return image }
        let w = image.width
        let h = image.height
        let swap = orientation >= 5
        let outW = swap ? h : w
        let outH = swap ? w : h
        let baseCS = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let cs = baseCS.numberOfComponents == 1 ? CGColorSpaceCreateDeviceRGB() : baseCS
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return image
        }
        let transform = exifTransform(orientation: orientation, width: CGFloat(w), height: CGFloat(h))
        ctx.concatenate(transform)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    private static func exifTransform(orientation: UInt32, width: CGFloat, height: CGFloat) -> CGAffineTransform {
        switch orientation {
        case 2:
            return CGAffineTransform(translationX: width, y: 0).scaledBy(x: -1, y: 1)
        case 3:
            return CGAffineTransform(translationX: width, y: height).rotated(by: .pi)
        case 4:
            return CGAffineTransform(translationX: 0, y: height).scaledBy(x: 1, y: -1)
        case 5:
            return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: height, ty: width)
        case 6:
            return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        case 7:
            return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8:
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        default:
            return .identity
        }
    }

    private static func encodePNG(_ cgImage: CGImage, dpiX: Double, dpiY: Double) throws -> Data {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw ImagePasteError.undecodableImage(nil)
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpiX,
            kCGImagePropertyDPIHeight: dpiY
        ]
        CGImageDestinationAddImage(dest, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ImagePasteError.undecodableImage(nil)
        }
        return out as Data
    }
}
