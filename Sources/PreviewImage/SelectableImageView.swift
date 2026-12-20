import AppKit
import SwiftUI
import VisionKit

/// The picture on screen, which can be found again by its file so that the keyboard can scroll it.
public final class DocumentImageView: NSImageView {
    var url: URL?

    /// The recognized text selected in the picture.
    public var selectedText: String? {
        subviews.lazy.compactMap { $0 as? ImageAnalysisOverlayView }.first?.selectedText
    }

    public static func find(_ url: URL, in view: NSView) -> DocumentImageView? {
        guard !view.isHidden else { return nil }
        if let image = view as? DocumentImageView, image.url == url { return image }
        for child in view.subviews { if let found = find(url, in: child) { return found } }
        return nil
    }
}

struct SelectableImageView: NSViewRepresentable {
    let url: URL
    let image: NSImage

    func makeNSView(context: Context) -> DocumentImageView {
        let view = DocumentImageView()
        view.imageScaling = .scaleAxesIndependently
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            view.setContentCompressionResistancePriority(.init(1), for: axis)
            view.setContentHuggingPriority(.init(1), for: axis)
        }
        return view
    }

    func updateNSView(_ view: DocumentImageView, context: Context) {
        view.url = url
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

    /// An image view insists on its image's own size, which would crop a photo scaled to fit.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DocumentImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: image.size)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var task: Task<Void, Never>?
        deinit { task?.cancel() }
    }

    static func dismantleNSView(_ nsView: DocumentImageView, coordinator: Coordinator) {
        coordinator.task?.cancel()
    }
}
