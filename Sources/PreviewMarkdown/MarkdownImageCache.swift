import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct MarkdownImageMetadata: Equatable, Sendable {
    public let naturalSizePt: CGSize
    public let mtime: TimeInterval
    public let fileSize: Int64
    public let isAnimatedGIF: Bool

    public func fittedSize(maxColumnWidth: CGFloat, requestedWidth: CGFloat?) -> CGSize {
        let naturalW = max(1, naturalSizePt.width)
        let naturalH = max(1, naturalSizePt.height)
        let cappedMax = max(24, maxColumnWidth)
        let targetW: CGFloat
        if let requestedWidth {
            targetW = min(max(24, requestedWidth), cappedMax)
        } else {
            // Never upscale past natural size; shrink proportionally to column width if wider.
            targetW = min(naturalW, cappedMax)
        }
        let targetH = max(18, floor(targetW * (naturalH / naturalW)))
        return CGSize(width: targetW, height: targetH)
    }
}

/// Thread-safe thumbnail & metadata cache for inline Markdown images, keyed by path + mtime + size.
@MainActor
public final class MarkdownImageCache {
    public static let shared = MarkdownImageCache()

    private final class CachedImageBox: NSObject {
        let key: String
        let image: NSImage
        init(key: String, image: NSImage) {
            self.key = key
            self.image = image
        }
    }

    private struct MetadataCacheEntry {
        let mtime: TimeInterval
        let fileSize: Int64
        let metadata: MarkdownImageMetadata
    }

    private let imageCache = NSCache<NSString, CachedImageBox>()
    private var metadataByPath: [String: MetadataCacheEntry] = [:]

    public init() {
        imageCache.countLimit = 96
        imageCache.totalCostLimit = 96 * 1024 * 1024
    }

    public func invalidate(path: String) {
        let canonical = URL(fileURLWithPath: path).standardizedFileURL.path
        metadataByPath.removeValue(forKey: canonical)
    }

    public func invalidateAll() {
        metadataByPath.removeAll()
        imageCache.removeAllObjects()
    }

    public func metadata(at fileURL: URL) -> MarkdownImageMetadata? {
        let canonical = fileURL.standardizedFileURL
        guard let values = try? canonical.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true else {
            metadataByPath.removeValue(forKey: canonical.path)
            return nil
        }
        let mtime = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        let fileSize = Int64(values.fileSize ?? 0)
        if let cached = metadataByPath[canonical.path],
           abs(cached.mtime - mtime) < 0.001,
           cached.fileSize == fileSize {
            return cached.metadata
        }

        let computed = Self.readMetadata(at: canonical, mtime: mtime, fileSize: fileSize)
        if let computed {
            metadataByPath[canonical.path] = MetadataCacheEntry(mtime: mtime, fileSize: fileSize, metadata: computed)
        }
        return computed
    }

    public func loadImage(
        at fileURL: URL,
        maxPixelDimension: Int,
        respectReduceMotion: Bool
    ) async -> NSImage? {
        guard let meta = metadata(at: fileURL) else { return nil }
        let reduceMotion = respectReduceMotion && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let bucketPx = max(64, ((maxPixelDimension + 63) / 64) * 64)
        let cacheKey = "\(fileURL.standardizedFileURL.path)#\(meta.mtime)#\(meta.fileSize)#\(bucketPx)#\(reduceMotion ? 1 : 0)"

        if let box = imageCache.object(forKey: cacheKey as NSString) {
            return box.image
        }

        let targetURL = fileURL.standardizedFileURL
        let isAnimated = meta.isAnimatedGIF && !reduceMotion
        let loaded: NSImage? = await Task.detached(priority: .userInitiated) {
            Self.decodeImage(at: targetURL, maxPixelDimension: bucketPx, allowAnimatedGIF: isAnimated)
        }.value

        if let loaded {
            let approxCost = Int(loaded.size.width * loaded.size.height * 4)
            imageCache.setObject(CachedImageBox(key: cacheKey, image: loaded), forKey: cacheKey as NSString, cost: max(1, approxCost))
        }
        return loaded
    }

