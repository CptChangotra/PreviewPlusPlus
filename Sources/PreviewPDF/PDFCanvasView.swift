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
    case rectangle
    case ellipse
    case line
    case arrow
    case eraseInk
    case redact
    case stickyNote
    case freeText
    case placeSignature
    case placeImage

    public var markupSubtype: PDFAnnotationSubtype? {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strikeOut: .strikeOut
        default: nil
        }
    }

    public var shape: PDFShape? { self == .redact ? .rectangle : PDFShape(rawValue: rawValue) }

    public var displayLabel: String {
        switch self {
        case .browse: "Browse"
        case .highlight: "Highlight Armed — select text"
        case .underline: "Underline Armed — select text"
        case .strikeOut: "Strikethrough Armed — select text"
        case .ink: "Freehand Ink"
        case .rectangle, .ellipse, .line, .arrow: shape?.title ?? rawValue
        case .eraseInk: "Ink Eraser"
        case .redact: "Mark Redaction"
        case .stickyNote: "Sticky Note — click page"
        case .freeText: "Text Box — click page"
        case .placeSignature: "Signature — click page"
        case .placeImage: "Insert Image — click page"
        }
    }
}

public struct PDFZoomFitMetrics: Equatable, Sendable {
    public let fitWidthScale: Double
    public let fitHeightScale: Double

    public init(fitWidthScale: Double, fitHeightScale: Double) {
        self.fitWidthScale = fitWidthScale
        self.fitHeightScale = fitHeightScale
    }
}

public enum PDFZoomSnapTarget: String, Equatable, Sendable {
    case fitWidth = "Fit Width"
    case fitHeight = "Fit Height"
}

