import AppKit
import PreviewCore
import SwiftUI

/// Native image viewer supporting live auto-fit on resize (`fitWidth` / `fitPage`), pinch/manual custom zoom, and 90-degree rotation.
public struct ImageViewerView: View {
    public let url: URL
    @Binding public var zoomScale: Double
    @Binding public var zoomMode: TabZoomMode
    @Binding public var rotationDegrees: Double

    @Environment(\.documentTopInset) private var topInset
    @State private var loadedImage: NSImage?
    @State private var metadata: ImageMetadata?
    @State private var pinchBaseScale: Double?
    @State private var recognition: (url: URL, lines: [RecognizedTextLine])?

    public var searchQuery: String
    public var searchOptions: DocumentFindOptions
    public var selectedMatch: Int
    public var onSearchMatchCount: ((Int) -> Void)?

    private var searchMatches: [CGRect] {
        guard let pattern = try? DocumentSearchPattern(searchQuery, options: searchOptions) else { return [] }
        guard let recognition, recognition.url == url else { return [] }
        let recognizedLines = recognition.lines
        let text = recognizedLines.map(\.text).joined(separator: "\n")
        return pattern.ranges(in: text).compactMap { DocumentTextRecognition.bounds(for: $0, in: recognizedLines) }
    }


    private let loader = ImageDocumentLoader()

    @Environment(\.isPictureInPicture) private var isPictureInPicture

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
        let matches = searchMatches
        return ZStack(alignment: .bottomTrailing) {
            Color.clear
                .ignoresSafeArea()

            if let image = loadedImage {
                GeometryReader { proxy in
                    let viewport = CGSize(width: proxy.size.width, height: max(1, proxy.size.height - topInset))
                    let natural = effectiveNaturalSize(for: image)
                    let resolvedScale = resolvedScale(for: viewport, imageSize: natural)
                    let displayWidth = max(40, natural.width * resolvedScale)
                    let displayHeight = max(40, natural.height * resolvedScale)

                    ScrollView([.horizontal, .vertical]) {
                        let rotated = abs(Int(rotationDegrees.rounded())) % 180 == 90
                        SelectableImageView(url: url, image: image)
                            .overlay {
                                GeometryReader { imageGeometry in
                                    let size = imageGeometry.size
                                    ForEach(matches.indices, id: \.self) { index in
                                        let rect = matches[index]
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
                            .frame(minWidth: viewport.width, minHeight: viewport.height)
                            .padding(.top, topInset)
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
                        syncFitScaleIfNeeded(viewport: viewport, imageSize: natural)
                    }
                    .onChange(of: viewport) { _, newSize in
                        syncFitScaleIfNeeded(viewport: newSize, imageSize: natural)
                    }
                    .onChange(of: zoomMode) { _, _ in
                        syncFitScaleIfNeeded(viewport: viewport, imageSize: natural)
                    }
                }
            } else {
                ContentUnavailableView(
                    "Unable to Open Image",
                    systemImage: "photo",
                    description: Text(url.lastPathComponent)
                )
            }

            if let metadata, !isPictureInPicture {
                Text("\(metadata.pixelWidth) × \(metadata.pixelHeight) px • \(ByteCountFormatter.string(fromByteCount: metadata.fileSizeBytes, countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.regular, in: Capsule())
                    .padding(14)
            }
        }
        .onChange(of: matches, initial: true) { _, matches in onSearchMatchCount?(matches.count) }
        .task(id: url) {
            if recognition?.url != url { recognition = nil }
            if let result = loader.loadImage(at: url) {
                loadedImage = result.0
                metadata = result.1
            } else {
                loadedImage = nil
                metadata = nil
            }
        }
        .task(id: searchQuery.isEmpty ? nil : url) {
            guard !searchQuery.isEmpty, recognition?.url != url else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            let source = url
            let worker = Task.detached(priority: .utility) { (try? DocumentTextRecognition.imageLines(at: source)) ?? [] }
            let lines = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            if !Task.isCancelled { recognition = (source, lines) }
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