    /// Downsamples an image file synchronously for WKURLSchemeHandler (`MarkdownLocalImages`).
    nonisolated public static func downsampledDataForWebPreview(
        at fileURL: URL,
        maxPixelDimension: Int = 2400,
        reduceMotion: Bool
    ) -> (data: Data, mimeType: String)? {
        let ext = fileURL.pathExtension.lowercased()
        if ext == "svg", let data = try? Data(contentsOf: fileURL) {
            return (data, "image/svg+xml")
        }
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else {
            return nil
        }
        let frameCount = CGImageSourceGetCount(source)
        if ext == "gif", frameCount > 1, !reduceMotion, let raw = try? Data(contentsOf: fileURL) {
            return (raw, "image/gif")
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pw = (props?[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0
        let ph = (props?[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0
        let maxDim = max(pw, ph)

        // Small/normal files without Reduce Motion freeze can stream raw bytes directly for zero quality loss.
        if maxDim > 0 && maxDim <= CGFloat(maxPixelDimension) && !(ext == "gif" && frameCount > 1 && reduceMotion),
           let type = UTType(filenameExtension: ext),
           let mime = type.preferredMIMEType,
           let raw = try? Data(contentsOf: fileURL) {
            return (raw, mime)
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return nil
        }
        return (pngData, "image/png")
    }

    /// Reads image dimensions and mtime from file headers without full bitmap decoding.
    nonisolated public static func readNaturalDimensions(at fileURL: URL) -> (width: Int, height: Int, mtime: TimeInterval)? {
        let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true else { return nil }
        let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let fileSize = Int64(values?.fileSize ?? 0)
        guard let meta = readMetadata(at: fileURL.standardizedFileURL, mtime: mtime, fileSize: fileSize) else {
            return nil
        }
        return (Int(meta.naturalSizePt.width), Int(meta.naturalSizePt.height), mtime)
    }

    nonisolated private static func readMetadata(
        at fileURL: URL,
        mtime: TimeInterval,
        fileSize: Int64
    ) -> MarkdownImageMetadata? {
        if fileURL.pathExtension.lowercased() == "svg" {
            if let img = NSImage(contentsOf: fileURL), img.size.width > 0, img.size.height > 0 {
                return MarkdownImageMetadata(naturalSizePt: img.size, mtime: mtime, fileSize: fileSize, isAnimatedGIF: false)
            }
            return MarkdownImageMetadata(naturalSizePt: CGSize(width: 320, height: 220), mtime: mtime, fileSize: fileSize, isAnimatedGIF: false)
        }

        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return nil
        }
        var pw = (props[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0
        var ph = (props[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0
        if let orientation = props[kCGImagePropertyOrientation] as? UInt32, orientation >= 5 && orientation <= 8 {
            swap(&pw, &ph)
        }
        guard pw > 0, ph > 0 else { return nil }
        let rawDpiX = (props[kCGImagePropertyDPIWidth] as? CGFloat) ?? 72
        let rawDpiY = (props[kCGImagePropertyDPIHeight] as? CGFloat) ?? rawDpiX
        let dpiX = rawDpiX > 72 ? rawDpiX : 72
        let dpiY = rawDpiY > 72 ? rawDpiY : 72
        let pointW = pw * 72.0 / dpiX
        let pointH = ph * 72.0 / dpiY
        let isAnimatedGIF = fileURL.pathExtension.lowercased() == "gif" && CGImageSourceGetCount(source) > 1
        return MarkdownImageMetadata(
            naturalSizePt: CGSize(width: pointW, height: pointH),
            mtime: mtime,
            fileSize: fileSize,
            isAnimatedGIF: isAnimatedGIF
        )
    }

    nonisolated private static func decodeImage(
        at fileURL: URL,
        maxPixelDimension: Int,
        allowAnimatedGIF: Bool
    ) -> NSImage? {
        if fileURL.pathExtension.lowercased() == "svg" {
            return NSImage(contentsOf: fileURL)
        }
        if allowAnimatedGIF {
            return NSImage(contentsOf: fileURL)
        }
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelDimension),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
