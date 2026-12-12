import AppKit
import SwiftUI
import VisionKit

struct SelectableImageView: NSViewRepresentable {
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
