import AppKit
import PDFKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

public enum PDFInteractionMode: String, Sendable {
    case browse
    case highlight
    case underline
    case strikeOut
    case ink
    case stickyNote
    case freeText
    case placeSignature

    public var markupSubtype: PDFAnnotationSubtype? {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strikeOut: .strikeOut
        default: nil
        }
    }

    public var displayLabel: String {
        switch self {
        case .browse: "Browse"
        case .highlight: "Highlight Armed — select text"
        case .underline: "Underline Armed — select text"
        case .strikeOut: "Strikethrough Armed — select text"
        case .ink: "Freehand Ink"
        case .stickyNote: "Sticky Note — click page"
        case .freeText: "Text Box — click page"
        case .placeSignature: "Signature — click page"
        }
    }
}

/// Native PDFKit canvas supporting Preview-style reading, ink drawing, click annotations,
/// armed text-markup selection, and direct drag-and-drop image insertion onto pages.
public struct PDFCanvasView: NSViewRepresentable {
    public let document: PDFDocument?
    @Binding public var currentPageIndex: Int
    @Binding public var zoomScale: Double
    public var displayMode: PDFDisplayMode
    public var interactionMode: PDFInteractionMode
    public var inkColor: NSColor
    public var searchQuery: String
    public var activeSearchMatchIndex: Int
    public var documentRevision: Int
    public var annotationRevision: Int
    public var zoomRevision: Int
    public var fitRevision: Int

    public var onSelectionChanged: ((PDFSelection?) -> Void)?
    public var onMarkupSelectionCompleted: ((PDFSelection, PDFAnnotationSubtype) -> Void)?
    public var onInkStrokeCompleted: (([CGPoint], Int) -> Void)?
    public var onStickyNoteRequested: ((CGPoint, Int) -> Void)?
    public var onFreeTextRequested: ((CGPoint, Int) -> Void)?
    public var onFreeTextAnnotationTapped: ((PDFAnnotation, Int) -> Void)?
    public var onSignaturePlacementRequested: ((CGPoint, Int) -> Void)?
    public var onImageDropped: ((NSImage, Int, CGRect) -> Void)?
    public var onSearchMatchCountChanged: ((Int) -> Void)?
    public var onEscapePressed: (() -> Void)?

