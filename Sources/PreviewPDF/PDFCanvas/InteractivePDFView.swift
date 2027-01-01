import AppKit
import PDFKit
import PreviewCore
import Synchronization

public final class InteractivePDFView: PDFView, NSMenuItemValidation {
    // PDFKit calls the page drawing hook from its tile workers.
    let usesDarkPages = Mutex(false)
    private(set) lazy var darkMarks = PDFDarkMarks(view: self)
    var pageAppearanceWave: PageAppearanceWave?
    var lastPageAppearanceGeneration = 0
    /// Zero outside a wave, so drawing a tile costs one atomic read more.
    let pageAppearanceWaveGeneration = Atomic<Int>(0)
    let pageAppearanceTiles = Mutex(PageAppearanceTiles())
    /// Tests replace this to check the switch without motion.
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Tests replace this to hold the wait open.
    var pageAppearanceTilesAreReady: ([ObjectIdentifier: CGRect], [ObjectIdentifier: [CGRect]]) -> Bool = {
        PageAppearanceTiles.covers($0, with: $1)
    }
    weak var coordinator: PDFCanvasView.Coordinator?
    var isActivePane = false {
        didSet {
            if isActivePane && !oldValue { focusForReading() }
        }
    }
    /// The page at the top of the view, below the floating controls. The space after a page belongs to it.
    public var pageIndexAtTop: Int? {
        let line = CGPoint(x: bounds.midX, y: isFlipped ? bounds.minY + topInset : bounds.maxY - topInset)
        guard let document, let nearest = page(for: line, nearest: true) else { return nil }
        let index = document.index(for: nearest)
        guard showsEveryPage else { return index }
        let around = max(0, index - 1)...min(document.pageCount - 1, index + 1)
        return around.last { span(ofPage: $0).top <= 0.5 } ?? around.lowerBound
    }

    /// How far below that top line a page starts and the next one starts. Two pages side by side share their row,
    /// the left one its upper half and the right one its lower half, and have no `height` of their own.
    public func span(ofPage index: Int) -> (top: CGFloat, height: CGFloat?, end: CGFloat) {
        func rows(_ index: Int) -> ClosedRange<CGFloat>? {
            guard index >= 0, let page = document?.page(at: index) else { return nil }
            let frame = convert(page.bounds(for: displayBox), from: page)
            let top = isFlipped ? frame.minY - bounds.minY : bounds.maxY - frame.maxY
            return (top - topInset)...(top - topInset + frame.height)
        }
        guard let own = rows(index) else { return (0, nil, 0) }
        guard showsEveryPage else { return (own.lowerBound, own.upperBound - own.lowerBound, own.upperBound) }
        func shares(_ other: ClosedRange<CGFloat>?) -> Bool {
            other.map { $0.contains((own.lowerBound + own.upperBound) / 2) } ?? false
        }
        let previous = rows(index - 1), next = rows(index + 1)
        /// macOS 26 can start two pages side by side a few points apart.
        func start(ofPairAt index: Int) -> CGFloat? { [rows(index), rows(index + 1)].compactMap { $0?.lowerBound }.min() }
        if shares(next), let next {
            let top = min(own.lowerBound, next.lowerBound)
            return (top, nil, (top + (start(ofPairAt: index + 2) ?? max(own.upperBound, next.upperBound))) / 2)
        }
        if shares(previous), let previous {
            let end = start(ofPairAt: index + 1) ?? max(own.upperBound, previous.upperBound)
            return ((min(own.lowerBound, previous.lowerBound) + end) / 2, nil, end)
        }
        return (own.lowerBound, own.upperBound - own.lowerBound, next?.lowerBound ?? own.upperBound)
    }

    /// The space above the first page and below the last one once the view is scrolled as far as it goes. The scroll
    /// view knows its limits. They depend on the scroll bars and the macOS version.
    public var endSpaces: (top: CGFloat, bottom: CGFloat)? {
        guard showsEveryPage, let count = document?.pageCount, count > 0,
              let clip = documentView?.enclosingScrollView?.contentView else { return nil }
        let toEnd: CGFloat = clip.isFlipped ? 1 : -1
        let scale = convert(CGSize(width: 0, height: 1), from: clip).height.magnitude
        /// How much further the pages can go in one direction.
        func way(_ direction: CGFloat) -> CGFloat {
            var bounds = clip.bounds
            bounds.origin.y += direction * 1_000_000
            return (clip.constrainBoundsRect(bounds).minY - clip.bounds.minY) * toEnd * scale
        }
        return (
            max(0, span(ofPage: 0).top - way(-toEnd)),
            max(0, bounds.height - topInset - span(ofPage: count - 1).end + way(toEnd))
        )
    }

