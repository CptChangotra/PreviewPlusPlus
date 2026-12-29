import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns and crops a picture file, keeping its format, colours and camera details.
public enum ImageEditor {
    public enum Failure: LocalizedError {
        case unreadable

        public var errorDescription: String? { "This kind of picture can’t be changed." }
    }

    /// Whether `edit` can write the same format back. macOS reads WebP, for example, but doesn't write it, and an
    /// animation would lose all but its first picture.
    public static func keepsFormat(of data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) else { return false }
        return (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(type as String) == true
    }

    /// - Parameters:
    ///   - quarterTurns: Clockwise turns, made before the crop.
    ///   - crop: The part to keep of the turned picture, from its top left corner, as fractions of its size.
    /// - Returns: The new file, a PNG if `keepsFormat` is false.
    public static func edit(_ data: Data, quarterTurns: Int, crop: CGRect?) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure.unreadable }
        var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up

        // A camera stores a photo lying down with a note on how to hold it. Apply that first, then the user's turns.
        let picture = CIImage(cgImage: image)
        var transform = picture.orientationTransform(for: orientation)
        for _ in 0..<(((quarterTurns % 4) + 4) % 4) {
            transform = transform.concatenating(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0))
        }
        let extent = picture.extent.applying(transform)
        let kept = pixelRect(for: crop ?? CGRect(x: 0, y: 0, width: 1, height: 1), in: extent.size)
        transform = transform.concatenating(CGAffineTransform(
            translationX: -extent.minX - kept.minX,
            y: -extent.minY - (extent.height - kept.maxY)
        ))

        guard let context = context(for: image, size: kept.size) else { throw Failure.unreadable }
        context.interpolationQuality = .none // Every pixel lands exactly on another.
        context.concatenate(transform)
        context.draw(image, in: picture.extent)
        guard let result = context.makeImage() else { throw Failure.unreadable }

        properties[kCGImagePropertyOrientation] = 1
        properties[kCGImageDestinationLossyCompressionQuality] = 0.92
        for key in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight] { properties[key] = nil }
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = Int(kept.width)
            exif[kCGImagePropertyExifPixelYDimension] = Int(kept.height)
            properties[kCGImagePropertyExifDictionary] = exif
        }

        let output = NSMutableData()
        let type = keepsFormat(of: data) ? CGImageSourceGetType(source) : nil
        guard let destination = CGImageDestinationCreateWithData(output, type ?? UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.unreadable
        }
        CGImageDestinationAddImage(destination, result, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.unreadable }
        return output as Data
    }

    /// Whole pixels, at least one each way.
    static func pixelRect(for crop: CGRect, in size: CGSize) -> CGRect {
        let minX = min(max(0, (crop.minX * size.width).rounded()), size.width - 1)
        let minY = min(max(0, (crop.minY * size.height).rounded()), size.height - 1)
        let maxX = min(max(minX + 1, (crop.maxX * size.width).rounded()), size.width)
        let maxY = min(max(minY + 1, (crop.maxY * size.height).rounded()), size.height)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func context(for image: CGImage, size: CGSize) -> CGContext? {
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let alpha: CGImageAlphaInfo = isOpaque ? .noneSkipLast : .premultipliedLast
        func make(_ depth: Int, _ space: CGColorSpace?) -> CGContext? {
            guard let space else { return nil }
            return CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: depth, bytesPerRow: 0,
                space: space, bitmapInfo: alpha.rawValue | (depth == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
            )
        }
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        return make(image.bitsPerComponent > 8 ? 16 : 8, space) ?? make(8, CGColorSpace(name: CGColorSpace.sRGB))
    }
}