    public init(
        document: PDFDocument?,
        currentPageIndex: Binding<Int>,
        zoomScale: Binding<Double>,
        displayMode: PDFDisplayMode = .singlePageContinuous,
        interactionMode: PDFInteractionMode = .browse,
        inkColor: NSColor = .systemBlue,
        searchQuery: String = "",
        activeSearchMatchIndex: Int = 0,
        documentRevision: Int = 0,
        annotationRevision: Int = 0,
        zoomRevision: Int = 0,
        fitRevision: Int = 0,
        onSelectionChanged: ((PDFSelection?) -> Void)? = nil,
        onMarkupSelectionCompleted: ((PDFSelection, PDFAnnotationSubtype) -> Void)? = nil,
        onInkStrokeCompleted: (([CGPoint], Int) -> Void)? = nil,
        onStickyNoteRequested: ((CGPoint, Int) -> Void)? = nil,
        onFreeTextRequested: ((CGPoint, Int) -> Void)? = nil,
        onFreeTextAnnotationTapped: ((PDFAnnotation, Int) -> Void)? = nil,
        onSignaturePlacementRequested: ((CGPoint, Int) -> Void)? = nil,
        onImageDropped: ((NSImage, Int, CGRect) -> Void)? = nil,
        onSearchMatchCountChanged: ((Int) -> Void)? = nil,
        onEscapePressed: (() -> Void)? = nil
    ) {
        self.document = document
        self._currentPageIndex = currentPageIndex
        self._zoomScale = zoomScale
        self.displayMode = displayMode
        self.interactionMode = interactionMode
        self.inkColor = inkColor
        self.searchQuery = searchQuery
        self.activeSearchMatchIndex = activeSearchMatchIndex
        self.documentRevision = documentRevision
        self.annotationRevision = annotationRevision
        self.zoomRevision = zoomRevision
        self.fitRevision = fitRevision
        self.onSelectionChanged = onSelectionChanged
        self.onMarkupSelectionCompleted = onMarkupSelectionCompleted
        self.onInkStrokeCompleted = onInkStrokeCompleted
        self.onStickyNoteRequested = onStickyNoteRequested
        self.onFreeTextRequested = onFreeTextRequested
        self.onFreeTextAnnotationTapped = onFreeTextAnnotationTapped
        self.onSignaturePlacementRequested = onSignaturePlacementRequested
        self.onImageDropped = onImageDropped
        self.onSearchMatchCountChanged = onSearchMatchCountChanged
        self.onEscapePressed = onEscapePressed
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> InteractivePDFView {
        let pdfView = InteractivePDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.13, alpha: 1.0)
            }
            return NSColor(calibratedRed: 0.94, green: 0.94, blue: 0.92, alpha: 1.0)
        }
        pdfView.delegate = context.coordinator
        pdfView.coordinator = context.coordinator

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handlePageChange(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleSelectionChange(_:)),
            name: .PDFViewSelectionChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleScaleChange(_:)),
            name: .PDFViewScaleChanged,
            object: pdfView
        )

        return pdfView
    }

    public func updateNSView(_ pdfView: InteractivePDFView, context: Context) {
        context.coordinator.parent = self
        pdfView.interactionMode = interactionMode
        pdfView.inkColor = inkColor
        if pdfView.displayMode != displayMode {
            pdfView.displayMode = displayMode
        }

        if pdfView.document !== document || context.coordinator.lastRevision != documentRevision {
            context.coordinator.lastRevision = documentRevision
            let savedPageIndex = currentPageIndex
            pdfView.document = document
            if let doc = document, savedPageIndex >= 0, savedPageIndex < doc.pageCount,
               let targetPage = doc.page(at: savedPageIndex) {
                pdfView.go(to: targetPage)
            }
        } else if let doc = document,
                  let currentPage = pdfView.currentPage,
                  doc.index(for: currentPage) != currentPageIndex,
                  currentPageIndex >= 0,
                  currentPageIndex < doc.pageCount,
                  let targetPage = doc.page(at: currentPageIndex) {
            pdfView.go(to: targetPage)
        }

        if context.coordinator.lastAnnotationRevision != annotationRevision {
            context.coordinator.lastAnnotationRevision = annotationRevision
            pdfView.setNeedsDisplay(pdfView.bounds)
            pdfView.documentView?.setNeedsDisplay(pdfView.documentView?.bounds ?? .zero)
        }

        if context.coordinator.lastFitRevision != fitRevision {
            context.coordinator.lastFitRevision = fitRevision
            pdfView.autoScales = true
            let currentScale = Double(pdfView.scaleFactor)
            DispatchQueue.main.async {
                self.zoomScale = currentScale
            }
        } else if context.coordinator.lastZoomRevision != zoomRevision, zoomScale > 0.1 {
            context.coordinator.lastZoomRevision = zoomRevision
            pdfView.autoScales = false
            pdfView.scaleFactor = CGFloat(zoomScale)
        }

        if context.coordinator.lastSearchQuery != searchQuery {
            context.coordinator.lastSearchQuery = searchQuery
            let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                context.coordinator.cachedSearchMatches = []
                pdfView.highlightedSelections = nil
                DispatchQueue.main.async {
                    self.onSearchMatchCountChanged?(0)
                }
            } else if let doc = document {
                let matches = doc.findString(trimmed, withOptions: .caseInsensitive)
                context.coordinator.cachedSearchMatches = matches
                pdfView.highlightedSelections = matches
                DispatchQueue.main.async {
                    self.onSearchMatchCountChanged?(matches.count)
                }
                if let first = matches.first {
                    pdfView.go(to: first)
                }
            }
        } else if context.coordinator.lastSearchMatchIndex != activeSearchMatchIndex {
            context.coordinator.lastSearchMatchIndex = activeSearchMatchIndex
            let matches = context.coordinator.cachedSearchMatches
            if activeSearchMatchIndex >= 0, activeSearchMatchIndex < matches.count {
                let match = matches[activeSearchMatchIndex]
                pdfView.setCurrentSelection(match, animate: true)
                pdfView.go(to: match)
            }
        }
    }

    @MainActor
    public final class Coordinator: NSObject, PDFViewDelegate {
        var parent: PDFCanvasView
        var lastRevision: Int = -1
        var lastAnnotationRevision: Int = -1
        var lastZoomRevision: Int = 0
        var lastFitRevision: Int = 0
        var lastSearchQuery: String = ""
        var lastSearchMatchIndex: Int = 0
        var cachedSearchMatches: [PDFSelection] = []

        init(parent: PDFCanvasView) {
            self.parent = parent
        }

        @objc func handlePageChange(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView,
                  let doc = pdfView.document,
                  let page = pdfView.currentPage else { return }
            let index = doc.index(for: page)
            if parent.currentPageIndex != index {
                DispatchQueue.main.async {
                    self.parent.currentPageIndex = index
                }
            }
        }

        @objc func handleSelectionChange(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView else { return }
            parent.onSelectionChanged?(pdfView.currentSelection)
        }

        @objc func handleScaleChange(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView else { return }
            let scale = Double(pdfView.scaleFactor)
            if abs(parent.zoomScale - scale) > 0.02 {
                DispatchQueue.main.async {
                    self.parent.zoomScale = scale
                }
            }
        }
    }
}

public final class InteractivePDFView: PDFView {
    weak var coordinator: PDFCanvasView.Coordinator?
    var interactionMode: PDFInteractionMode = .browse
    var inkColor: NSColor = .systemBlue