    private var showsEveryPage: Bool { displayMode == .singlePageContinuous || displayMode == .twoUpContinuous }

    /// Turns to a page in the layouts that show one page or one pair at a time.
    public func bringIntoLayout(_ page: PDFPage) {
        if !showsEveryPage, !visiblePages.contains(page) { go(to: page) }
    }

    /// Pages rest below this line and scroll under the controls floating above it.
    var topInset: CGFloat = 0 {
        didSet { if topInset != oldValue { applyTopInset() } }
    }
    var interactionMode: PDFInteractionMode = .browse
    var inkColor: NSColor = .systemBlue
    var cursorColor: NSColor = .systemYellow
    /// The pointer in window coordinates, or `nil` while the window isn't the key one. Tests replace it.
    var pointerLocationInWindow: (NSWindow) -> CGPoint? = {
        $0.isKeyWindow ? $0.mouseLocationOutsideOfEventStream : nil
    }
    var brushSize: CGFloat = 2.5
    var eraserMode: PDFEraserMode = .stroke
    var eraserSize: CGFloat = CGFloat(PDFEraserPreferences.defaultSize)
    var pendingPlacementImage: NSImage?

    var activeStrokePoints: [CGPoint] = []
    weak var activeInkPage: PDFPage?
    var liveStrokeLayer: CAShapeLayer?
    var cursorBadgeLayer: CAShapeLayer?
    var livePreviewImageLayer: CALayer?
    private var cursorTrackingArea: NSTrackingArea?
    var activeAnnotationDrag: AnnotationDragSession?
    private var setAsideFormPictures: [PDFAnnotation] = []
    /// Set while PDFKit handles a mouse move.
    private var pointer: (location: CGPoint, own: NSCursor?)?
    var dragSelectionLayer: CAShapeLayer?
    var textBoxDragPicture: TextBoxDragPicture?
    var annotationSnapGuides: CAShapeLayer?
    var activeTextBoxResize: TextBoxResize?
    var pendingTextBoxPlacement: (page: PDFPage, viewPoint: CGPoint)?
    var pendingTextCaret: (page: PDFPage, point: CGPoint)?
    var consumesTextBoxDismissal = false
    var consumesStickyNoteDismissal = false
    weak var selectedStickyNote: PDFAnnotation?
    var stickyNotePopover: NSPopover?
    var stickyNotePopoverController: StickyNotePopoverController?
    var lastStickyNotePopoverCloseEventNumber: Int?
    var lastStickyNotePopoverCloseUptime: TimeInterval = 0
    var inlineTextEditor: TextBoxEditorView?
    var activeImageInteraction: ImageInteractionSession?
    var liveImageTransformContainer: CALayer?
    var liveImageContentLayer: CALayer?
    var hiddenImageAnnotation: (annotation: PDFAnnotation, page: PDFPage)?
    var eraserCursorLayer: CAShapeLayer?
    var eraserHoverLayer: CAShapeLayer?
    var activeEraseSession: InkEraseSession?
    var isOptionHeldForEraser = false
    var isPencilEraserActive = false
    let linkPeek = FileHoverPreview()
    var linkPeekLastScroll: TimeInterval = 0
    /// Tests replace this so a real click during a run does not close the preview.
    var linkPeekPressedButtons: () -> Int = { NSEvent.pressedMouseButtons }
    weak var linkPeekScrolledView: NSClipView?
    var linkPeekScrollObserver: PDFLinkPeekObservation?
    var linkPeekMonitor: PDFLinkPeekObservation?

    // PDFKit honors its scroll view's insets when it fits, centers and jumps to pages, but it
    // can replace that scroll view when the document or the display mode changes.
    func applyTopInset() {
        documentView?.enclosingScrollView?.setDocumentTopInset(topInset)
    }

    /// The area a fitted page may use.
    var unobscuredSize: CGSize {
        CGSize(width: bounds.width, height: max(0, bounds.height - topInset))
    }

