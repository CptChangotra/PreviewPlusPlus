import AppKit
import PDFKit
import PreviewCore
import SwiftUI
import VisionKit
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
        case .eraseInk: "Annotation Eraser"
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

public extension PDFDisplayMode {
    var isContinuous: Bool {
        self == .singlePageContinuous || self == .twoUpContinuous
    }

    func readingLayout(for zoomMode: TabZoomMode) -> PDFDisplayMode {
        switch (zoomMode, self) {
        case (.fitPage, .singlePageContinuous): .singlePage
        case (.fitPage, .twoUpContinuous): .twoUp
        default: self
        }
    }
}

public enum PDFZoomSnapCalculator {
    public static func nextScale(
        currentScale: Double,
        delta: Double,
        fitMetrics: PDFZoomFitMetrics?,
        minScale: Double = AutoFitCalculator.minScale,
        maxScale: Double = AutoFitCalculator.maxScale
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
    @Binding public var zoomMode: TabZoomMode
    public var displayMode: PDFDisplayMode
    public var interactionMode: PDFInteractionMode
    public var inkColor: NSColor
    public var brushSize: CGFloat
    public var cursorColor: NSColor
    public var canvasBackgroundColor: NSColor?
    public var recognizedPages: [Int: [RecognizedTextLine]]
    public var searchOptions: DocumentFindOptions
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
    private let isFocused: Bool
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
    public var onStickyNoteEdited: ((PDFAnnotation, String) -> Void)?
    public var onStickyNoteRequested: ((CGPoint, Int, String) -> Void)?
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
    public var textBoxContextMenuItems: (() -> [NSMenuItem])?
    public var onTextBoxResized: ((PDFAnnotation, CGRect, Bool, Bool) -> Void)?
    public var onAnnotationMoved: ((PDFAnnotation, Int, CGRect, Int, CGRect) -> Void)?

    public init(
        document: PDFDocument?,
        currentPageIndex: Binding<Int>,
        zoomScale: Binding<Double>,
        zoomMode: Binding<TabZoomMode> = .constant(.fitWidth),
        displayMode: PDFDisplayMode = .singlePageContinuous,
        interactionMode: PDFInteractionMode = .browse,
        inkColor: NSColor = .systemBlue,
        cursorColor: NSColor = .systemYellow,
        brushSize: CGFloat = 2.5,
        canvasBackgroundColor: NSColor? = nil,
        searchQuery: String = "",
        searchOptions: DocumentFindOptions = DocumentFindOptions(),
        recognizedPages: [Int: [RecognizedTextLine]] = [:],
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
        onStickyNoteRequested: ((CGPoint, Int, String) -> Void)? = nil,
        onStickyNoteEdited: ((PDFAnnotation, String) -> Void)? = nil,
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
        textBoxContextMenuItems: (() -> [NSMenuItem])? = nil,
        onTextBoxResized: ((PDFAnnotation, CGRect, Bool, Bool) -> Void)? = nil,
        onAnnotationMoved: ((PDFAnnotation, Int, CGRect, Int, CGRect) -> Void)? = nil,
        isFocused: Bool = false,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self.document = document
        self._currentPageIndex = currentPageIndex
        self._zoomScale = zoomScale
        self._zoomMode = zoomMode
        self.displayMode = displayMode
        self.interactionMode = interactionMode
        self.inkColor = inkColor
        self.cursorColor = cursorColor
        self.brushSize = brushSize
        self.canvasBackgroundColor = canvasBackgroundColor
        self.searchQuery = searchQuery
        self.searchOptions = searchOptions
        self.recognizedPages = recognizedPages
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
        self.onStickyNoteEdited = onStickyNoteEdited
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
        self.onAnnotationMoved = onAnnotationMoved
        self.onTextBoxResized = onTextBoxResized
        self.textBoxContextMenuItems = textBoxContextMenuItems
        self.isFocused = isFocused
        self.onDocumentClick = onDocumentClick
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> InteractivePDFView {
        let pdfView = InteractivePDFView()
        context.coordinator.clickMonitor = DocumentClickMonitor(view: pdfView, onClick: onDocumentClick)
        pdfView.autoScales = false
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
        pdfView.brushSize = brushSize
        pdfView.cursorColor = cursorColor
        pdfView.pendingPlacementImage = pendingPlacementImage
        pdfView.updateCursorBadgeVisibility()
        pdfView.documentView?.unregisterDraggedTypes()
        if let canvasBackgroundColor, pdfView.backgroundColor != canvasBackgroundColor {
            pdfView.backgroundColor = canvasBackgroundColor
        }
        let layoutChanged = context.coordinator.updateReadingLayout(for: zoomMode, in: pdfView)
        if layoutChanged && zoomMode == .custom {
            // PDFKit can adjust its scale during a layout change.
            context.coordinator.isApplyingAutoFit = true
            pdfView.autoScales = false
            pdfView.scaleFactor = CGFloat(AutoFitCalculator.clampScale(zoomScale))
            context.coordinator.isApplyingAutoFit = false
        }

        let changedDocument = pdfView.document !== document
        if changedDocument || context.coordinator.lastRevision != documentRevision {
            context.coordinator.lastRevision = documentRevision
            let savedPageIndex = currentPageIndex
            context.coordinator.isApplyingAutoFit = true
            pdfView.document = document
            if let doc = document, savedPageIndex >= 0, savedPageIndex < doc.pageCount,
               let targetPage = doc.page(at: savedPageIndex) {
                pdfView.go(to: targetPage)
            }
            context.coordinator.isApplyingAutoFit = false
            context.coordinator.lastFittedViewportSize = .zero
            if changedDocument {
                context.coordinator.needsOpenZoom = document != nil
                context.coordinator.lastFittedPageSize = .zero
                context.coordinator.lastProgrammaticScale = nil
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

        let wasWaitingForOpenZoom = context.coordinator.needsOpenZoom
        context.coordinator.applyOpenZoomIfNeeded(to: pdfView)
        context.coordinator.reportFitMetricsIfNeeded(from: pdfView)

        if context.coordinator.lastFitRevision != fitRevision {
            context.coordinator.lastFitRevision = fitRevision
            context.coordinator.applyFit(mode: .fitPage, to: pdfView)
        } else if context.coordinator.lastFitWidthRevision != fitWidthRevision {
            context.coordinator.lastFitWidthRevision = fitWidthRevision
            context.coordinator.applyFit(mode: .fitWidth, to: pdfView)
        } else if context.coordinator.lastFitHeightRevision != fitHeightRevision {
            context.coordinator.lastFitHeightRevision = fitHeightRevision
            context.coordinator.applyFit(mode: .fitPage, to: pdfView)
        } else if context.coordinator.lastZoomRevision != zoomRevision, zoomScale > 0.09 {
            context.coordinator.lastZoomRevision = zoomRevision
            let clamped = AutoFitCalculator.clampScale(zoomScale)
            context.coordinator.isApplyingAutoFit = true
            context.coordinator.lastProgrammaticScale = clamped
            context.coordinator.programmaticScaleAt = Date()
            pdfView.autoScales = false
            pdfView.scaleFactor = CGFloat(clamped)
            context.coordinator.isApplyingAutoFit = false
        } else if !wasWaitingForOpenZoom {
            let modeChanged = context.coordinator.lastObservedZoomMode != zoomMode
            context.coordinator.lastObservedZoomMode = zoomMode
            if zoomMode.isFitMode && (modeChanged || context.coordinator.viewportNeedsRefit(for: pdfView)) {
                context.coordinator.applyAutoFitIfNeeded(to: pdfView, animated: modeChanged || layoutChanged)
            }
        }

        let documentID = document.map(ObjectIdentifier.init)
        if context.coordinator.lastSearchQuery != searchQuery
            || context.coordinator.lastSearchOptions != searchOptions
            || context.coordinator.lastSearchDocumentID != documentID
            || context.coordinator.lastRecognizedPages != recognizedPages {
            let coordinator = context.coordinator
            coordinator.lastSearchQuery = searchQuery
            coordinator.lastSearchOptions = searchOptions
            coordinator.lastSearchDocumentID = documentID
            coordinator.lastRecognizedPages = recognizedPages
            coordinator.lastSearchMatchIndex = activeSearchMatchIndex
            let matches: [Coordinator.SearchMatch]
            if let doc = document, let pattern = try? DocumentSearchPattern(searchQuery, options: searchOptions) {
                matches = (0..<doc.pageCount).flatMap { index -> [Coordinator.SearchMatch] in
                    guard let page = doc.page(at: index) else { return [] }
                    if let lines = recognizedPages[index] {
                        let text = lines.map(\.text).joined(separator: "\n")
                        return pattern.ranges(in: text).compactMap { range in
                            DocumentTextRecognition.bounds(for: range, in: lines).map { .recognized(page, $0) }
                        }
                    }
                    guard let string = page.string else { return [] }
                    return pattern.ranges(in: string).compactMap { page.selection(for: $0).map(Coordinator.SearchMatch.native) }
                }
            } else {
                matches = []
            }
            coordinator.cachedSearchMatches = matches
            pdfView.highlightedSelections = matches.compactMap {
                if case .native(let selection) = $0 { return selection }
                return nil
            }
            DispatchQueue.main.async { self.onSearchMatchCountChanged?(matches.count) }
            coordinator.revealMatch(in: pdfView, index: activeSearchMatchIndex)
        } else if context.coordinator.lastSearchMatchIndex != activeSearchMatchIndex {
            context.coordinator.lastSearchMatchIndex = activeSearchMatchIndex
            context.coordinator.revealMatch(in: pdfView, index: activeSearchMatchIndex)
        }

        pdfView.isActivePane = isFocused && document?.isLocked == false
        pdfView.syncInlineFreeTextEditor(
            annotation: activeFreeTextAnnotation,
            pageIndex: activeFreeTextPageIndex,
            text: activeFreeTextText,
            style: activeFreeTextStyle
        )
        pdfView.positionTextBoxGrips()
    }

    @MainActor
    public final class Coordinator: NSObject, PDFViewDelegate, @preconcurrency PDFPageOverlayViewProvider, NSTextViewDelegate {
        private let redactionOverlays = NSHashTable<RedactionOverlay>.weakObjects()

        public func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
            let overlay = RedactionOverlay(pdfView: view, page: page, coordinator: self)
            redactionOverlays.add(overlay)
            return overlay
        }

        fileprivate func overlay(for page: PDFPage) -> RedactionOverlay? {
            redactionOverlays.allObjects.first { $0.page === page }
        }

        func updateRedactionOverlays() {
            for overlay in redactionOverlays.allObjects {
                overlay.updateTextInteraction()
                overlay.needsDisplay = true
            }
        }

        fileprivate func hideTextBoxResizeGrips(except page: PDFPage? = nil) {
            for overlay in redactionOverlays.allObjects where overlay.page !== page {
                overlay.hideTextBoxResizeGrips()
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
        var lastObservedZoomMode: TabZoomMode?
        var lastFittedViewportSize: CGSize = .zero
        var lastFittedPageSize: CGSize = .zero
        var lastProgrammaticScale: Double?
        var programmaticScaleAt: Date?
        var lastSearchQuery: String = ""
        var lastSearchOptions = DocumentFindOptions()
        var lastSearchDocumentID: ObjectIdentifier?
        var lastSearchMatchIndex: Int = 0
        enum SearchMatch {
            case native(PDFSelection)
            case recognized(PDFPage, CGRect)
        }
        var lastRecognizedPages: [Int: [RecognizedTextLine]] = [:]
        var cachedSearchMatches: [SearchMatch] = []

        func revealMatch(in view: PDFView, index: Int) {
            guard cachedSearchMatches.indices.contains(index) else { return }
            switch cachedSearchMatches[index] {
            case .native(let match):
                view.setCurrentSelection(match, animate: true)
                view.go(to: match)
            case .recognized(let page, let bounds):
                view.go(to: bounds, on: page)
            }
            updateRedactionOverlays()
        }
        var isUpdatingInlineText = false
        var isApplyingAutoFit = false
        var needsOpenZoom = false
        var crispSettleTask: Task<Void, Never>?

        init(parent: PDFCanvasView) {
            self.parent = parent
        }

        @discardableResult
        func updateReadingLayout(for mode: TabZoomMode, in pdfView: PDFView) -> Bool {
            let layout = parent.displayMode.readingLayout(for: mode)
            let layoutChanged = pdfView.displayMode != layout
            let shouldRestoreMinimumScale = mode != .fitPage && pdfView.minScaleFactor < AutoFitCalculator.minScale
            guard layoutChanged || shouldRestoreMinimumScale else { return false }
            isApplyingAutoFit = true
            defer { isApplyingAutoFit = false }
            if layoutChanged {
                let page = pdfView.currentPage
                pdfView.displayMode = layout
                if let page, pdfView.currentPage !== page {
                    pdfView.go(to: page)
                }
                lastFittedViewportSize = .zero
            }
            if shouldRestoreMinimumScale {
                pdfView.minScaleFactor = AutoFitCalculator.minScale
            }
            return layoutChanged
        }

        func viewportNeedsRefit(for pdfView: PDFView) -> Bool {
            let size = pdfView.bounds.size
            guard size.width > 40, size.height > 40 else { return false }
            return abs(size.width - lastFittedViewportSize.width) >= 1.0
                || abs(size.height - lastFittedViewportSize.height) >= 1.0
        }

        private func currentPageForFit(in pdfView: PDFView) -> PDFPage? {
            if pdfView.displayMode == .singlePage || pdfView.displayMode == .twoUp {
                return pdfView.currentPage ?? pdfView.document?.page(at: 0)
            }
            let center = NSPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY)
            return pdfView.page(for: center, nearest: true) ?? pdfView.currentPage ?? pdfView.document?.page(at: 0)
        }

        func computeFitMetrics(for pdfView: PDFView, page overridePage: PDFPage? = nil) -> PDFZoomFitMetrics? {
            guard let page = overridePage ?? currentPageForFit(in: pdfView) else { return nil }
            let size = Self.displayedSize(of: page, in: pdfView)
            // Use pdfView.bounds.size (not clipView.bounds.size) so scrollbar appearance never triggers feedback jitter.
            let viewport = pdfView.bounds.size
            guard viewport.width > 40, viewport.height > 40 else { return nil }
            let scrollerReserve: CGFloat = NSScroller.preferredScrollerStyle == .legacy ? 15.0 : 0.0
            let twoUp = (pdfView.displayMode == .twoUp || pdfView.displayMode == .twoUpContinuous)

            guard let fitWidth = AutoFitCalculator.fitWidthScale(
                viewportSize: viewport,
                pageSize: size,
                twoUp: twoUp,
                horizontalPadding: 16.0,
                scrollbarReserve: scrollerReserve
            ), let estimatedFitPage = AutoFitCalculator.fitPageScale(
                viewportSize: viewport,
                pageSize: size,
                twoUp: twoUp,
                horizontalPadding: 16.0,
                verticalPadding: 16.0,
                scrollbarReserve: scrollerReserve
            ) else {
                return nil
            }
            var fitPage = estimatedFitPage
            if pdfView.displayMode == .singlePage || pdfView.displayMode == .twoUp {
                // PDFKit measures the whole visible spread, including mixed page sizes and page breaks.
                let nativeScale = pdfView.scaleFactorForSizeToFit
                if nativeScale.isFinite && nativeScale > 0 {
                    let shortestSide = min(viewport.width, viewport.height)
                    let roundingMargin = (shortestSide - 2) / shortestSide
                    fitPage = min(AutoFitCalculator.maxScale, nativeScale * roundingMargin)
                }
            }
            return PDFZoomFitMetrics(fitWidthScale: fitWidth, fitHeightScale: fitPage)
        }

        private func allowSmallFitPageScale(_ target: Double, mode: TabZoomMode, in pdfView: PDFView) {
            if mode == .fitPage && target < pdfView.minScaleFactor {
                pdfView.minScaleFactor = target
            }
        }

        private static func displayedSize(of page: PDFPage, in pdfView: PDFView) -> CGSize {
            let raw = page.pageRef?.getBoxRect(pdfView.displayBox == .mediaBox ? .mediaBox : .cropBox)
            let bounds = raw ?? page.bounds(for: pdfView.displayBox)
            return raw != nil && abs(page.rotation) % 180 == 90
                ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        }

        private func captureScrollAnchor(in pdfView: PDFView) -> (page: PDFPage, ratioY: CGFloat)? {
            let topY = pdfView.isFlipped ? (pdfView.bounds.minY + 4) : (pdfView.bounds.maxY - 4)
            let topPoint = NSPoint(x: pdfView.bounds.midX, y: topY)
            guard let anchorPage = pdfView.page(for: topPoint, nearest: true) ?? pdfView.currentPage else { return nil }
            let pageBounds = anchorPage.bounds(for: pdfView.displayBox)
            guard pageBounds.height > 1 else { return nil }
            let pointInPage = pdfView.convert(topPoint, to: anchorPage)
            let ratioY = min(1.0, max(0.0, (pointInPage.y - pageBounds.minY) / pageBounds.height))
            return (anchorPage, ratioY)
        }

        private func restoreScrollAnchor(_ anchor: (page: PDFPage, ratioY: CGFloat)?, in pdfView: PDFView) {
            if let anchor {
                let pageBounds = anchor.page.bounds(for: pdfView.displayBox)
                let targetY = pageBounds.minY + anchor.ratioY * pageBounds.height
                let dest = PDFDestination(page: anchor.page, at: NSPoint(x: pageBounds.minX, y: targetY))
                pdfView.go(to: dest)
            }
            if let clipView = pdfView.documentView?.enclosingScrollView?.contentView {
                var origin = clipView.bounds.origin
                if origin.x != 0 {
                    origin.x = 0
                    clipView.setBoundsOrigin(origin)
                }
            }
        }

        func applyFit(mode: TabZoomMode, to pdfView: PDFView) {
            updateReadingLayout(for: mode, in: pdfView)
            guard let page = currentPageForFit(in: pdfView),
                  let metrics = computeFitMetrics(for: pdfView, page: page) else { return }
            let target = (mode == .fitWidth) ? metrics.fitWidthScale : metrics.fitHeightScale
            let anchor = mode == .fitWidth ? captureScrollAnchor(in: pdfView) : nil
            lastFittedViewportSize = pdfView.bounds.size
            lastFittedPageSize = Self.displayedSize(of: page, in: pdfView)
            lastObservedZoomMode = mode
            lastProgrammaticScale = target
            programmaticScaleAt = Date()
            isApplyingAutoFit = true
            pdfView.autoScales = false
            allowSmallFitPageScale(target, mode: mode, in: pdfView)
            pdfView.scaleFactor = CGFloat(target)
            isApplyingAutoFit = false
            if mode == .fitWidth {
                restoreScrollAnchor(anchor, in: pdfView)
            }

            let zoomBinding = parent.$zoomScale
            let modeBinding = parent.$zoomMode
            DispatchQueue.main.async {
                if modeBinding.wrappedValue != mode { modeBinding.wrappedValue = mode }
                if abs(zoomBinding.wrappedValue - target) > 0.002 {
                    zoomBinding.wrappedValue = target
                }
            }
        }

        func applyAutoFitIfNeeded(to pdfView: PDFView, animated: Bool, restoreAnchor: Bool = true) {
            guard parent.zoomMode.isFitMode,
                  let page = currentPageForFit(in: pdfView),
                  let metrics = computeFitMetrics(for: pdfView, page: page) else { return }
            lastFittedViewportSize = pdfView.bounds.size
            lastFittedPageSize = Self.displayedSize(of: page, in: pdfView)

            let mode = parent.zoomMode
            let target = mode == .fitWidth ? metrics.fitWidthScale : metrics.fitHeightScale
            let epsilon = mode == .fitPage ? 0.000001 : 0.002
            guard AutoFitCalculator.shouldUpdateScale(current: Double(pdfView.scaleFactor), target: target, epsilon: epsilon) else {
                return
            }

            let preservesScroll = restoreAnchor && mode == .fitWidth
            let anchor = preservesScroll ? captureScrollAnchor(in: pdfView) : nil
            let shouldAnimate = animated && mode == .fitWidth
                && !pdfView.inLiveResize
                && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

            lastProgrammaticScale = target
            programmaticScaleAt = Date()
            isApplyingAutoFit = true
            pdfView.autoScales = false
            allowSmallFitPageScale(target, mode: mode, in: pdfView)
            if shouldAnimate {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    pdfView.animator().scaleFactor = CGFloat(target)
                }
            } else {
                pdfView.scaleFactor = CGFloat(target)
            }
            isApplyingAutoFit = false
            if preservesScroll {
                restoreScrollAnchor(anchor, in: pdfView)
            }

            let zoomBinding = parent.$zoomScale
            DispatchQueue.main.async {
                if abs(zoomBinding.wrappedValue - target) > 0.002 {
                    zoomBinding.wrappedValue = target
                }
            }

            crispSettleTask?.cancel()
            crispSettleTask = Task { @MainActor [weak pdfView] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let pdfView else { return }
                pdfView.layoutDocumentView()
                pdfView.documentView?.setNeedsDisplay(pdfView.documentView?.bounds ?? .zero)
            }
        }

        func applyOpenZoomIfNeeded(to pdfView: PDFView) {
            guard needsOpenZoom,
                  pdfView.bounds.width > 40,
                  pdfView.bounds.height > 40,
                  let page = pdfView.currentPage ?? pdfView.document?.page(at: 0) else { return }
            var scale = parent.zoomScale
            var resolvedMode = parent.zoomMode
            if let options = parent.openZoom {
                let size = Self.displayedSize(of: page, in: pdfView)
                switch size.width > size.height ? options.landscape : options.portrait {
                case .fitWidth:
                    resolvedMode = .fitWidth
                case .fitHeight:
                    resolvedMode = .fitPage
                case .oneHundredPercent:
                    scale = 1
                    resolvedMode = .custom
                case .originalSize:
                    resolvedMode = .custom
                    if let screen = pdfView.window?.screen ?? NSScreen.main,
                       let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                        let widthMM = CGDisplayScreenSize(number.uint32Value).width
                        scale = widthMM > 0 ? Double(screen.frame.width / widthMM * 25.4 / 72) : 1
                    } else {
                        scale = 1
                    }
                }
            }
            updateReadingLayout(for: resolvedMode, in: pdfView)
            if resolvedMode.isFitMode {
                guard let metrics = computeFitMetrics(for: pdfView, page: page) else { return }
                scale = (resolvedMode == .fitWidth) ? metrics.fitWidthScale : metrics.fitHeightScale
            }
            needsOpenZoom = false
            let target = resolvedMode == .fitPage ? scale : AutoFitCalculator.clampScale(scale)
            lastFittedViewportSize = pdfView.bounds.size
            lastFittedPageSize = Self.displayedSize(of: page, in: pdfView)
            lastObservedZoomMode = resolvedMode
            lastProgrammaticScale = target
            programmaticScaleAt = Date()
            isApplyingAutoFit = true
            pdfView.autoScales = false
            allowSmallFitPageScale(target, mode: resolvedMode, in: pdfView)
            pdfView.scaleFactor = CGFloat(target)
            isApplyingAutoFit = false
            let zoom = parent.$zoomScale
            let mode = parent.$zoomMode
            let applied = parent.onOpenZoomApplied
            let actualScale = Double(pdfView.scaleFactor)
            DispatchQueue.main.async {
                mode.wrappedValue = resolvedMode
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
            guard !isApplyingAutoFit, let pdfView = notification.object as? PDFView,
                  let doc = pdfView.document,
                  let page = pdfView.currentPage else { return }
            reportFitMetricsIfNeeded(from: pdfView)
            if parent.zoomMode.isFitMode && !needsOpenZoom {
                let pageSize = Self.displayedSize(of: page, in: pdfView)
                if parent.zoomMode == .fitPage
                    || abs(pageSize.width - lastFittedPageSize.width) >= 1.0
                    || abs(pageSize.height - lastFittedPageSize.height) >= 1.0 {
                    applyAutoFitIfNeeded(to: pdfView, animated: false, restoreAnchor: false)
                }
            }
            let index = doc.index(for: page)
            if parent.currentPageIndex != index {
                DispatchQueue.main.async { [weak pdfView] in
                    guard pdfView?.currentPage === page else { return }
                    self.parent.currentPageIndex = index
                }
            }
        }

        @objc func handleFrameChange(_ notification: Notification) {
            guard !isApplyingAutoFit, let pdfView = notification.object as? PDFView else { return }
            let newSize = pdfView.bounds.size
            guard newSize.width > 40, newSize.height > 40 else { return }
            if needsOpenZoom {
                applyOpenZoomIfNeeded(to: pdfView)
                reportFitMetricsIfNeeded(from: pdfView)
                return
            }
            reportFitMetricsIfNeeded(from: pdfView)
            if parent.zoomMode.isFitMode && viewportNeedsRefit(for: pdfView) {
                applyAutoFitIfNeeded(to: pdfView, animated: false, restoreAnchor: true)
            }
        }

        @objc func handleSelectionChange(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView else { return }
            parent.onSelectionChanged?(pdfView.currentSelection)
        }

        @objc func handleScaleChange(_ notification: Notification) {
            guard !isApplyingAutoFit, !needsOpenZoom, let pdfView = notification.object as? PDFView else { return }
            let actualScale = Double(pdfView.scaleFactor)
            if let lastProg = lastProgrammaticScale, abs(actualScale - lastProg) < 0.01 {
                return
            }
            if let at = programmaticScaleAt, Date().timeIntervalSince(at) < 0.30,
               let lastProg = lastProgrammaticScale, abs(actualScale - lastProg) < 0.08 {
                return
            }
            let scale = AutoFitCalculator.clampScale(actualScale)
            if abs(parent.zoomScale - scale) > 0.015 || parent.zoomMode != .custom {
                lastProgrammaticScale = nil
                DispatchQueue.main.async {
                    self.parent.zoomMode = .custom
                    self.parent.zoomScale = scale
                }
            }
        }
    }
}

public final class InteractivePDFView: PDFView {
    weak var coordinator: PDFCanvasView.Coordinator?
    var isActivePane = false {
        didSet {
            if isActivePane && !oldValue { focusForReading() }
        }
    }
    var interactionMode: PDFInteractionMode = .browse
    var inkColor: NSColor = .systemBlue
    var cursorColor: NSColor = .systemYellow
    var brushSize: CGFloat = 2.5
    var pendingPlacementImage: NSImage?

    private struct AnnotationDragSession {
        let annotation: PDFAnnotation
        let sourcePage: PDFPage
        let sourcePageIndex: Int
        let originalBounds: CGRect
        var currentPage: PDFPage
        let pointerOffsetInPage: CGPoint
        let startViewPoint: CGPoint
        let mouseDownEvent: NSEvent
        var hasExceededDragThreshold: Bool = false
    }

    private var activeStrokePoints: [CGPoint] = []
    private weak var activeInkPage: PDFPage?
    private var liveStrokeLayer: CAShapeLayer?
    private var cursorBadgeLayer: CAShapeLayer?
    private var livePreviewImageLayer: CALayer?
    private var cursorTrackingArea: NSTrackingArea?
    private var activeAnnotationDrag: AnnotationDragSession?
    private var dragSelectionLayer: CAShapeLayer?
    private var annotationSnapGuides: CAShapeLayer?
    private weak var hoveredTextBox: PDFAnnotation?
    private var activeTextBoxResize: TextBoxResize?
    private var pendingTextBoxPlacement: (page: PDFPage, pagePoint: CGPoint, viewPoint: CGPoint)?
    private var pendingTextCaret: (page: PDFPage, point: CGPoint)?

    private struct TextBoxResize {
        let annotation: PDFAnnotation
        let page: PDFPage
        let handle: PDFTextBoxResizeHandle
        let original: CGRect
        let startPoint: CGPoint
        let wasManual: Bool
        var proposed: CGRect
    }

    fileprivate func positionTextBoxGrips() {
        let annotation = activeAnnotationDrag?.annotation ?? activeTextBoxResize?.annotation ?? editingAnnotation ?? hoveredTextBox
        guard [.browse, .freeText].contains(interactionMode), document?.isEncrypted == false,
              let annotation, annotation.type == "FreeText",
              let page = annotation.page, page.document === document else {
            coordinator?.hideTextBoxResizeGrips()
            return
        }
        guard let overlay = coordinator?.overlay(for: page) else {
            coordinator?.hideTextBoxResizeGrips()
            return
        }
        coordinator?.hideTextBoxResizeGrips(except: page)
        let bounds = activeTextBoxResize?.proposed ?? annotation.bounds
        for handle in PDFTextBoxResizeHandle.allCases {
            let grip = overlay.resizeGrip(for: handle) {
                let grip = PDFTextBoxResizeGrip(handle: handle)
                grip.onMouseDown = { [weak self] event in self?.beginTextBoxResize(handle, event: event) }
                grip.onMouseDragged = { [weak self] event in self?.dragTextBoxResize(event) }
                grip.onMouseUp = { [weak self] event in self?.endTextBoxResize(event) }
                return grip
            }
            let pointInPDFView = convert(handle.position(in: bounds), from: page)
            let point = overlay.convert(pointInPDFView, from: self)
            let frame = CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)
            let frameChanged = grip.frame != frame
            let wasHidden = grip.isHidden
            if frameChanged { grip.frame = frame }
            grip.isHidden = false
            if frameChanged || wasHidden {
                overlay.window?.invalidateCursorRects(for: grip)
            }
        }
    }

    private func beginTextBoxResize(_ handle: PDFTextBoxResizeHandle, event: NSEvent) {
        guard let annotation = editingAnnotation ?? hoveredTextBox, let page = annotation.page,
              document?.isEncrypted == false else { return }
        let original = annotation.bounds
        let wasManual = PDFFreeTextStyle.isManuallySized(annotation)
        if event.clickCount == 2, wasManual {
            coordinator?.parent.onTextBoxResized?(annotation, original, wasManual, false)
            resumeTextEditingIfNeeded(annotation)
            updateInlineTextGeometry()
            positionTextBoxGrips()
            return
        }
        let startPoint = convert(convert(event.locationInWindow, from: nil), to: page)
        activeTextBoxResize = TextBoxResize(
            annotation: annotation, page: page, handle: handle, original: original,
            startPoint: startPoint, wasManual: wasManual, proposed: original
        )
    }

    private func dragTextBoxResize(_ event: NSEvent) {
        guard var resize = activeTextBoxResize else { return }
        let point = convert(convert(event.locationInWindow, from: nil), to: resize.page)
        let resizedBounds = resize.handle.resizedBounds(
            resize.original, delta: CGPoint(x: point.x - resize.startPoint.x, y: point.y - resize.startPoint.y),
            within: resize.page.bounds(for: displayBox)
        )
        let font = resize.annotation.font ?? NSFont.systemFont(ofSize: 15)
        resize.proposed = PDFFreeTextStyle.sizedBounds(
            text: editingAnnotation === resize.annotation
                ? inlineTextView?.string ?? resize.annotation.contents ?? ""
                : resize.annotation.contents ?? "",
            font: font,
            alignment: resize.annotation.alignment,
            baseBounds: resizedBounds,
            isManuallySized: true,
            pageBounds: resize.page.bounds(for: displayBox)
        )
        activeTextBoxResize = resize
        updateDragSelectionLayer(around: convert(resize.proposed, from: resize.page))
        updateInlineTextGeometry()
        positionTextBoxGrips()
    }

    private func endTextBoxResize(_ event: NSEvent) {
        guard activeTextBoxResize != nil else { return }
        dragTextBoxResize(event)
        guard let resize = activeTextBoxResize else { return }
        activeTextBoxResize = nil
        clearDragSelectionLayer()
        if resize.proposed != resize.original {
            resize.annotation.bounds = resize.proposed
            coordinator?.parent.onTextBoxResized?(resize.annotation, resize.original, resize.wasManual, true)
            resumeTextEditingIfNeeded(resize.annotation)
            if editingAnnotation === resize.annotation {
                updateInlineTextGeometry()
            }
        }
        positionTextBoxGrips()
    }

    private func resumeTextEditingIfNeeded(_ annotation: PDFAnnotation) {
        guard editingAnnotation === annotation,
              let page = annotation.page,
              let document,
              page.document === document else { return }
        coordinator?.parent.onFreeTextAnnotationTapped?(annotation, document.index(for: page))
    }

    private var stickyNotePopover: NSPopover?

    private func editStickyNote(_ annotation: PDFAnnotation? = nil, at point: CGPoint, on page: PDFPage) {
        guard let parent = coordinator?.parent, let document, !document.isEncrypted else { return }
        stickyNotePopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: StickyNoteEditor(
            initialText: annotation?.contents ?? "",
            tint: Color(nsColor: annotation?.color ?? parent.inkColor),
            onCancel: { [weak popover] in popover?.close() },
            onDone: { [weak self, weak popover] text in
                guard let self, let parent = coordinator?.parent else { return }
                if let annotation {
                    parent.onStickyNoteEdited?(annotation, text)
                } else {
                    parent.onStickyNoteRequested?(point, document.index(for: page), text)
                }
                popover?.close()
            }
        ))
        stickyNotePopover = popover
        let anchor = convert(point, from: page)
        popover.show(relativeTo: CGRect(x: anchor.x - 3, y: anchor.y - 3, width: 6, height: 6), of: self, preferredEdge: .maxX)
    }

    private weak var editingAnnotation: PDFAnnotation?
    private var inlineTextContainer: NSView?
    private var inlineTextView: NSTextView?
    private var inlineTextStyle: PDFFreeTextStyle?

    private static let supportedImageDragTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        .png,
        .tiff,
        NSPasteboard.PasteboardType("public.jpeg"),
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("public.image")
    ]