    private var activeStrokePoints: [CGPoint] = []
    private weak var activeInkPage: PDFPage?
    private var liveStrokeLayer: CAShapeLayer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    // MARK: - Mouse / Trackpad Annotation Interaction

    public override func mouseDown(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        guard let page = page(for: viewPoint, nearest: true),
              let doc = document else {
            super.mouseDown(with: event)
            return
        }
        let pagePoint = convert(viewPoint, to: page)
        let pageIndex = doc.index(for: page)

        switch interactionMode {
        case .browse:
            if event.clickCount == 2,
               let hit = page.annotation(at: pagePoint),
               hit.type == "FreeText" {
                coordinator?.parent.onFreeTextAnnotationTapped?(hit, pageIndex)
                return
            }
            super.mouseDown(with: event)
        case .highlight, .underline, .strikeOut:
            super.mouseDown(with: event)
        case .stickyNote:
            coordinator?.parent.onStickyNoteRequested?(pagePoint, pageIndex)
        case .freeText:
            coordinator?.parent.onFreeTextRequested?(pagePoint, pageIndex)
        case .placeSignature:
            coordinator?.parent.onSignaturePlacementRequested?(pagePoint, pageIndex)
        case .ink:
            activeInkPage = page
            activeStrokePoints = [pagePoint]
            ensureLiveStrokeLayer(startingAt: viewPoint)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard interactionMode == .ink, let page = activeInkPage else {
            super.mouseDragged(with: event)
            return
        }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let pagePoint = convert(viewPoint, to: page)
        activeStrokePoints.append(pagePoint)
        appendPointToLiveStroke(viewPoint)
    }

    public override func mouseUp(with event: NSEvent) {
        if interactionMode == .ink, let page = activeInkPage, let doc = document {
            let pageIndex = doc.index(for: page)
            let points = activeStrokePoints
            activeStrokePoints.removeAll()
            activeInkPage = nil
            liveStrokeLayer?.removeFromSuperlayer()
            liveStrokeLayer = nil

            if points.count >= 2 {
                coordinator?.parent.onInkStrokeCompleted?(points, pageIndex)
            }
            return
        }

        super.mouseUp(with: event)

        if let subtype = interactionMode.markupSubtype,
           let selection = currentSelection,
           !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            coordinator?.parent.onMarkupSelectionCompleted?(selection, subtype)
            currentSelection = nil
        }
    }

    public override func cancelOperation(_ sender: Any?) {
        coordinator?.parent.onEscapePressed?()
    }

    private func ensureLiveStrokeLayer(startingAt viewPoint: CGPoint) {
        wantsLayer = true
        let layer = CAShapeLayer()
        layer.strokeColor = inkColor.cgColor
        layer.fillColor = NSColor.clear.cgColor
        layer.lineWidth = 2.5
        layer.lineCap = .round
        layer.lineJoin = .round
        let path = CGMutablePath()
        path.move(to: viewPoint)
        layer.path = path
        self.layer?.addSublayer(layer)
        self.liveStrokeLayer = layer
    }

    private func appendPointToLiveStroke(_ viewPoint: CGPoint) {
        guard let layer = liveStrokeLayer, let existing = layer.path else { return }
        let mutable = existing.mutableCopy() ?? CGMutablePath()
        mutable.addLine(to: viewPoint)
        layer.path = mutable
    }

    // MARK: - Drag & Drop Images onto PDF Pages

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if extractDroppedImage(from: sender.draggingPasteboard) != nil {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if extractDroppedImage(from: sender.draggingPasteboard) != nil {
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let image = extractDroppedImage(from: sender.draggingPasteboard) else {
            return super.performDragOperation(sender)
        }
        let viewPoint = convert(sender.draggingLocation, from: nil)
        guard let page = page(for: viewPoint, nearest: true),
              let doc = document else {
            return false
        }
        let pageIndex = doc.index(for: page)
        let pagePoint = convert(viewPoint, to: page)
        let targetWidth: CGFloat = min(220, max(80, image.size.width))
        let aspect = image.size.width > 0 ? (image.size.height / image.size.width) : 1.0
        let targetHeight = targetWidth * aspect
        let targetRect = CGRect(
            x: pagePoint.x - targetWidth / 2,
            y: pagePoint.y - targetHeight / 2,
            width: targetWidth,
            height: targetHeight
        )
        coordinator?.parent.onImageDropped?(image, pageIndex, targetRect)
        return true
    }

    private func extractDroppedImage(from pasteboard: NSPasteboard) -> NSImage? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] {
            for url in urls where DocumentKind.detect(for: url) == .image {
                if let image = NSImage(contentsOf: url) {
                    return image
                }
            }
        }
        if let images = pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage], let first = images.first {
            return first
        }
        return nil
    }
}