    func setDarkPages(_ enabled: Bool, refreshExistingTiles: Bool) {
        let changed = usesDarkPages.withLock { isDark in
            guard isDark != enabled else { return false }
            isDark = enabled
            return true
        }
        updateDarkMarks()
        if changed, refreshExistingTiles, document?.isLocked == false {
            // needsDisplay only repaints PDFKit's existing backing. Reattach the same
            // in-memory document so the tile pool renders using the new appearance.
            refreshPDFKitPageCachePreservingViewport(preservingSelection: true)
        }
        syncDarkPaperBackingLayers()
    }

    private func updateDarkMarks() {
        let isDark = usesDarkPages.withLock { $0 }
        if isDark, window != nil { darkMarks.start() } else { darkMarks.stop() }
        darkMarks.update(isDark: isDark)
    }

    public nonisolated override func draw(_ page: PDFPage, to context: CGContext) {
        // Read before drawing: only a draw that started in this wave counts towards it.
        let wave = pageAppearanceWaveGeneration.load(ordering: .acquiring)
        let isDark = usesDarkPages.withLock { $0 }
        PDFPageRendering(isDark: isDark).draw(page, to: context)
        if wave != 0 {
            recordPageAppearanceTile(page, box: context.boundingBoxOfClipPath, generation: wave, isDark: isDark)
        }
    }

    public override func annotationsChanged(on page: PDFPage) {
        super.annotationsChanged(on: page)
        // Now, while PDFKit's layers still say what they are about to redraw. A forced display would clear that.
        updateDarkMarks()
        syncDarkPaperBackingLayers()
    }

    public override func layout() {
        super.layout()
        applyTopInset()
        syncDarkPaperBackingLayers()
        updateInlineTextGeometry()
        positionTextBoxGrips()
        endPageAppearanceWaveIfViewChanged()
    }

    /// PDFKit keeps an internal white backing sublayer (`zPosition = -900`) inside each `PDFPageLayer`
    /// and resets it to white on `annotationsChanged(on:)` / layout, which briefly flashes light paper
    /// while a tile re-renders. Keeping a dark shield layer at `zPosition = -850` (between the -900
    /// backing and -801 tile layer) prevents the white flash in dark mode.
    ///
    /// This reaches only page layers that already exist. PDFKit creates them some run loop turns after
    /// the document is set, and again as pages scroll into view, so each new one is shielded by
    /// `shieldPageLayer(holding:)` when its page overlay is about to draw.
    func syncDarkPaperBackingLayers() {
        let isDark = usesDarkPages.withLock { $0 }
        guard let rootLayer = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        Self.applyDarkPaperBacking(in: rootLayer, isDark: isDark)
        CATransaction.commit()
    }

    /// Shields the one page layer that holds `overlay`, without walking the rest of the layer tree.
    func shieldPageLayer(holding overlay: NSView) {
        let isDark = usesDarkPages.withLock { $0 }
        var ancestor = overlay.layer?.superlayer
        while let layer = ancestor, !Self.isPageLayer(layer) { ancestor = layer.superlayer }
        guard let pageLayer = ancestor else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Light: this only hides a shield left on a layer that was out of the tree at the switch.
        Self.shield(pageLayer, isDark: isDark)
        CATransaction.commit()
    }

    private static let darkBackingLayerName = "PreviewPlusPlusDarkPaperBacking"

    private static func isPageLayer(_ layer: CALayer) -> Bool {
        if NSStringFromClass(type(of: layer)) == "PDFPageLayer" { return true }
        let sublayers = layer.sublayers ?? []
        return sublayers.contains { $0.zPosition == -900 } && sublayers.contains { $0.zPosition == -801 }
    }

    private static func applyDarkPaperBacking(in layer: CALayer, isDark: Bool) {
        guard isPageLayer(layer) else {
            for sub in layer.sublayers ?? [] {
                applyDarkPaperBacking(in: sub, isDark: isDark)
            }
            return
        }
        shield(layer, isDark: isDark)
    }

