import AppKit
import PDFKit
import PreviewCore
import SwiftUI

/// An extra item in the menu of selected text, supplied by the app.
public struct PDFSelectionAction {
    public let title: String
    public let perform: (PDFSelection) -> Void

    public init(title: String, perform: @escaping (PDFSelection) -> Void) {
        self.title = title
        self.perform = perform
    }
}

/// Native PDFKit canvas supporting Preview-style reading, ink drawing, click annotations,
/// armed text-markup selection, and direct drag-and-drop image insertion onto pages.
public struct PDFCanvasView: NSViewRepresentable {
    @Environment(\.documentTopInset) private var topInset
    public let document: PDFDocument?
    @Binding public var currentPageIndex: Int
    @Binding public var zoomScale: Double
    @Binding public var zoomMode: TabZoomMode
    public var displayMode: PDFDisplayMode
    public var interactionMode: PDFInteractionMode
    public var inkColor: NSColor
    public var brushSize: CGFloat
    public var eraserMode: PDFEraserMode
    public var eraserSize: CGFloat
    public var cursorColor: NSColor
    public var canvasBackgroundColor: NSColor?
    public var usesDarkPages: Bool
    /// Goes up when the reader switches dark pages, which is the only switch that gets a wave.
    public var darkPagesRevision: Int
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
    public var onToggleBookmark: ((PDFPage) -> Void)?
    /// Called when the reader picks a layout in PDFKit's own context menu.
    public var onDisplayModeChanged: ((PDFDisplayMode) -> Void)?
    let isFocused: Bool
    public var onDocumentClick: (() -> Void)?

    public var textBoxEditing: TextBoxController.EditingSession?
    public var selectedTextBoxes: [PDFAnnotation]
    public var selectedImageAnnotation: PDFAnnotation?
    public var imageObjectSession: ImageObjectController.ActiveSession?
    public var imageObjectPhase: ImageObjectController.Phase
    public var pendingPlacementImage: NSImage?

