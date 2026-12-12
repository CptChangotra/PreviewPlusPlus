import AppKit

public struct ImageMetadata: Sendable, Equatable {
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let fileSizeBytes: Int64

    public init(pixelWidth: Int, pixelHeight: Int, fileSizeBytes: Int64) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSizeBytes = fileSizeBytes
    }
}

public struct ImageDocumentLoader: Sendable {
    public init() {}

    public func loadImage(at url: URL) -> (NSImage, ImageMetadata)? {
        guard let image = NSImage(contentsOf: url) else { return nil }
        let rep = image.representations.first
        let width = rep?.pixelsWide ?? Int(image.size.width)
        let height = rep?.pixelsHigh ?? Int(image.size.height)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return (image, ImageMetadata(pixelWidth: width, pixelHeight: height, fileSizeBytes: bytes))
    }
}
