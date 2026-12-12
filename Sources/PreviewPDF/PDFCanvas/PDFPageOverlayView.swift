import AppKit
import PDFKit
import PreviewCore
import VisionKit

final class PDFPageOverlayView: NSView {
    weak var pdfView: PDFView?
    weak var page: PDFPage?
    weak var coordinator: PDFCanvasView.Coordinator?

    init(pdfView: PDFView, page: PDFPage, coordinator: PDFCanvasView.Coordinator) {
        self.pdfView = pdfView
        self.page = page
        self.coordinator = coordinator
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    private var textOverlay: ImageAnalysisOverlayView?
    private var textTask: Task<Void, Never>?
    private weak var inlineTextEditor: NSView?
    private var textBoxResizeGrips: [PDFTextBoxResizeHandle: PDFTextBoxResizeGrip] = [:]

    func setInlineTextEditor(_ view: NSView?) {
        inlineTextEditor = view
        if let view, view.superview === self, let textOverlay {
            addSubview(view, positioned: .above, relativeTo: textOverlay)
        }
    }

    func resizeGrip(
        for handle: PDFTextBoxResizeHandle,
        create: () -> PDFTextBoxResizeGrip
    ) -> PDFTextBoxResizeGrip {
        if let grip = textBoxResizeGrips[handle] { return grip }
        let grip = create()
        textBoxResizeGrips[handle] = grip
        addSubview(grip)
        return grip
    }

    func hideTextBoxResizeGrips() {
        for grip in textBoxResizeGrips.values {
            grip.isHidden = true
        }
    }

    override func layout() {
        super.layout()
        if let pdfView = pdfView as? InteractivePDFView {
            pdfView.updateInlineTextGeometry(in: self)
            pdfView.positionTextBoxGrips()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            textTask?.cancel()
            textTask = nil
            textOverlay?.removeFromSuperview()
            textOverlay = nil
        } else {
            updateTextInteraction()
            if let pdfView = pdfView as? InteractivePDFView {
                pdfView.updateInlineTextGeometry(in: self)
                pdfView.focusTextBoxEditor()
                pdfView.positionTextBoxGrips()
            }
        }
    }

    func updateTextInteraction() {
        guard let page, let coordinator, window != nil else { return }
        let browsing = coordinator.parent.interactionMode == .browse
        textOverlay?.preferredInteractionTypes = browsing ? .textSelection : []
        guard browsing, textOverlay == nil, textTask == nil,
              (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        textTask = Task { [weak self] in
            guard let raster = DocumentTextRecognition.rasterize(page) else { return }
            let analyzer = ImageAnalyzer()
            let analysis = try? await analyzer.analyze(raster.image, orientation: .up, configuration: .init([.text]))
            guard !Task.isCancelled, let self, let analysis else { return }
            let overlay = ImageAnalysisOverlayView(frame: bounds)
            overlay.autoresizingMask = [.width, .height]
            overlay.analysis = analysis
            overlay.preferredInteractionTypes = coordinator.parent.interactionMode == .browse ? .textSelection : []
            if let inlineTextEditor {
                addSubview(overlay, positioned: .below, relativeTo: inlineTextEditor)
            } else {
                addSubview(overlay)
            }
            textOverlay = overlay
        }
    }

    func containsVisibleResizeGrip(at point: NSPoint) -> Bool {
        textBoxResizeGrips.values.contains { !$0.isHidden && $0.frame.contains(point) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        let hitsEditor = inlineTextEditor.map { !$0.isHidden && $0.frame.contains(local) } ?? false
        if hitsEditor || containsVisibleResizeGrip(at: local) {
            return super.hitTest(point)
        }
        if coordinator?.parent.interactionMode == .browse,
           let page, let pdfView {
            let pointInPDFView = pdfView.convert(local, from: self)
            let pointOnPage = pdfView.convert(pointInPDFView, to: page)
            if page.annotation(at: pointOnPage)?.type == "FreeText" {
                return nil
            }
        }
        guard coordinator?.parent.interactionMode == .browse, let overlay = textOverlay else { return nil }
        let overlayPoint = overlay.convert(point, from: superview)
        return overlay.hasText(at: overlayPoint) ? super.hitTest(point) : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let page, let pdfView, let coordinator else { return }
        for annotation in coordinator.parent.selectedTextBoxes where annotation.page === page {
            let frame = convert(pdfView.convert(annotation.bounds, from: page), from: pdfView)
            NSColor.controlAccentColor.setStroke()
            let outline = NSBezierPath(rect: frame)
            outline.lineWidth = 1
            outline.stroke()
        }
        for (index, match) in coordinator.cachedSearchMatches.enumerated() {
            if case .recognized(let candidate, let bounds) = match, candidate === page {
                let rect = convert(pdfView.convert(bounds, from: page), from: pdfView)
                let color = index == coordinator.lastSearchMatchIndex ? NSColor.systemOrange : NSColor.systemYellow
                color.withAlphaComponent(0.35).setFill()
                NSBezierPath(rect: rect).fill()
            }
        }
        for mark in coordinator.parent.redactions where mark.page === page {
            let rect = convert(pdfView.convert(mark.bounds, from: page), from: pdfView)
            let path = NSBezierPath(rect: rect)
            NSColor.systemRed.withAlphaComponent(0.20).setFill()
            path.fill()
            NSColor.systemRed.setStroke()
            path.lineWidth = 2
            path.stroke()
        }
    }
}