    public override func layout() {
        super.layout()
        updateInlineTextGeometry()
        positionTextBoxGrips()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusForReading()
    }

    private func focusForReading() {
        guard isActivePane, window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, isActivePane, !isHiddenOrHasHiddenAncestor,
                  let window, window.attachedSheet == nil else { return }
            // A clicked field keeps its responder when sidebar layout or search state changes.
            if let text = window.firstResponder as? NSTextView, text.isEditable { return }
            if let responder = window.firstResponder as? NSView,
               responder === self || responder.isDescendant(of: self) { return }
            window.makeFirstResponder(self)
        }
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let original = super.menu(for: event)
        guard document != nil, coordinator?.parent.onFitPage != nil else { return original }
        let menu = original?.copy() as? NSMenu ?? NSMenu()
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let width = menu.addItem(withTitle: "Fit Page to Width", action: #selector(fitContextMenuWidth), keyEquivalent: "")
        width.target = self
        let height = menu.addItem(withTitle: "Fit Page to Height", action: #selector(fitContextMenuHeight), keyEquivalent: "")
        height.target = self
        if let items = coordinator?.parent.textBoxContextMenuItems?(), !items.isEmpty {
            menu.addItem(.separator())
            for item in items { menu.addItem(item) }
        }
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
        if [.browse, .redact, .eraseInk].contains(interactionMode) {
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
        guard ![.browse, .redact, .eraseInk].contains(interactionMode) else {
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
        if interactionMode == .redact {
            NSCursor.crosshair.set()
            return
        }
        if [.browse, .freeText].contains(interactionMode), let page = page(for: viewPoint, nearest: false) {
            let hit = page.annotation(at: convert(viewPoint, to: page))
            if hit?.type == "FreeText" {
                hoveredTextBox = hit
            } else if let box = hoveredTextBox, box.page === page,
                      convert(box.bounds, from: page).insetBy(dx: -8, dy: -8).contains(viewPoint) {
                // Keep the edge handles available just outside the annotation.
            } else {
                hoveredTextBox = nil
            }
        } else {
            hoveredTextBox = nil
        }
        positionTextBoxGrips()
        if activeAnnotationDrag == nil,
           interactionMode == .browse || interactionMode == .freeText || interactionMode == .stickyNote,
           let grip = hitTest(viewPoint) as? PDFTextBoxResizeGrip {
            grip.setResizeCursor()
            return
        }
        if activeAnnotationDrag == nil,
           interactionMode == .browse || interactionMode == .freeText || interactionMode == .stickyNote,
           let page = page(for: viewPoint, nearest: false),
           PDFDocumentEngine.movableAnnotation(at: convert(viewPoint, to: page), on: page) != nil {
            NSCursor.openHand.set()
        }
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

    fileprivate func updateInlineTextGeometry(in overlay: RedactionOverlay? = nil) {
        guard let annotation = editingAnnotation, let page = annotation.page,
              let container = inlineTextContainer, let textView = inlineTextView,
              let style = inlineTextStyle else { return }
        if let overlay, overlay.page !== page { return }
        guard let host = overlay ?? coordinator?.overlay(for: page) ?? documentView else { return }
        let textBounds = activeTextBoxResize.flatMap { $0.annotation === annotation ? $0.proposed : nil }
            ?? annotation.bounds
        let frameInPDFView = convert(textBounds, from: page)
        let frame = host.convert(frameInPDFView, from: self)
        if container.superview !== host {
            (container.superview as? RedactionOverlay)?.setInlineTextEditor(nil)
            host.addSubview(container)
            (host as? RedactionOverlay)?.setInlineTextEditor(container)
        }
        if container.frame != frame { container.frame = frame }
        if textView.frame != container.bounds { textView.frame = container.bounds }
        // PDFKit scales page-overlay content with the page, so editor metrics stay in page points.
        let font = style.buildNSFont(scale: 1)
        if textView.font != font { textView.font = font }
        let inset = NSSize(
            width: PDFFreeTextStyle.textContainerInsetX,
            height: PDFFreeTextStyle.textContainerInsetY
        )
        if textView.textContainerInset != inset { textView.textContainerInset = inset }
        textView.textContainer?.lineFragmentPadding = PDFFreeTextStyle.lineFragmentPadding
        textView.textContainer?.lineBreakMode = .byCharWrapping
        positionTextBoxGrips()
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
            clearInlineTextEditor()
            return
        }

        let isNewSession = (editingAnnotation !== annotation)
        if let prev = editingAnnotation, prev !== annotation {
            prev.shouldDisplay = true
        }
        editingAnnotation = annotation
        if annotation.shouldDisplay { annotation.shouldDisplay = false }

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
            tv.isVerticallyResizable = false
            tv.isHorizontallyResizable = false
            tv.textContainerInset = NSSize(
                width: PDFFreeTextStyle.textContainerInsetX,
                height: PDFFreeTextStyle.textContainerInsetY
            )
            tv.textContainer?.lineFragmentPadding = PDFFreeTextStyle.lineFragmentPadding
            tv.textContainer?.lineBreakMode = .byCharWrapping
            tv.textContainer?.widthTracksTextView = true
            tv.autoresizingMask = [.width, .height]
            tv.delegate = coordinator
            newContainer.addSubview(tv)

            inlineTextContainer = newContainer
            inlineTextView = tv
            container = newContainer
            textView = tv
        }

        inlineTextStyle = style
        container.layer?.backgroundColor = style.fillColor.cgColor

        coordinator?.isUpdatingInlineText = true
        if textView.string != text {
            textView.string = text
        }
        updateInlineTextGeometry(in: coordinator?.overlay(for: page))
        textView.textColor = style.textColor.nsColor
        textView.alignment = style.alignment
        textView.insertionPointColor = style.textColor.nsColor
        coordinator?.isUpdatingInlineText = false

        if isNewSession {
            window?.makeFirstResponder(textView)
            if let pending = pendingTextCaret, pending.page === page {
                let pointInPDFView = convert(pending.point, from: page)
                let pointInTextView = textView.convert(pointInPDFView, from: self)
                let index = textView.characterIndexForInsertion(at: pointInTextView)
                let location = max(0, min(index, (textView.string as NSString).length))
                textView.setSelectedRange(NSRange(location: location, length: 0))
                pendingTextCaret = nil
            } else {
                textView.setSelectedRange(NSRange(location: 0, length: 0))
            }
        }
    }

    private func clearInlineTextEditor() {
        editingAnnotation?.shouldDisplay = true
        editingAnnotation = nil
        (inlineTextContainer?.superview as? RedactionOverlay)?.setInlineTextEditor(nil)
        inlineTextContainer?.removeFromSuperview()
        inlineTextContainer = nil
        inlineTextView = nil
        inlineTextStyle = nil
        positionTextBoxGrips()
    }

    // MARK: - Mouse / Trackpad Annotation Interaction

    public override func mouseDown(with event: NSEvent) {
        pendingTextBoxPlacement = nil
        pendingTextCaret = nil
        let viewPoint = convert(event.locationInWindow, from: nil)
        if let container = inlineTextContainer,
           let host = container.superview,
           !host.convert(container.frame, to: self).contains(viewPoint) {
            coordinator?.parent.onFreeTextEditingEnded?()
            clearInlineTextEditor()
        }
        guard let page = page(for: viewPoint, nearest: true),
              let doc = document else {
            super.mouseDown(with: event)
            return
        }
        let pagePoint = convert(viewPoint, to: page)
        let pageIndex = doc.index(for: page)

        if [.browse, .stickyNote].contains(interactionMode),
           event.clickCount == 2, let note = page.annotation(at: pagePoint), note.type == "Text" {
            editStickyNote(note, at: pagePoint, on: page)
            return
        }

        switch interactionMode {
        case .browse:
            if event.clickCount == 2,
               let hit = page.annotation(at: pagePoint),
               hit.type == "FreeText" {
                pendingTextCaret = (page, pagePoint)
                coordinator?.parent.onFreeTextAnnotationTapped?(hit, pageIndex)
                return
            }
            if event.clickCount == 1,
               let hit = PDFDocumentEngine.movableAnnotation(at: pagePoint, on: page) {
                beginAnnotationDrag(hit, on: page, pageIndex: pageIndex, pagePoint: pagePoint, viewPoint: viewPoint, event: event)
                return
            }
            super.mouseDown(with: event)
        case .highlight, .underline, .strikeOut:
            super.mouseDown(with: event)
        case .stickyNote:
            if event.clickCount == 1,
               let hit = PDFDocumentEngine.movableAnnotation(at: pagePoint, on: page) {
                beginAnnotationDrag(hit, on: page, pageIndex: pageIndex, pagePoint: pagePoint, viewPoint: viewPoint, event: event)
                return
            }
            editStickyNote(at: pagePoint, on: page)
        case .freeText:
            if event.clickCount == 2,
               let hit = page.annotation(at: pagePoint),
               hit.type == "FreeText" {
                pendingTextCaret = (page, pagePoint)
                coordinator?.parent.onFreeTextAnnotationTapped?(hit, pageIndex)
                return
            }
            if event.clickCount == 1,
               let hit = PDFDocumentEngine.movableAnnotation(at: pagePoint, on: page) {
                beginAnnotationDrag(hit, on: page, pageIndex: pageIndex, pagePoint: pagePoint, viewPoint: viewPoint, event: event)
                return
            }
            if page.bounds(for: displayBox).contains(pagePoint) {
                pendingTextBoxPlacement = (page, pagePoint, viewPoint)
            }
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
        if pendingTextBoxPlacement != nil { return }
        if var drag = activeAnnotationDrag {
            let viewPoint = convert(event.locationInWindow, from: nil)
            if !drag.hasExceededDragThreshold {
                guard hypot(viewPoint.x - drag.startViewPoint.x, viewPoint.y - drag.startViewPoint.y) >= 3.0 else {
                    return
                }
                drag.hasExceededDragThreshold = true
            }
            NSCursor.closedHand.set()

            let targetPage = page(for: viewPoint, nearest: true) ?? drag.currentPage
            let pagePoint = convert(viewPoint, to: targetPage)
            let desiredOrigin = CGPoint(
                x: pagePoint.x - drag.pointerOffsetInPage.x,
                y: pagePoint.y - drag.pointerOffsetInPage.y
            )
            let pageBounds = targetPage.bounds(for: displayBox)
            let proposed = CGRect(origin: desiredOrigin, size: drag.originalBounds.size)
            let newBounds: CGRect
            if event.modifierFlags.contains(.option) {
                clearSnapGuides()
                newBounds = PDFDocumentEngine.clampedBounds(for: proposed.size, origin: proposed.origin, inside: pageBounds)
            } else {
                newBounds = snapAnnotation(proposed, excluding: drag.annotation, on: targetPage)
            }
            if targetPage !== drag.currentPage {
                drag.currentPage.removeAnnotation(drag.annotation)
                targetPage.addAnnotation(drag.annotation)
                drag.currentPage = targetPage
            }
            drag.annotation.bounds = newBounds
            activeAnnotationDrag = drag
            positionTextBoxGrips()

            updateDragSelectionLayer(around: convert(newBounds, from: targetPage))
            setNeedsDisplay(bounds)
            documentView?.setNeedsDisplay(documentView?.bounds ?? .zero)
            return
        }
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
        if let placement = pendingTextBoxPlacement {
            pendingTextBoxPlacement = nil
            let end = convert(event.locationInWindow, from: nil)
            if let document, placement.page.document === document, interactionMode == .freeText,
               hypot(end.x - placement.viewPoint.x, end.y - placement.viewPoint.y) < 5 {
                // Commit after the placement click ends so its mouse-up cannot hit the new editor.
                coordinator?.parent.onFreeTextRequested?(placement.pagePoint, document.index(for: placement.page))
            }
            return
        }
        if let drag = activeAnnotationDrag {
            activeAnnotationDrag = nil
            hoveredTextBox = drag.annotation.type == "FreeText" ? drag.annotation : nil
            positionTextBoxGrips()
            clearDragSelectionLayer()
            clearSnapGuides()
            if drag.hasExceededDragThreshold {
                NSCursor.openHand.set()
                let targetIndex = document?.index(for: drag.currentPage) ?? drag.sourcePageIndex
                coordinator?.parent.onAnnotationMoved?(
                    drag.annotation,
                    drag.sourcePageIndex,
                    drag.originalBounds,
                    targetIndex,
                    drag.annotation.bounds
                )
                return
            }
            if drag.annotation.type == "FreeText",
               (interactionMode == .browse || interactionMode == .freeText) {
                pendingTextCaret = (drag.sourcePage, convert(drag.startViewPoint, to: drag.sourcePage))
                coordinator?.parent.onFreeTextAnnotationTapped?(drag.annotation, drag.sourcePageIndex)
                return
            }
            if interactionMode == .stickyNote && drag.annotation.type != "Text" {
                let pagePoint = convert(drag.startViewPoint, to: drag.sourcePage)
                editStickyNote(at: pagePoint, on: drag.sourcePage)
                return
            }
            super.mouseDown(with: drag.mouseDownEvent)
            super.mouseUp(with: event)
            return
        }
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
        if activeTextBoxResize != nil {
            activeTextBoxResize = nil
            clearDragSelectionLayer()
            updateInlineTextGeometry()
            positionTextBoxGrips()
            return
        }
        coordinator?.parent.onEscapePressed?()
    }

    private func beginAnnotationDrag(
        _ annotation: PDFAnnotation,
        on page: PDFPage,
        pageIndex: Int,
        pagePoint: CGPoint,
        viewPoint: CGPoint,
        event: NSEvent
    ) {
        activeAnnotationDrag = AnnotationDragSession(
            annotation: annotation,
            sourcePage: page,
            sourcePageIndex: pageIndex,
            originalBounds: annotation.bounds,
            currentPage: page,
            pointerOffsetInPage: CGPoint(
                x: pagePoint.x - annotation.bounds.minX,
                y: pagePoint.y - annotation.bounds.minY
            ),
            startViewPoint: viewPoint,
            mouseDownEvent: event
        )
        positionTextBoxGrips()
    }

    private func updateDragSelectionLayer(around rect: CGRect) {
        wantsLayer = true
        let outline: CAShapeLayer
        if let existing = dragSelectionLayer {
            outline = existing
        } else {
            let created = CAShapeLayer()
            created.fillColor = NSColor.clear.cgColor
            created.strokeColor = NSColor.controlAccentColor.cgColor
            created.lineWidth = 1.5
            created.lineDashPattern = [4, 3]
            created.zPosition = 997
            layer?.addSublayer(created)
            dragSelectionLayer = created
            outline = created
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outline.path = CGPath(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerWidth: 3, cornerHeight: 3, transform: nil)
        CATransaction.commit()
    }

    private func clearDragSelectionLayer() {
        dragSelectionLayer?.removeFromSuperlayer()
        dragSelectionLayer = nil
    }

    private func snapAnnotation(_ proposed: CGRect, excluding annotation: PDFAnnotation, on page: PDFPage) -> CGRect {
        let pageBounds = page.bounds(for: displayBox)
        let targets = [pageBounds] + page.annotations.filter { $0 !== annotation }.map(\.bounds)
        let threshold = 6 / max(scaleFactor, 0.01)

        func nearest(_ edges: [CGFloat], among coordinates: [CGFloat]) -> (delta: CGFloat, coordinate: CGFloat)? {
            var match: (CGFloat, CGFloat)?
            for coordinate in coordinates {
                for edge in edges {
                    let delta = coordinate - edge
                    if abs(delta) <= threshold, match == nil || abs(delta) < abs(match?.0 ?? 0) {
                        match = (delta, coordinate)
                    }
                }
            }
            return match
        }

        let x = nearest([proposed.minX, proposed.midX, proposed.maxX], among: targets.flatMap { [$0.minX, $0.midX, $0.maxX] })
        let y = nearest([proposed.minY, proposed.midY, proposed.maxY], among: targets.flatMap { [$0.minY, $0.midY, $0.maxY] })
        let origin = CGPoint(x: proposed.minX + (x?.delta ?? 0), y: proposed.minY + (y?.delta ?? 0))
        let snapped = PDFDocumentEngine.clampedBounds(for: proposed.size, origin: origin, inside: pageBounds)
        let path = CGMutablePath()
        if let x, abs(snapped.minX - origin.x) < 0.01 {
            path.move(to: convert(CGPoint(x: x.coordinate, y: pageBounds.minY), from: page))
            path.addLine(to: convert(CGPoint(x: x.coordinate, y: pageBounds.maxY), from: page))
        }
        if let y, abs(snapped.minY - origin.y) < 0.01 {
            path.move(to: convert(CGPoint(x: pageBounds.minX, y: y.coordinate), from: page))
            path.addLine(to: convert(CGPoint(x: pageBounds.maxX, y: y.coordinate), from: page))
        }
        if path.isEmpty {
            clearSnapGuides()
        } else {
            wantsLayer = true
            let guides = annotationSnapGuides ?? CAShapeLayer()
            if annotationSnapGuides == nil {
                guides.strokeColor = NSColor.controlAccentColor.cgColor
                guides.lineWidth = 1
                guides.lineDashPattern = [4, 3]
                guides.zPosition = 997
                layer?.addSublayer(guides)
                annotationSnapGuides = guides
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guides.path = path
            CATransaction.commit()
        }
        return snapped
    }

    private func clearSnapGuides() {
        annotationSnapGuides?.removeFromSuperlayer()
        annotationSnapGuides = nil
    }

    private func ensureLiveStrokeLayer(startingAt viewPoint: CGPoint) {
        wantsLayer = true
        let layer = CAShapeLayer()
        layer.strokeColor = (interactionMode == .redact ? NSColor.labelColor : inkColor).cgColor
        layer.fillColor = NSColor.clear.cgColor
        layer.lineWidth = interactionMode == .ink ? brushSize * scaleFactor : 2.5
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

enum PDFTextBoxResizeHandle: CaseIterable {
    case left, right, bottomRight

    func position(in bounds: CGRect) -> CGPoint {
        switch self {
        case .left: CGPoint(x: bounds.minX, y: bounds.midY)
        case .right: CGPoint(x: bounds.maxX, y: bounds.midY)
        case .bottomRight: CGPoint(x: bounds.maxX, y: bounds.minY)
        }
    }

    func resizedBounds(_ original: CGRect, delta: CGPoint, within page: CGRect) -> CGRect {
        let minWidth = min(50, original.width)
        let minHeight = min(24, original.height)
        let left = self == .left ? max(page.minX, min(original.maxX - minWidth, original.minX + delta.x)) : original.minX
        let right = self == .left ? original.maxX : min(page.maxX, max(original.minX + minWidth, original.maxX + delta.x))
        let bottom = self == .bottomRight
            ? max(page.minY, min(original.maxY - minHeight, original.minY + delta.y))
            : original.minY
        return CGRect(x: left, y: bottom, width: right - left, height: original.maxY - bottom)
    }
}

private final class PDFTextBoxResizeGrip: NSView {
    let handle: PDFTextBoxResizeHandle
    var onMouseDown: ((NSEvent) -> Void)?
    var onMouseDragged: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    private var trackingArea: NSTrackingArea?

    private var cursor: NSCursor {
        handle == .bottomRight ? .crosshair : .resizeLeftRight
    }

    init(handle: PDFTextBoxResizeHandle) {
        self.handle = handle
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }

    func setResizeCursor() { cursor.set() }

    override func cursorUpdate(with event: NSEvent) { setResizeCursor() }
    override func mouseEntered(with event: NSEvent) { setResizeCursor() }
    override func mouseMoved(with event: NSEvent) { setResizeCursor() }

    override func mouseDown(with event: NSEvent) { onMouseDown?(event) }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?(event) }
    override func mouseUp(with event: NSEvent) { onMouseUp?(event) }

    override func draw(_ dirtyRect: NSRect) {
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 3, dy: 3))
        NSColor.controlAccentColor.setFill()
        dot.fill()
        NSColor.white.setStroke()
        dot.lineWidth = 1
        dot.stroke()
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
            (pdfView as? InteractivePDFView)?.positionTextBoxGrips()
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

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        let hitsEditor = inlineTextEditor.map { !$0.isHidden && $0.frame.contains(local) } ?? false
        let hitsResizeGrip = textBoxResizeGrips.values.contains {
            !$0.isHidden && $0.frame.contains(local)
        }
        if hitsEditor || hitsResizeGrip {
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


private struct StickyNoteEditor: View {
    @State private var text: String
    @FocusState private var isFocused: Bool
    let tint: Color
    var onCancel: () -> Void
    var onDone: (String) -> Void

    init(initialText: String, tint: Color, onCancel: @escaping () -> Void, onDone: @escaping (String) -> Void) {
        _text = State(initialValue: initialText)
        self.tint = tint
        self.onCancel = onCancel
        self.onDone = onDone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sticky Note").font(.headline)
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 95)
                .background(tint.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                .focused($isFocused)
                .accessibilityLabel("Sticky Note Text")
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Done") { onDone(text) }.keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 290)
        .onAppear { isFocused = true }
    }
}
