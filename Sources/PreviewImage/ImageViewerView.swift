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

/// Native image viewer supporting live auto-fit on resize (`fitWidth` / `fitPage`), pinch/manual custom zoom, and 90-degree rotation.
public struct ImageViewerView: View {
    public let url: URL
    @Binding public var zoomScale: Double
    @Binding public var zoomMode: TabZoomMode
    @Binding public var rotationDegrees: Double

    @State private var loadedImage: NSImage?
    @State private var metadata: ImageMetadata?
    @State private var pinchBaseScale: Double?

    private let loader = ImageDocumentLoader()

    public init(
        url: URL,
        zoomScale: Binding<Double>,
        zoomMode: Binding<TabZoomMode> = .constant(.fitPage),
        rotationDegrees: Binding<Double>
    ) {
        self.url = url
        self._zoomScale = zoomScale
        self._zoomMode = zoomMode
        self._rotationDegrees = rotationDegrees
    }

    private func effectiveNaturalSize(for image: NSImage) -> CGSize {
        let base = image.size.width > 1 && image.size.height > 1
            ? image.size
            : CGSize(width: max(1, metadata?.pixelWidth ?? 400), height: max(1, metadata?.pixelHeight ?? 400))
        let isQuarterTurn = abs(Int(rotationDegrees.rounded())) % 180 == 90
        return isQuarterTurn ? CGSize(width: base.height, height: base.width) : base
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
                .ignoresSafeArea()

            if let image = loadedImage {
                GeometryReader { proxy in
                    let natural = effectiveNaturalSize(for: image)
                    let resolvedScale = resolvedScale(for: proxy.size, imageSize: natural)
                    let displayWidth = max(40, natural.width * resolvedScale)
                    let displayHeight = max(40, natural.height * resolvedScale)

                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .rotationEffect(.degrees(rotationDegrees))
                            .frame(width: displayWidth, height: displayHeight)
                            .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                    }
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                let base = pinchBaseScale ?? resolvedScale
                                if pinchBaseScale == nil { pinchBaseScale = base }
                                let next = AutoFitCalculator.clampScale(base * value.magnification)
                                zoomMode = .custom
                                zoomScale = next
                            }
                            .onEnded { _ in
                                pinchBaseScale = nil
                            }
                    )
                    .onAppear {
                        syncFitScaleIfNeeded(viewport: proxy.size, imageSize: natural)
                    }
                    .onChange(of: proxy.size) { _, newSize in
                        syncFitScaleIfNeeded(viewport: newSize, imageSize: natural)
                    }
                    .onChange(of: zoomMode) { _, _ in
                        syncFitScaleIfNeeded(viewport: proxy.size, imageSize: natural)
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
                    .glassEffect(.regular, in: Capsule())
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

    private func resolvedScale(for viewport: CGSize, imageSize: CGSize) -> Double {
        AutoFitCalculator.targetScale(
            for: zoomMode,
            customScale: zoomScale,
            viewportSize: viewport,
            pageSize: imageSize
        ) ?? AutoFitCalculator.clampScale(zoomScale)
    }

    private func syncFitScaleIfNeeded(viewport: CGSize, imageSize: CGSize) {
        guard zoomMode.isFitMode,
              let target = AutoFitCalculator.targetScale(
                  for: zoomMode,
                  customScale: zoomScale,
                  viewportSize: viewport,
                  pageSize: imageSize
              ),
              AutoFitCalculator.shouldUpdateScale(current: zoomScale, target: target) else {
            return
        }
        DispatchQueue.main.async {
            zoomScale = target
        }
    }
}