public enum PDFZoomSnapCalculator {
    public static func nextScale(
        currentScale: Double,
        delta: Double,
        fitMetrics: PDFZoomFitMetrics?,
        minScale: Double = 0.25,
        maxScale: Double = 5.0
    ) -> (scale: Double, snappedTo: PDFZoomSnapTarget?) {
        let clampedCurrent = min(maxScale, max(minScale, currentScale))
        let rawNext = min(maxScale, max(minScale, clampedCurrent + delta))
        guard let fitMetrics, abs(delta) > 0.0001 else {
            return (rawNext, nil)
        }

        let eps = 0.004
        let candidates: [(target: PDFZoomSnapTarget, scale: Double)] = [
            (.fitWidth, min(maxScale, max(minScale, fitMetrics.fitWidthScale))),
            (.fitHeight, min(maxScale, max(minScale, fitMetrics.fitHeightScale)))
        ]

        if delta > 0 {
            let crossed = candidates
                .filter { $0.scale > clampedCurrent + eps && $0.scale <= rawNext + eps }
                .min { $0.scale < $1.scale }
            if let hit = crossed {
                return (hit.scale, hit.target)
            }
        } else {
            let crossed = candidates
                .filter { $0.scale < clampedCurrent - eps && $0.scale >= rawNext - eps }
                .max { $0.scale < $1.scale }
            if let hit = crossed {
                return (hit.scale, hit.target)
            }
        }
        return (rawNext, nil)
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
    public var cursorColor: NSColor
    public var canvasBackgroundColor: NSColor?
    public var searchQuery: String
    public var activeSearchMatchIndex: Int
    public var documentRevision: Int
    public var annotationRevision: Int
    public var zoomRevision: Int
    public var fitRevision: Int
    public var fitWidthRevision: Int
    public var fitHeightRevision: Int
    public var openZoom: (portrait: PDFOpenZoom, landscape: PDFOpenZoom)?
    public var onOpenZoomApplied: (() -> Void)?
    public var onFitPage: ((PDFOpenZoom) -> Void)?
    public var onDocumentClick: (() -> Void)?

    public var activeFreeTextAnnotation: PDFAnnotation?
    public var activeFreeTextPageIndex: Int?
    public var activeFreeTextText: String
    public var activeFreeTextStyle: PDFFreeTextStyle?
    public var pendingPlacementImage: NSImage?

    public var onSelectionChanged: ((PDFSelection?) -> Void)?
    public var onMarkupSelectionCompleted: ((PDFSelection, PDFAnnotationSubtype) -> Void)?
    public var onInkStrokeCompleted: (([CGPoint], Int) -> Void)?
    public var onShapeCompleted: ((PDFShape, CGPoint, CGPoint, Int) -> Void)?
    public var onEraseInk: ((CGPoint, Int) -> Void)?
    public var redactions: [PDFRedaction]
    public var onMarkRedaction: ((PDFRedaction) -> Void)?
    public var onStickyNoteRequested: ((CGPoint, Int) -> Void)?
    public var onFreeTextRequested: ((CGPoint, Int) -> Void)?
    public var onFreeTextAnnotationTapped: ((PDFAnnotation, Int) -> Void)?
    public var onFreeTextTextChanged: ((String) -> Void)?
    public var onFreeTextEditingEnded: (() -> Void)?
    public var onSignaturePlacementRequested: ((CGPoint, Int) -> Void)?
    public var onImagePlacementRequested: ((CGPoint, Int) -> Void)?
    public var onImageDropped: ((NSImage, Int, CGRect) -> Void)?
    public var onSearchMatchCountChanged: ((Int) -> Void)?
    public var onEscapePressed: (() -> Void)?
    public var onFitMetricsChanged: ((PDFZoomFitMetrics) -> Void)?

    public init(
        document: PDFDocument?,
        currentPageIndex: Binding<Int>,
        zoomScale: Binding<Double>,
        displayMode: PDFDisplayMode = .singlePageContinuous,
        interactionMode: PDFInteractionMode = .browse,
        inkColor: NSColor = .systemBlue,
        cursorColor: NSColor = .systemYellow,
        canvasBackgroundColor: NSColor? = nil,
        searchQuery: String = "",
        activeSearchMatchIndex: Int = 0,
        documentRevision: Int = 0,
        annotationRevision: Int = 0,
        zoomRevision: Int = 0,
        fitRevision: Int = 0,
        fitWidthRevision: Int = 0,
        fitHeightRevision: Int = 0,
        openZoom: (portrait: PDFOpenZoom, landscape: PDFOpenZoom)? = nil,
        onOpenZoomApplied: (() -> Void)? = nil,
        onFitPage: ((PDFOpenZoom) -> Void)? = nil,
        activeFreeTextAnnotation: PDFAnnotation? = nil,
        activeFreeTextPageIndex: Int? = nil,
        activeFreeTextText: String = "",
        activeFreeTextStyle: PDFFreeTextStyle? = nil,
        pendingPlacementImage: NSImage? = nil,
        onSelectionChanged: ((PDFSelection?) -> Void)? = nil,
        onMarkupSelectionCompleted: ((PDFSelection, PDFAnnotationSubtype) -> Void)? = nil,
        onInkStrokeCompleted: (([CGPoint], Int) -> Void)? = nil,
        onShapeCompleted: ((PDFShape, CGPoint, CGPoint, Int) -> Void)? = nil,
        onEraseInk: ((CGPoint, Int) -> Void)? = nil,
        redactions: [PDFRedaction] = [],
        onMarkRedaction: ((PDFRedaction) -> Void)? = nil,
        onStickyNoteRequested: ((CGPoint, Int) -> Void)? = nil,
        onFreeTextRequested: ((CGPoint, Int) -> Void)? = nil,
        onFreeTextAnnotationTapped: ((PDFAnnotation, Int) -> Void)? = nil,
        onFreeTextTextChanged: ((String) -> Void)? = nil,
        onFreeTextEditingEnded: (() -> Void)? = nil,
        onSignaturePlacementRequested: ((CGPoint, Int) -> Void)? = nil,
        onImagePlacementRequested: ((CGPoint, Int) -> Void)? = nil,
        onImageDropped: ((NSImage, Int, CGRect) -> Void)? = nil,
        onSearchMatchCountChanged: ((Int) -> Void)? = nil,
        onEscapePressed: (() -> Void)? = nil,
        onFitMetricsChanged: ((PDFZoomFitMetrics) -> Void)? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self.document = document
        self._currentPageIndex = currentPageIndex
        self._zoomScale = zoomScale
        self.displayMode = displayMode
        self.interactionMode = interactionMode
        self.inkColor = inkColor
        self.cursorColor = cursorColor
        self.canvasBackgroundColor = canvasBackgroundColor
        self.searchQuery = searchQuery
        self.activeSearchMatchIndex = activeSearchMatchIndex
        self.documentRevision = documentRevision
        self.annotationRevision = annotationRevision
        self.zoomRevision = zoomRevision
        self.fitRevision = fitRevision
        self.fitWidthRevision = fitWidthRevision
        self.fitHeightRevision = fitHeightRevision
        self.openZoom = openZoom
        self.onOpenZoomApplied = onOpenZoomApplied
        self.onFitPage = onFitPage
        self.activeFreeTextAnnotation = activeFreeTextAnnotation
        self.activeFreeTextPageIndex = activeFreeTextPageIndex
        self.activeFreeTextText = activeFreeTextText
        self.activeFreeTextStyle = activeFreeTextStyle
        self.pendingPlacementImage = pendingPlacementImage
        self.onSelectionChanged = onSelectionChanged
        self.onMarkupSelectionCompleted = onMarkupSelectionCompleted
        self.onInkStrokeCompleted = onInkStrokeCompleted
        self.onShapeCompleted = onShapeCompleted
        self.onEraseInk = onEraseInk
        self.redactions = redactions
        self.onMarkRedaction = onMarkRedaction
        self.onStickyNoteRequested = onStickyNoteRequested
        self.onFreeTextRequested = onFreeTextRequested
        self.onFreeTextAnnotationTapped = onFreeTextAnnotationTapped
        self.onFreeTextTextChanged = onFreeTextTextChanged
        self.onFreeTextEditingEnded = onFreeTextEditingEnded
        self.onSignaturePlacementRequested = onSignaturePlacementRequested
        self.onImagePlacementRequested = onImagePlacementRequested
        self.onImageDropped = onImageDropped
        self.onSearchMatchCountChanged = onSearchMatchCountChanged
        self.onEscapePressed = onEscapePressed
        self.onFitMetricsChanged = onFitMetricsChanged
        self.onDocumentClick = onDocumentClick
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> InteractivePDFView {
        let pdfView = InteractivePDFView()
        context.coordinator.clickMonitor = DocumentClickMonitor(view: pdfView, onClick: onDocumentClick)
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = canvasBackgroundColor ?? NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(calibratedRed: 0.094, green: 0.094, blue: 0.096, alpha: 1.0)
            }
            return NSColor(calibratedRed: 0.880, green: 0.880, blue: 0.886, alpha: 1.0)
        }
        pdfView.delegate = context.coordinator
        pdfView.pageOverlayViewProvider = context.coordinator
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
        pdfView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handleFrameChange(_:)),
            name: NSView.frameDidChangeNotification,
            object: pdfView
        )

        return pdfView
    }

    public func updateNSView(_ pdfView: InteractivePDFView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.clickMonitor?.onClick = onDocumentClick
        context.coordinator.updateRedactionOverlays()
        pdfView.interactionMode = interactionMode
        pdfView.inkColor = inkColor
        pdfView.cursorColor = cursorColor
        pdfView.pendingPlacementImage = pendingPlacementImage
        pdfView.updateCursorBadgeVisibility()
        pdfView.documentView?.unregisterDraggedTypes()
        if let canvasBackgroundColor, pdfView.backgroundColor != canvasBackgroundColor {
            pdfView.backgroundColor = canvasBackgroundColor
        }
        if pdfView.displayMode != displayMode {
            pdfView.displayMode = displayMode
        }

        let changedDocument = pdfView.document !== document
        if changedDocument || context.coordinator.lastRevision != documentRevision {
            context.coordinator.lastRevision = documentRevision
            let savedPageIndex = currentPageIndex
            pdfView.document = document
            if let doc = document, savedPageIndex >= 0, savedPageIndex < doc.pageCount,
               let targetPage = doc.page(at: savedPageIndex) {
                pdfView.go(to: targetPage)
            }
            if changedDocument {
                context.coordinator.needsOpenZoom = document != nil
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

        context.coordinator.applyOpenZoomIfNeeded(to: pdfView)
        context.coordinator.reportFitMetricsIfNeeded(from: pdfView)

        if context.coordinator.lastFitRevision != fitRevision {
            context.coordinator.lastFitRevision = fitRevision
            pdfView.autoScales = true
            let currentScale = Double(pdfView.scaleFactor)
            DispatchQueue.main.async {
                self.zoomScale = currentScale
            }
        } else if context.coordinator.lastFitWidthRevision != fitWidthRevision {
            context.coordinator.lastFitWidthRevision = fitWidthRevision
            if let metrics = context.coordinator.computeFitMetrics(for: pdfView) {
                pdfView.autoScales = false
                pdfView.scaleFactor = CGFloat(metrics.fitWidthScale)
                DispatchQueue.main.async {
                    self.zoomScale = metrics.fitWidthScale
                }
            }
        } else if context.coordinator.lastFitHeightRevision != fitHeightRevision {
            context.coordinator.lastFitHeightRevision = fitHeightRevision
            if let metrics = context.coordinator.computeFitMetrics(for: pdfView) {
                pdfView.autoScales = false
                pdfView.scaleFactor = CGFloat(metrics.fitHeightScale)
                DispatchQueue.main.async {
                    self.zoomScale = metrics.fitHeightScale
                }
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

        pdfView.syncInlineFreeTextEditor(
            annotation: activeFreeTextAnnotation,
            pageIndex: activeFreeTextPageIndex,
            text: activeFreeTextText,
            style: activeFreeTextStyle
        )
    }

    @MainActor
    public final class Coordinator: NSObject, PDFViewDelegate, @preconcurrency PDFPageOverlayViewProvider, NSTextViewDelegate {
        private let redactionOverlays = NSHashTable<RedactionOverlay>.weakObjects()

        public func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
            let overlay = RedactionOverlay(pdfView: view, page: page, coordinator: self)
            redactionOverlays.add(overlay)
            return overlay
        }

        func updateRedactionOverlays() {
            for overlay in redactionOverlays.allObjects {
                overlay.needsDisplay = true
            }
        }
        var parent: PDFCanvasView
        var clickMonitor: DocumentClickMonitor?
        var lastRevision: Int = -1
        var lastAnnotationRevision: Int = -1
        var lastZoomRevision: Int = 0
        var lastFitRevision: Int = 0
        var lastFitWidthRevision: Int = 0
        var lastFitHeightRevision: Int = 0
        var lastReportedMetrics: PDFZoomFitMetrics?
        var lastSearchQuery: String = ""
        var lastSearchMatchIndex: Int = 0
        var cachedSearchMatches: [PDFSelection] = []
        var isUpdatingInlineText = false
        var needsOpenZoom = false

        init(parent: PDFCanvasView) {
            self.parent = parent
        }

        func computeFitMetrics(for pdfView: PDFView) -> PDFZoomFitMetrics? {
            guard let page = pdfView.currentPage ?? pdfView.document?.page(at: 0) else { return nil }
            let size = Self.displayedSize(of: page, in: pdfView)
            let pageWidth = max(1.0, Double(size.width))
            let pageHeight = max(1.0, Double(size.height))

            let scrollViewport = pdfView.documentView?.enclosingScrollView?.contentView.bounds.size ?? pdfView.bounds.size
            let viewportWidth = max(80.0, Double(scrollViewport.width) - 16.0)
            let viewportHeight = max(80.0, Double(scrollViewport.height) - 16.0)
            guard viewportWidth > 80.0, viewportHeight > 80.0 else { return nil }

            let twoUp = (pdfView.displayMode == .twoUp || pdfView.displayMode == .twoUpContinuous)
            let effectivePageWidth = twoUp ? (pageWidth * 2.0 + 12.0) : pageWidth
            let fitWidth = min(5.0, max(0.25, viewportWidth / effectivePageWidth))
            let fitHeight = min(5.0, max(0.25, viewportHeight / pageHeight))
            return PDFZoomFitMetrics(fitWidthScale: fitWidth, fitHeightScale: fitHeight)
        }

        private static func displayedSize(of page: PDFPage, in pdfView: PDFView) -> CGSize {
            let raw = page.pageRef?.getBoxRect(pdfView.displayBox == .mediaBox ? .mediaBox : .cropBox)
            let bounds = raw ?? page.bounds(for: pdfView.displayBox)
            return raw != nil && abs(page.rotation) % 180 == 90
                ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        }

        func applyOpenZoomIfNeeded(to pdfView: PDFView) {
            guard needsOpenZoom, let page = pdfView.currentPage,
                  let metrics = computeFitMetrics(for: pdfView) else { return }
            needsOpenZoom = false
            var scale = parent.zoomScale
            if let options = parent.openZoom {
                let size = Self.displayedSize(of: page, in: pdfView)
                switch size.width > size.height ? options.landscape : options.portrait {
                case .fitWidth: scale = metrics.fitWidthScale
                case .fitHeight: scale = metrics.fitHeightScale
                case .oneHundredPercent: scale = 1
                case .originalSize:
                    if let screen = pdfView.window?.screen ?? NSScreen.main,
                       let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                        let widthMM = CGDisplayScreenSize(number.uint32Value).width
                        scale = widthMM > 0 ? Double(screen.frame.width / widthMM * 25.4 / 72) : 1
                    } else {
                        scale = 1
                    }
                }
            }
            pdfView.autoScales = false
            pdfView.scaleFactor = CGFloat(max(0.1, scale))
            let zoom = parent.$zoomScale
            let applied = parent.onOpenZoomApplied
            let actualScale = Double(pdfView.scaleFactor)
            DispatchQueue.main.async {
                zoom.wrappedValue = actualScale
                applied?()
            }
        }

        func reportFitMetricsIfNeeded(from pdfView: PDFView) {
            guard let metrics = computeFitMetrics(for: pdfView) else { return }
            if let prev = lastReportedMetrics,
               abs(prev.fitWidthScale - metrics.fitWidthScale) < 0.003,
               abs(prev.fitHeightScale - metrics.fitHeightScale) < 0.003 {
                return
            }
            lastReportedMetrics = metrics
            DispatchQueue.main.async {
                self.parent.onFitMetricsChanged?(metrics)
            }
        }

        public func textDidChange(_ notification: Notification) {
            guard !isUpdatingInlineText,
                  let textView = notification.object as? NSTextView else { return }
            parent.onFreeTextTextChanged?(textView.string)
        }

        @objc func handlePageChange(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView,
                  let doc = pdfView.document,
                  let page = pdfView.currentPage else { return }
            reportFitMetricsIfNeeded(from: pdfView)
            let index = doc.index(for: page)
            if parent.currentPageIndex != index {
                DispatchQueue.main.async {
                    self.parent.currentPageIndex = index
                }
            }
        }

        @objc func handleFrameChange(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView else { return }
            applyOpenZoomIfNeeded(to: pdfView)
            reportFitMetricsIfNeeded(from: pdfView)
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
    var cursorColor: NSColor = .systemYellow
    var pendingPlacementImage: NSImage?

    private var activeStrokePoints: [CGPoint] = []
    private weak var activeInkPage: PDFPage?
    private var liveStrokeLayer: CAShapeLayer?
    private var cursorBadgeLayer: CAShapeLayer?
    private var livePreviewImageLayer: CALayer?
    private var cursorTrackingArea: NSTrackingArea?

    private weak var editingAnnotation: PDFAnnotation?
    private var inlineTextContainer: NSView?
    private var inlineTextView: NSTextView?

    private static let supportedImageDragTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        .png,
        .tiff,
        NSPasteboard.PasteboardType("public.jpeg"),
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("public.image")
    ]

    public override func menu(for event: NSEvent) -> NSMenu? {
        let original = super.menu(for: event)
        guard document != nil, coordinator?.parent.onFitPage != nil else { return original }
        let menu = original?.copy() as? NSMenu ?? NSMenu()
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let width = menu.addItem(withTitle: "Fit Page to Width", action: #selector(fitContextMenuWidth), keyEquivalent: "")
        width.target = self
        let height = menu.addItem(withTitle: "Fit Page to Height", action: #selector(fitContextMenuHeight), keyEquivalent: "")
        height.target = self
        return menu
    }

    @objc private func fitContextMenuWidth() { coordinator?.parent.onFitPage?(.fitWidth) }
    @objc private func fitContextMenuHeight() { coordinator?.parent.onFitPage?(.fitHeight) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(Self.supportedImageDragTypes)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(Self.supportedImageDragTypes)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    func updateCursorBadgeVisibility() {
        if interactionMode == .browse {
            cursorBadgeLayer?.isHidden = true
            if pendingPlacementImage == nil {
                livePreviewImageLayer?.isHidden = true
            }
        } else {
            cursorBadgeLayer?.fillColor = cursorColor.cgColor
            if interactionMode != .placeImage && interactionMode != .placeSignature {
                livePreviewImageLayer?.isHidden = true
            }
        }
    }

    private func showLiveImagePreview(_ image: NSImage, at viewPoint: CGPoint, isSignature: Bool) {
        wantsLayer = true
        let previewLayer: CALayer
        if let existing = livePreviewImageLayer {
            previewLayer = existing
        } else {
            let created = CALayer()
            created.opacity = 0.72
            created.borderColor = NSColor.controlAccentColor.cgColor
            created.borderWidth = 1.5
            created.cornerRadius = 4
            created.zPosition = 998
            layer?.addSublayer(created)
            livePreviewImageLayer = created
            previewLayer = created
        }

        let zoom = max(0.25, scaleFactor)
        let targetWidth: CGFloat = isSignature ? 180 : min(220, max(80, image.size.width))
        let aspect = image.size.width > 0 ? (image.size.height / image.size.width) : 1.0
        let targetHeight: CGFloat = isSignature ? 70 : (targetWidth * aspect)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.isHidden = false
        previewLayer.contents = image
        previewLayer.contentsGravity = .resizeAspect
        previewLayer.bounds = CGRect(x: 0, y: 0, width: targetWidth * zoom, height: targetHeight * zoom)
        previewLayer.position = viewPoint
        CATransaction.commit()
    }

    private func hideLiveImagePreview() {
        livePreviewImageLayer?.isHidden = true
    }

    private func updateCursorBadge(at viewPoint: CGPoint) {
        guard interactionMode != .browse else {
            cursorBadgeLayer?.isHidden = true
            return
        }
        wantsLayer = true
        let badge: CAShapeLayer
        if let existing = cursorBadgeLayer {
            badge = existing
        } else {
            let created = CAShapeLayer()
            let diameter: CGFloat = 12
            created.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            created.path = CGPath(ellipseIn: created.bounds, transform: nil)
            created.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
            created.lineWidth = 1.6
            created.shadowColor = NSColor.black.cgColor
            created.shadowOpacity = 0.28
            created.shadowRadius = 2.5
            created.shadowOffset = CGSize(width: 0, height: -1)
            created.zPosition = 999
            layer?.addSublayer(created)
            cursorBadgeLayer = created
            badge = created
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        badge.isHidden = false
        badge.fillColor = cursorColor.cgColor
        badge.position = CGPoint(x: viewPoint.x + 14, y: viewPoint.y - 14)
        CATransaction.commit()
    }

    public override func mouseMoved(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        updateCursorBadge(at: viewPoint)
        if (interactionMode == .placeImage || interactionMode == .placeSignature),
           let image = pendingPlacementImage {
            showLiveImagePreview(image, at: viewPoint, isSignature: interactionMode == .placeSignature)
        }
        super.mouseMoved(with: event)
    }

    public override func mouseEntered(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        updateCursorBadge(at: viewPoint)
        if (interactionMode == .placeImage || interactionMode == .placeSignature),
           let image = pendingPlacementImage {
            showLiveImagePreview(image, at: viewPoint, isSignature: interactionMode == .placeSignature)
        }
        super.mouseEntered(with: event)
    }

    public override func mouseExited(with event: NSEvent) {
        cursorBadgeLayer?.isHidden = true
        hideLiveImagePreview()
        super.mouseExited(with: event)
    }

    func syncInlineFreeTextEditor(
        annotation: PDFAnnotation?,
        pageIndex: Int?,
        text: String,
        style: PDFFreeTextStyle?
    ) {
        guard let annotation,
              let pageIndex,
              let doc = document,
              let page = doc.page(at: pageIndex),
              let style else {
            if let prev = editingAnnotation {
                prev.shouldDisplay = true
                editingAnnotation = nil
            }
            inlineTextContainer?.removeFromSuperview()
            inlineTextContainer = nil
            inlineTextView = nil
            return
        }

        let isNewSession = (editingAnnotation !== annotation)
        if let prev = editingAnnotation, prev !== annotation {
            prev.shouldDisplay = true
        }
        editingAnnotation = annotation
        annotation.shouldDisplay = false

        let container: NSView
        let textView: NSTextView
        if let existingContainer = inlineTextContainer, let existingTV = inlineTextView {
            container = existingContainer
            textView = existingTV
        } else {
            let newContainer = NSView(frame: .zero)
            newContainer.wantsLayer = true
            newContainer.layer?.cornerRadius = 4
            newContainer.layer?.borderWidth = 1.25
            newContainer.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor

            let tv = NSTextView(frame: .zero)
            tv.isEditable = true
            tv.isSelectable = true
            tv.isRichText = false
            tv.drawsBackground = false
            tv.isVerticallyResizable = true
            tv.isHorizontallyResizable = false
            tv.textContainerInset = NSSize(width: 4, height: 3)
            tv.textContainer?.lineFragmentPadding = 2
            tv.textContainer?.widthTracksTextView = true
            tv.autoresizingMask = [.width, .height]
            tv.delegate = coordinator
            newContainer.addSubview(tv)
            addSubview(newContainer)

            inlineTextContainer = newContainer
            inlineTextView = tv
            container = newContainer
            textView = tv
        }

        var viewFrame = convert(annotation.bounds, from: page)
        viewFrame.size.width = max(viewFrame.size.width, 140)
        viewFrame.size.height = max(viewFrame.size.height, 28)
        container.frame = viewFrame
        textView.frame = container.bounds

        container.layer?.backgroundColor = style.hasBackgroundFill
            ? NSColor(calibratedRed: 0.99, green: 0.98, blue: 0.93, alpha: 0.94).cgColor
            : NSColor.clear.cgColor

        let scaledFont = style.buildNSFont(scale: max(0.3, scaleFactor))
        coordinator?.isUpdatingInlineText = true
        if textView.string != text {
            textView.string = text
        }
        textView.font = scaledFont
        textView.textColor = style.textColor.nsColor
        textView.alignment = style.alignment
        textView.insertionPointColor = style.textColor.nsColor
        coordinator?.isUpdatingInlineText = false

        if isNewSession {
            window?.makeFirstResponder(textView)
            textView.selectAll(nil)
        }
    }

    // MARK: - Mouse / Trackpad Annotation Interaction

    public override func mouseDown(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        if let container = inlineTextContainer, !container.frame.contains(viewPoint) {
            coordinator?.parent.onFreeTextEditingEnded?()
            return
        }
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
            if let hit = page.annotation(at: pagePoint), hit.type == "FreeText" {
                coordinator?.parent.onFreeTextAnnotationTapped?(hit, pageIndex)
                return
            }
            coordinator?.parent.onFreeTextRequested?(pagePoint, pageIndex)
        case .placeSignature:
            hideLiveImagePreview()
            coordinator?.parent.onSignaturePlacementRequested?(pagePoint, pageIndex)
        case .placeImage:
            hideLiveImagePreview()
            coordinator?.parent.onImagePlacementRequested?(pagePoint, pageIndex)
        case .ink, .rectangle, .ellipse, .line, .arrow, .redact:
            guard page.bounds(for: displayBox).contains(pagePoint) else { return }
            activeInkPage = page
            activeStrokePoints = [pagePoint]
            ensureLiveStrokeLayer(startingAt: viewPoint)
        case .eraseInk:
            coordinator?.parent.onEraseInk?(pagePoint, pageIndex)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        if interactionMode == .eraseInk {
            let point = convert(event.locationInWindow, from: nil)
            if let page = page(for: point, nearest: false), let document {
                coordinator?.parent.onEraseInk?(convert(point, to: page), document.index(for: page))
            }
            return
        }
        guard let page = activeInkPage else {
            super.mouseDragged(with: event)
            return
        }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let pagePoint = convert(viewPoint, to: page)
        if let shape = interactionMode.shape, let start = activeStrokePoints.first {
            let end = shape.constrainedEnd(from: start, to: pagePoint, constrain: event.modifierFlags.contains(.shift))
            let from = convert(start, from: page), to = convert(end, from: page)
            let rect = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
            switch shape {
            case .rectangle: liveStrokeLayer?.path = CGPath(rect: rect, transform: nil)
            case .ellipse: liveStrokeLayer?.path = CGPath(ellipseIn: rect, transform: nil)
            case .arrow, .line:
                let path = CGMutablePath()
                path.move(to: from)
                path.addLine(to: to)
                liveStrokeLayer?.path = path
            }
            return
        }
        activeStrokePoints.append(pagePoint)
        appendPointToLiveStroke(viewPoint)
    }

    public override func mouseUp(with event: NSEvent) {
        if interactionMode == .eraseInk { return }
        if let page = activeInkPage, let doc = document {
            let pageIndex = doc.index(for: page)
            let points = activeStrokePoints
            activeStrokePoints.removeAll()
            activeInkPage = nil
            liveStrokeLayer?.removeFromSuperlayer()
            liveStrokeLayer = nil

            if let shape = interactionMode.shape, let start = points.first {
                let point = convert(convert(event.locationInWindow, from: nil), to: page)
                let end = shape.constrainedEnd(from: start, to: point, constrain: event.modifierFlags.contains(.shift))
                let dx = abs(end.x - start.x), dy = abs(end.y - start.y)
                let sufficientSize = shape.subtype == .line ? hypot(dx, dy) >= 3 : min(dx, dy) >= 3
                if sufficientSize, interactionMode == .redact {
                    let area = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: dx, height: dy)
                        .intersection(page.bounds(for: displayBox))
                    if !area.isNull, !area.isEmpty {
                        coordinator?.parent.onMarkRedaction?(PDFRedaction(page: page, bounds: area))
                    }
                } else if sufficientSize, page.bounds(for: displayBox).contains(end) {
                    coordinator?.parent.onShapeCompleted?(shape, start, end, pageIndex)
                }
            } else if interactionMode == .ink, points.count >= 2 {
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
        if let image = extractDroppedImage(from: sender.draggingPasteboard) {
            let viewPoint = convert(sender.draggingLocation, from: nil)
            showLiveImagePreview(image, at: viewPoint, isSignature: false)
            return .copy
        }
        return super.draggingEntered(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let image = extractDroppedImage(from: sender.draggingPasteboard) {
            let viewPoint = convert(sender.draggingLocation, from: nil)
            showLiveImagePreview(image, at: viewPoint, isSignature: false)
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        hideLiveImagePreview()
        super.draggingExited(sender)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        hideLiveImagePreview()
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

private final class RedactionOverlay: NSView {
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

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let page, let pdfView, let coordinator else { return }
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