    private static func shield(_ pageLayer: CALayer, isDark: Bool) {
        let sublayers = pageLayer.sublayers ?? []
        let existing = sublayers.first { $0.name == darkBackingLayerName }
        guard isDark else {
            existing?.isHidden = true
            return
        }
        let shield: CALayer
        if let existing {
            shield = existing
        } else {
            let created = CALayer()
            created.name = darkBackingLayerName
            created.zPosition = -850
            created.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            created.actions = [
                "bounds": NSNull(),
                "position": NSNull(),
                "frame": NSNull(),
                "hidden": NSNull(),
                "backgroundColor": NSNull()
            ]
            pageLayer.addSublayer(created)
            shield = created
        }
        if shield.frame != pageLayer.bounds { shield.frame = pageLayer.bounds }
        shield.backgroundColor = PDFPageRendering.darkPaperColor
        shield.isHidden = false
        for sub in sublayers where sub.zPosition == -900 {
            sub.backgroundColor = PDFPageRendering.darkPaperColor
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDarkMarks()
        if window == nil {
            endLinkPeek()
            finishPageAppearanceWave()
        }
        focusForReading()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        finishPageAppearanceWave()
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
        if document != nil {
            let viewPoint = convert(event.locationInWindow, from: nil)
            if let hit = hitStickyNote(atViewPoint: viewPoint) {
                return makeStickyNoteContextMenu(for: hit.annotation, on: hit.page)
            }
        }
        let original = super.menu(for: event)
        guard document != nil else { return original }
        let menu = original ?? NSMenu()
        if let parent = coordinator?.parent, document?.allowsCopying == true,
           let selection = currentSelection, selection.string?.isEmpty == false {
            var items: [NSMenuItem] = []
            if parent.onCopyWithSource != nil {
                items.append(NSMenuItem(title: "Copy with Source", action: #selector(copySelectionWithSource), keyEquivalent: ""))
            }
            for action in parent.selectionActions {
                let item = NSMenuItem(title: action.title, action: #selector(performSelectionAction), keyEquivalent: "")
                item.representedObject = action
                items.append(item)
            }
            for (index, item) in items.enumerated() {
                item.target = self
                menu.insertItem(item, at: index)
            }
        }
        appendImageContextMenuItems(to: menu, at: event.locationInWindow)
        if !menu.items.isEmpty, coordinator?.parent.onFitPage != nil || coordinator?.parent.onToggleBookmark != nil {
            menu.addItem(.separator())
        }
        appendBookmarkItem(to: menu, at: event.locationInWindow)
        if coordinator?.parent.onFitPage != nil {
            let width = menu.addItem(withTitle: "Fit Page to Width", action: #selector(fitContextMenuWidth), keyEquivalent: "")
            width.target = self
            let height = menu.addItem(withTitle: "Fit Page to Height", action: #selector(fitContextMenuHeight), keyEquivalent: "")
            height.target = self
        }
        return menu
    }

    /// For the page under the pointer, which need not be the one the page number shows.
    private func appendBookmarkItem(to menu: NSMenu, at location: CGPoint) {
        guard coordinator?.parent.onToggleBookmark != nil, let document, document.canBeAnnotated,
              let page = page(for: convert(location, from: nil), nearest: true) else { return }
        let isBookmarked = PDFDocumentEngine.bookmarks(in: document).contains { $0.page === page }
        let item = menu.addItem(
            withTitle: isBookmarked ? "Remove Bookmark" : "Add Bookmark", action: #selector(toggleContextMenuBookmark), keyEquivalent: ""
        )
        item.target = self
        item.representedObject = page
    }

    @objc private func toggleContextMenuBookmark(_ sender: NSMenuItem) {
        if let page = sender.representedObject as? PDFPage { coordinator?.parent.onToggleBookmark?(page) }
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let decision = validateStickyNoteMenuItem(menuItem) {
            return decision
        }
        if let decision = validateImageMenuItem(menuItem) {
            return decision
        }
        return responds(to: menuItem.action)
    }

    @objc public func paste(_ sender: Any?) {
        _ = handleImagePasteAction(sender)
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleReadOnlyPasteShortcutIfNeeded(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    @objc private func copySelectionWithSource() {
        if let currentSelection { coordinator?.parent.onCopyWithSource?(currentSelection) }
    }

    @objc private func performSelectionAction(_ sender: NSMenuItem) {
        guard let currentSelection, let action = sender.representedObject as? PDFSelectionAction else { return }
        action.perform(currentSelection)
    }

    @objc func fitContextMenuWidth() { coordinator?.parent.onFitPage?(.fitWidth) }
    @objc func fitContextMenuHeight() { coordinator?.parent.onFitPage?(.fitHeight) }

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
        updateLinkPeek(at: viewPoint, modifiers: event.modifierFlags)
        if interactionMode == .eraseInk || isPencilEraserActive {
            isOptionHeldForEraser = event.modifierFlags.contains(.option)
            updateEraserVisuals(at: viewPoint)
            return
        }
        hideEraserVisuals()
        if let own = formCursor(at: viewPoint) {
            // PDFKit shows an arrow over the fields of a form, and sets it past `setCursorFor`.
            own.set()
            return
        }
        let own = ownCursor(at: viewPoint)
        pointer = (viewPoint, own)
        super.mouseMoved(with: event)
        pointer = nil
        own?.set()
    }

    /// PDFKit chooses a pointer on every move. Overriding its choice afterwards would make the two flicker, so
    /// everything that wants another one has its say here first.
    public override func setCursorFor(_ area: PDFAreaOfInterest) {
        let viewPoint = pointer?.location ?? window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }
        let own = pointer.map(\.own) ?? viewPoint.flatMap(ownCursor)
        if let own { return own.set() }
        super.setCursorFor(area)
    }

    private func formCursor(at viewPoint: CGPoint) -> NSCursor? {
        guard interactionMode == .browse, let page = page(for: viewPoint, nearest: false) else { return nil }
        // A field being typed in has an editor of its own over it, which sets this one too.
        if hitTest(superview?.convert(viewPoint, from: self) ?? viewPoint) is NSTextView { return .iBeam }
        let point = convert(viewPoint, to: page)
        guard let top = page.annotation(at: point), top.type == "Widget" else { return nil }
        let field = PDFFormActions.target(at: point, on: page)?.field ?? top
        if PDFFormActions.isPicture(field) { return .arrow }
        guard field.widgetFieldType == .button || PDFFormActions.canBeFilledIn(field) else { return .arrow }
        return field.widgetFieldType == .text ? .iBeam : .pointingHand
    }

    /// The pointer for what PDFKit doesn't know about. Nil leaves it to PDFKit.
    private func ownCursor(at viewPoint: CGPoint) -> NSCursor? {
        if interactionMode == .redact { return .crosshair }
        if activeImageInteraction == nil,
           let current = currentImageObjectDraft,
           let handle = hitImageHandle(atViewPoint: viewPoint, draft: current.draft, on: current.page, isCropping: current.isCropping) {
            return handle == .rotate ? .crosshair : .openHand
        }
        if activeImageInteraction == nil, hitImageAnnotation(atViewPoint: viewPoint) != nil { return .openHand }
        let hit = hitTest(superview?.convert(viewPoint, from: self) ?? viewPoint)
        if activeAnnotationDrag == nil,
           interactionMode == .browse || interactionMode == .freeText || interactionMode == .stickyNote {
            if let grip = hit as? PDFTextBoxResizeGrip { return grip.cursor }
            if hit is NSTextView { return .iBeam }
            if let page = page(for: viewPoint, nearest: false),
               PDFDocumentEngine.movableAnnotation(at: convert(viewPoint, to: page), on: page) != nil {
                return .openHand
            }
        }
        return nil
    }

    public override func mouseEntered(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)
        updatePointerPreview(at: viewPoint)
        if interactionMode == .eraseInk || isPencilEraserActive {
            isOptionHeldForEraser = event.modifierFlags.contains(.option)
            updateEraserVisuals(at: viewPoint)
        }
        super.mouseEntered(with: event)
    }

    public override func mouseExited(with event: NSEvent) {
        cursorBadgeLayer?.isHidden = true
        hideLiveImagePreview()
        hideEraserVisuals()
        linkPeek.dismissIfOutsideTrackingZone(modifiers: event.modifierFlags)
        super.mouseExited(with: event)
    }

    public override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        let optionHeld = event.modifierFlags.contains(.option)
        if optionHeld != isOptionHeldForEraser {
            isOptionHeldForEraser = optionHeld
            if isEraserActive, let window {
                let viewPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if bounds.contains(viewPoint) {
                    updateEraserVisuals(at: viewPoint)
                }
            }
        }
    }

    public override func tabletProximity(with event: NSEvent) {
        super.tabletProximity(with: event)
        isPencilEraserActive = event.isEnteringProximity && event.pointingDeviceType == .eraser
        if let window {
            let viewPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if isPencilEraserActive, bounds.contains(viewPoint) {
                updateEraserVisuals(at: viewPoint)
            } else if interactionMode != .eraseInk {
                hideEraserVisuals()
            }
        }
    }

    public override func keyDown(with event: NSEvent) {
        if handleImageKeyDown(event) { return }
        if handleStickyNoteKeyDown(event) { return }
        if !handleTextBoxKeyDown(event) { super.keyDown(with: event) }
    }

    public override func mouseDown(with event: NSEvent) {
        finishPageAppearanceWave()
        if handleEraserMouseDown(event) { return }
        if handleImageMouseDown(event) { return }
        if !handleAnnotationMouseDown(event) { pressPage(with: event) }
    }

    /// PDFKit reads a link's `action` during the press and follows the link later. For a link without one, that
    /// read adds the damaged action described at `linkAction`, so take it out again before a save can write it.
    private func pressPage(with event: NSEvent) {
        let page = page(for: convert(event.locationInWindow, from: nil), nearest: true)
        if let pictures = formTarget(at: convert(event.locationInWindow, from: nil))?.pictures, !pictures.isEmpty {
            // PDFKit gives a click to the topmost field only. It looks for that one at once and then follows the mouse
            // until it is released, so the pictures are back before anything is drawn.
            pictures.forEach { $0.shouldDisplay = false }
            setAsideFormPictures = pictures
            RunLoop.main.perform(inModes: [.common, .eventTracking]) { [weak self] in
                MainActor.assumeIsolated { self?.putBackFormPictures() }
            }
        }
        let links = page?.annotations.filter { $0.type == "Link" && $0.value(forAnnotationKey: .action) == nil } ?? []
        super.mouseDown(with: event)
        links.forEach { $0.removeValue(forAnnotationKey: .action) }
    }

    private func putBackFormPictures() {
        setAsideFormPictures.forEach { $0.shouldDisplay = true }
        setAsideFormPictures = []
    }

    private func formTarget(at viewPoint: CGPoint) -> (field: PDFAnnotation, pictures: [PDFAnnotation])? {
        guard interactionMode == .browse, let page = page(for: viewPoint, nearest: false) else { return nil }
        return PDFFormActions.target(at: convert(viewPoint, to: page), on: page)
    }

    /// PDFKit follows the press and reports the click, but doesn't carry this kind of action out.
    func performFormSwitch(_ button: PDFAnnotation) {
        guard let document else { return }
        for page in PDFFormActions.perform(PDFFormActions.hideSteps(of: button), in: document) {
            annotationsChanged(on: page)
            coordinator?.overlay(for: page)?.needsDisplay = true
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        if handleEraserMouseDragged(event) { return }
        if handleImageMouseDragged(event) { return }
        if !handleAnnotationMouseDragged(event) { super.mouseDragged(with: event) }
    }

    public override func mouseUp(with event: NSEvent) {
        if handleEraserMouseUp(event) { return }
        if handleImageMouseUp(event) { return }
        switch finishAnnotationGesture(event) {
        case .handled:
            break
        case .replay(let mouseDown):
            pressPage(with: mouseDown)
            super.mouseUp(with: event)
        case .forward:
            super.mouseUp(with: event)
            finishTextMarkup()
        }
    }

    public override func cancelOperation(_ sender: Any?) {
        if stickyNotePopover?.isShown == true {
            dismissStickyNotePopover(commit: false)
            return
        }
        if selectedStickyNote != nil {
            selectStickyNote(nil)
            return
        }
        if coordinator?.parent.imageObjectPhase == .cropping || activeImageInteraction != nil {
            activeImageInteraction = nil
            endLiveImageTransformIfNeeded()
            coordinator?.parent.onImageObjectCancel?()
            return
        }
        if coordinator?.parent.selectedImageAnnotation != nil {
            coordinator?.parent.onImageObjectSelected?(nil)
            return
        }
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

    public override func draggingEnded(_ sender: NSDraggingInfo) {
        // No call to super: neither PDFView nor NSView implements this, so it raises.
        hideLiveImagePreview()
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        completeImageDrop(sender) ?? super.performDragOperation(sender)
    }
}
