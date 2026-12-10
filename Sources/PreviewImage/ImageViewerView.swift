import AppKit
import PreviewCore
import SwiftUI
import VisionKit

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
    @State private var recognizedLines: [RecognizedTextLine] = []

    public var searchQuery: String
    public var searchOptions: DocumentFindOptions
    public var selectedMatch: Int
    public var onSearchMatchCount: ((Int) -> Void)?

    private var searchMatches: [CGRect] {
        guard let pattern = try? DocumentSearchPattern(searchQuery, options: searchOptions) else { return [] }
        let text = recognizedLines.map(\.text).joined(separator: "\n")
        return pattern.ranges(in: text).compactMap { DocumentTextRecognition.bounds(for: $0, in: recognizedLines) }
    }


    private let loader = ImageDocumentLoader()

    public init(
        url: URL,
        zoomScale: Binding<Double>,
        zoomMode: Binding<TabZoomMode> = .constant(.fitPage),
        rotationDegrees: Binding<Double>,
        searchQuery: String = "",
        searchOptions: DocumentFindOptions = DocumentFindOptions(),
        selectedMatch: Int = 0,
        onSearchMatchCount: ((Int) -> Void)? = nil
    ) {
        self.url = url
        self._zoomScale = zoomScale
        self._zoomMode = zoomMode
        self._rotationDegrees = rotationDegrees
        self.searchQuery = searchQuery
        self.searchOptions = searchOptions
        self.selectedMatch = selectedMatch
        self.onSearchMatchCount = onSearchMatchCount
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
                        let rotated = abs(Int(rotationDegrees.rounded())) % 180 == 90
                        SelectableImageView(image: image)
                            .overlay {
                                GeometryReader { imageGeometry in
                                    let size = imageGeometry.size
                                    ForEach(Array(searchMatches.enumerated()), id: \.offset) { index, rect in
                                        Rectangle()
                                            .fill((index == selectedMatch ? Color.orange : Color.yellow).opacity(0.35))
                                            .frame(width: rect.width * size.width, height: rect.height * size.height)
                                            .position(x: rect.midX * size.width, y: (1 - rect.midY) * size.height)
                                    }
                                }
                                .allowsHitTesting(false)
                            }
                            .frame(width: rotated ? displayHeight : displayWidth, height: rotated ? displayWidth : displayHeight)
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
        .onChange(of: searchMatches, initial: true) { _, matches in onSearchMatchCount?(matches.count) }
        .task(id: url) {
            if let result = loader.loadImage(at: url) {
                loadedImage = result.0
                metadata = result.1
                let worker = Task.detached(priority: .utility) { (try? DocumentTextRecognition.imageLines(at: url)) ?? [] }
                let lines = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                if !Task.isCancelled { recognizedLines = lines }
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


private struct SelectableImageView: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleAxesIndependently
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        guard view.image !== image else { return }
        view.image = image
        context.coordinator.task?.cancel()
        view.subviews.forEach { $0.removeFromSuperview() }
        let overlay = ImageAnalysisOverlayView(frame: view.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.trackingImageView = view
        view.addSubview(overlay)
        context.coordinator.task = Task { [weak overlay] in
            let analysis = try? await ImageAnalyzer().analyze(image, orientation: .up, configuration: .init([.text]))
            guard !Task.isCancelled, let overlay else { return }
            overlay.analysis = analysis
            overlay.preferredInteractionTypes = .textSelection
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var task: Task<Void, Never>?
        deinit { task?.cancel() }
    }

    static func dismantleNSView(_ nsView: NSImageView, coordinator: Coordinator) {
        coordinator.task?.cancel()
    }
}