    /// A link to another file, with the page it names. The app decides whether it may open.
    public var onOpenFileLink: ((URL, Int?) -> Void)?
    public var onCopyWithSource: ((PDFSelection) -> Void)?
    public var selectionActions: [PDFSelectionAction]
    public var onSelectionChanged: ((PDFSelection?) -> Void)?
    public var onMarkupSelectionCompleted: ((PDFSelection, PDFAnnotationSubtype) -> Void)?
    public var onInkStrokeCompleted: (([CGPoint], Int) -> Void)?
    public var onShapeCompleted: ((PDFShape, CGPoint, CGPoint, Int) -> Void)?
    public var onEraseInk: ((CGPoint, Int) -> Void)?
    public var onInkEraseSessionCompleted: ((Int, [PDFAnnotation], [PDFAnnotation]) -> Void)?
    public var redactions: [PDFRedaction]
    public var onMarkRedaction: ((PDFRedaction) -> Void)?
    public var onStickyNoteEdited: ((PDFAnnotation, String) -> Void)?
    public var onStickyNoteDeleted: ((PDFAnnotation) -> Void)?
    public var onStickyNoteRequested: ((CGPoint, Int, String) -> Void)?
    public var onFreeTextRequested: ((CGRect, Int, PDFDisplayBox) -> Void)?
    public var onFreeTextAnnotationTapped: ((PDFAnnotation, Int, PDFDisplayBox) -> Void)?
    public var onFreeTextTextChanged: ((String) -> Void)?
    public var onFreeTextEditingEnded: (() -> Void)?
    public var onSignaturePlacementRequested: ((CGPoint, Int) -> Void)?
    public var onImagePlacementRequested: ((CGPoint, Int) -> Void)?
    public var onImageDropped: ((NSImage, Int, CGRect) -> Void)?
    public var onImagePasteRequested: (([ImagePastePayload], Int, CGPoint) -> Void)?
    public var onImagePasteBlocked: ((String) -> Void)?
    public var onImageObjectSelected: ((PDFAnnotation?) -> Void)?
    public var onImageObjectDelete: ((PDFAnnotation) -> Void)?
    public var onImageObjectRotate90: ((PDFAnnotation, Bool) -> Void)?
    public var onImageObjectResetCrop: ((PDFAnnotation) -> Void)?
    public var onImageObjectTransformBegin: ((ImageObjectController.TransformKind, PDFAnnotation) -> Void)?
    public var onImageObjectCropBegin: ((PDFAnnotation) -> Void)?
    public var onImageObjectDraftUpdated: ((ImageObjectDraft, PDFPage) -> Void)?
    public var onImageObjectCommit: (() -> Void)?
    public var onImageObjectCancel: (() -> Void)?
    public var onImageObjectNudge: ((PDFAnnotation, CGPoint) -> Void)?
    public var onSearchMatchCountChanged: ((Int) -> Void)?
    public var onEscapePressed: (() -> Void)?
    public var onFitMetricsChanged: ((PDFZoomFitMetrics) -> Void)?
    public var onTextBoxChanged: ((PDFAnnotation, CGRect?, PDFPage, PDFDisplayBox) -> Void)?
    public var onTextBoxDraftResized: ((CGRect) -> Void)?
    public var onTextBoxSelectionChanged: ((PDFAnnotation?, Bool) -> Void)?
    public var onAnnotationMoved: ((PDFAnnotation, Int, CGRect, Int, CGRect) -> Void)?
    /// The reader typed in a form field, or changed a checkbox or a choice. PDFKit has already updated the document.
    public var onFormChanged: (() -> Void)?
    public var onViewRegistered: ((InteractivePDFView?) -> Void)?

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
        eraserMode: PDFEraserMode = .stroke,
        eraserSize: CGFloat = CGFloat(PDFEraserPreferences.defaultSize),
        canvasBackgroundColor: NSColor? = nil,
        usesDarkPages: Bool = false,
        darkPagesRevision: Int = 0,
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
        onToggleBookmark: ((PDFPage) -> Void)? = nil,
        onDisplayModeChanged: ((PDFDisplayMode) -> Void)? = nil,
        textBoxEditing: TextBoxController.EditingSession? = nil,
        selectedTextBoxes: [PDFAnnotation] = [],
        selectedImageAnnotation: PDFAnnotation? = nil,
        imageObjectSession: ImageObjectController.ActiveSession? = nil,
        imageObjectPhase: ImageObjectController.Phase = .idle,
        pendingPlacementImage: NSImage? = nil,
        onOpenFileLink: ((URL, Int?) -> Void)? = nil,
        onCopyWithSource: ((PDFSelection) -> Void)? = nil,
        selectionActions: [PDFSelectionAction] = [],
        onSelectionChanged: ((PDFSelection?) -> Void)? = nil,
        onMarkupSelectionCompleted: ((PDFSelection, PDFAnnotationSubtype) -> Void)? = nil,
        onInkStrokeCompleted: (([CGPoint], Int) -> Void)? = nil,
        onShapeCompleted: ((PDFShape, CGPoint, CGPoint, Int) -> Void)? = nil,
        onEraseInk: ((CGPoint, Int) -> Void)? = nil,
        onInkEraseSessionCompleted: ((Int, [PDFAnnotation], [PDFAnnotation]) -> Void)? = nil,
        redactions: [PDFRedaction] = [],
        onMarkRedaction: ((PDFRedaction) -> Void)? = nil,
        onStickyNoteRequested: ((CGPoint, Int, String) -> Void)? = nil,
        onStickyNoteEdited: ((PDFAnnotation, String) -> Void)? = nil,
        onStickyNoteDeleted: ((PDFAnnotation) -> Void)? = nil,
        onFreeTextRequested: ((CGRect, Int, PDFDisplayBox) -> Void)? = nil,
        onFreeTextAnnotationTapped: ((PDFAnnotation, Int, PDFDisplayBox) -> Void)? = nil,
        onFreeTextTextChanged: ((String) -> Void)? = nil,
        onFreeTextEditingEnded: (() -> Void)? = nil,
        onSignaturePlacementRequested: ((CGPoint, Int) -> Void)? = nil,
        onImagePlacementRequested: ((CGPoint, Int) -> Void)? = nil,
        onImageDropped: ((NSImage, Int, CGRect) -> Void)? = nil,
        onImagePasteRequested: (([ImagePastePayload], Int, CGPoint) -> Void)? = nil,
        onImagePasteBlocked: ((String) -> Void)? = nil,
        onImageObjectSelected: ((PDFAnnotation?) -> Void)? = nil,
        onImageObjectDelete: ((PDFAnnotation) -> Void)? = nil,
        onImageObjectRotate90: ((PDFAnnotation, Bool) -> Void)? = nil,
        onImageObjectResetCrop: ((PDFAnnotation) -> Void)? = nil,
        onImageObjectTransformBegin: ((ImageObjectController.TransformKind, PDFAnnotation) -> Void)? = nil,
        onImageObjectCropBegin: ((PDFAnnotation) -> Void)? = nil,
        onImageObjectDraftUpdated: ((ImageObjectDraft, PDFPage) -> Void)? = nil,
        onImageObjectCommit: (() -> Void)? = nil,
        onImageObjectCancel: (() -> Void)? = nil,
        onImageObjectNudge: ((PDFAnnotation, CGPoint) -> Void)? = nil,
        onSearchMatchCountChanged: ((Int) -> Void)? = nil,
        onEscapePressed: (() -> Void)? = nil,
        onFitMetricsChanged: ((PDFZoomFitMetrics) -> Void)? = nil,
        onTextBoxChanged: ((PDFAnnotation, CGRect?, PDFPage, PDFDisplayBox) -> Void)? = nil,
        onTextBoxDraftResized: ((CGRect) -> Void)? = nil,
        onTextBoxSelectionChanged: ((PDFAnnotation?, Bool) -> Void)? = nil,
        onAnnotationMoved: ((PDFAnnotation, Int, CGRect, Int, CGRect) -> Void)? = nil,
        onFormChanged: (() -> Void)? = nil,
        onViewRegistered: ((InteractivePDFView?) -> Void)? = nil,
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
        self.eraserMode = eraserMode
        self.eraserSize = eraserSize
        self.canvasBackgroundColor = canvasBackgroundColor
        self.usesDarkPages = usesDarkPages
        self.darkPagesRevision = darkPagesRevision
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
        self.onToggleBookmark = onToggleBookmark
        self.onDisplayModeChanged = onDisplayModeChanged
        self.textBoxEditing = textBoxEditing
        self.selectedTextBoxes = selectedTextBoxes
        self.selectedImageAnnotation = selectedImageAnnotation
        self.imageObjectSession = imageObjectSession
        self.imageObjectPhase = imageObjectPhase
        self.pendingPlacementImage = pendingPlacementImage
        self.onOpenFileLink = onOpenFileLink
        self.onCopyWithSource = onCopyWithSource
        self.selectionActions = selectionActions
        self.onSelectionChanged = onSelectionChanged
        self.onMarkupSelectionCompleted = onMarkupSelectionCompleted
        self.onInkStrokeCompleted = onInkStrokeCompleted
        self.onShapeCompleted = onShapeCompleted
        self.onEraseInk = onEraseInk
        self.onInkEraseSessionCompleted = onInkEraseSessionCompleted
        self.redactions = redactions
        self.onMarkRedaction = onMarkRedaction
        self.onStickyNoteRequested = onStickyNoteRequested
        self.onStickyNoteEdited = onStickyNoteEdited
        self.onStickyNoteDeleted = onStickyNoteDeleted
        self.onFreeTextRequested = onFreeTextRequested
        self.onFreeTextAnnotationTapped = onFreeTextAnnotationTapped
        self.onFreeTextTextChanged = onFreeTextTextChanged
        self.onFreeTextEditingEnded = onFreeTextEditingEnded
        self.onSignaturePlacementRequested = onSignaturePlacementRequested
        self.onImagePlacementRequested = onImagePlacementRequested
        self.onImageDropped = onImageDropped
        self.onImagePasteRequested = onImagePasteRequested
        self.onImagePasteBlocked = onImagePasteBlocked
        self.onImageObjectSelected = onImageObjectSelected
        self.onImageObjectDelete = onImageObjectDelete
        self.onImageObjectRotate90 = onImageObjectRotate90
        self.onImageObjectResetCrop = onImageObjectResetCrop
        self.onImageObjectTransformBegin = onImageObjectTransformBegin
        self.onImageObjectCropBegin = onImageObjectCropBegin
        self.onImageObjectDraftUpdated = onImageObjectDraftUpdated
        self.onImageObjectCommit = onImageObjectCommit
        self.onImageObjectCancel = onImageObjectCancel
        self.onImageObjectNudge = onImageObjectNudge
        self.onSearchMatchCountChanged = onSearchMatchCountChanged
        self.onEscapePressed = onEscapePressed
        self.onFitMetricsChanged = onFitMetricsChanged
        self.onAnnotationMoved = onAnnotationMoved
        self.onFormChanged = onFormChanged
        self.onTextBoxChanged = onTextBoxChanged
        self.onTextBoxDraftResized = onTextBoxDraftResized
        self.onTextBoxSelectionChanged = onTextBoxSelectionChanged
        self.onViewRegistered = onViewRegistered
        self.isFocused = isFocused
        self.onDocumentClick = onDocumentClick
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> InteractivePDFView {
        context.coordinator.makePDFView()
    }

    public func updateNSView(_ pdfView: InteractivePDFView, context: Context) {
        pdfView.topInset = topInset
        context.coordinator.update(pdfView, from: self)
    }

    public static func dismantleNSView(_ pdfView: InteractivePDFView, coordinator: Coordinator) {
        coordinator.tearDown(pdfView)
    }
}
