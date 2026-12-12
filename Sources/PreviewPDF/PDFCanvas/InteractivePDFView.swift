import AppKit
import PDFKit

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

    var activeStrokePoints: [CGPoint] = []
    weak var activeInkPage: PDFPage?
    var liveStrokeLayer: CAShapeLayer?
    var cursorBadgeLayer: CAShapeLayer?
    var livePreviewImageLayer: CALayer?
    private var cursorTrackingArea: NSTrackingArea?
    var activeAnnotationDrag: AnnotationDragSession?
    var dragSelectionLayer: CAShapeLayer?
    var annotationSnapGuides: CAShapeLayer?
    var activeTextBoxResize: TextBoxResize?
    var pendingTextBoxPlacement: (page: PDFPage, viewPoint: CGPoint)?
    var pendingTextCaret: (page: PDFPage, point: CGPoint)?
    var consumesTextBoxDismissal = false
    var stickyNotePopover: NSPopover?
    var inlineTextEditor: TextBoxEditorView?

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

    public override func mouseMoved(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        updatePointerPreview(at: viewPoint)
        super.mouseMoved(with: event)
        if interactionMode == .redact {
            NSCursor.crosshair.set()
            return
        }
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
        updatePointerPreview(at: viewPoint)
        super.mouseEntered(with: event)
    }

    public override func mouseExited(with event: NSEvent) {
        cursorBadgeLayer?.isHidden = true
        hideLiveImagePreview()
        super.mouseExited(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if !handleTextBoxKeyDown(event) { super.keyDown(with: event) }
    }

    public override func mouseDown(with event: NSEvent) {
        if !handleAnnotationMouseDown(event) { super.mouseDown(with: event) }
    }

    public override func mouseDragged(with event: NSEvent) {
        if !handleAnnotationMouseDragged(event) { super.mouseDragged(with: event) }
    }

    public override func mouseUp(with event: NSEvent) {
        switch finishAnnotationGesture(event) {
        case .handled:
            break
        case .replay(let mouseDown):
            super.mouseDown(with: mouseDown)
            super.mouseUp(with: event)
        case .forward:
            super.mouseUp(with: event)
            finishTextMarkup()
        }
    }

    public override func cancelOperation(_ sender: Any?) {
        if !cancelTextBoxResize() { coordinator?.parent.onEscapePressed?() }
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if previewImageDrop(sender) { return .copy }
        return super.draggingEntered(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if previewImageDrop(sender) { return .copy }
        return super.draggingUpdated(sender)
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        hideLiveImagePreview()
        super.draggingExited(sender)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        completeImageDrop(sender) ?? super.performDragOperation(sender)
    }
}
