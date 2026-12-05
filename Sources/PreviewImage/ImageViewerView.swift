import AppKit
import PreviewCore
import SwiftUI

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

/// Minimal soothing image viewer supporting fit/zoom and 90-degree rotation.
public struct ImageViewerView: View {
    public let url: URL
    @Binding public var zoomScale: Double
    @Binding public var rotationDegrees: Double

    @State private var loadedImage: NSImage?
    @State private var metadata: ImageMetadata?

    private let loader = ImageDocumentLoader()

    public init(url: URL, zoomScale: Binding<Double>, rotationDegrees: Binding<Double>) {
        self.url = url
        self._zoomScale = zoomScale
        self._rotationDegrees = rotationDegrees
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            if let image = loadedImage {
                GeometryReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .rotationEffect(.degrees(rotationDegrees))
                            .frame(
                                width: max(100, (proxy.size.width - 48) * zoomScale),
                                height: max(100, (proxy.size.height - 48) * zoomScale)
                            )
                            .frame(
                                minWidth: proxy.size.width,
                                minHeight: proxy.size.height
                            )
                    }
                }
            } else {
                ContentUnavailableView(
                    "Unable to Open Image",
                    systemImage: "photo",
                    description: Text(url.lastPathComponent)
                )
            }

            if let metadata {
                Text("\(metadata.pixelWidth) × \(metadata.pixelHeight) px • \(ByteCountFormatter.string(fromByteCount: metadata.fileSizeBytes, countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(14)
            }
        }
        .task(id: url) {
            if let result = loader.loadImage(at: url) {
                loadedImage = result.0
                metadata = result.1
            } else {
                loadedImage = nil
                metadata = nil
            }
        }
    }
}
