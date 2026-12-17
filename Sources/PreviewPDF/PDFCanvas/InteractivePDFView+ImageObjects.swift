import AppKit
import PDFKit
import PreviewCore

public enum ImageObjectHandle: Int, CaseIterable, Sendable {
    case bottomLeft = 0
    case bottom
    case bottomRight
    case right
    case topRight
    case top
    case topLeft
    case left
    case rotate

    public var isCorner: Bool {
        switch self {
        case .bottomLeft, .bottomRight, .topRight, .topLeft: true
        default: false
        }
    }

    public var signX: CGFloat {
        switch self {
        case .bottomLeft, .topLeft, .left: -1
        case .bottomRight, .topRight, .right: 1
        case .bottom, .top, .rotate: 0
        }
    }

    public var signY: CGFloat {
        switch self {
        case .bottomLeft, .bottom, .bottomRight: -1
        case .topLeft, .top, .topRight, .rotate: 1
        case .left, .right: 0
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .bottomLeft: "Bottom-left resize handle"
        case .bottom: "Bottom resize handle"
        case .bottomRight: "Bottom-right resize handle"
        case .right: "Right resize handle"
        case .topRight: "Top-right resize handle"
        case .top: "Top resize handle"
        case .topLeft: "Top-left resize handle"
        case .left: "Left resize handle"
        case .rotate: "Rotate handle"
        }
    }
}

extension InteractivePDFView {
    struct ImageInteractionSession {
        enum Kind {
            case move(pointerOffsetInView: CGPoint)
            case resize(handle: ImageObjectHandle, initialDraft: ImageObjectDraft, anchorPagePoint: CGPoint)
            case rotate(initialRotation: Double, startAngle: Double)
            case cropHandle(handle: ImageObjectHandle, initialDraft: ImageObjectDraft, startLocal: CGPoint)
            case cropPan(initialDraft: ImageObjectDraft, startLocal: CGPoint)
        }

        let annotation: PDFAnnotation
        let sourcePage: PDFPage
        var currentPage: PDFPage
        var currentDraft: ImageObjectDraft
        var previousDraftBounds: CGRect
        let kind: Kind
        var hasDragged: Bool = false
    }

    /// Computes a targeted invalidation rect in view coordinates covering the union of
    /// `previousPageBounds` and `currentPageBounds` (accounting for zoom and page rotation),
    /// expanded by `margin` (handle size, border width, shadow radius, and safety margin).
    public static func dirtyViewRect(
        previousPageBounds: CGRect?,
        currentPageBounds: CGRect,
        on page: PDFPage,
        convertRect: (CGRect, PDFPage) -> CGRect,
        margin: CGFloat
    ) -> CGRect {
        let currentViewRect = convertRect(currentPageBounds, page)
        let unionRect: CGRect
        if let previousPageBounds {
            unionRect = currentViewRect.union(convertRect(previousPageBounds, page))
        } else {
            unionRect = currentViewRect
        }
        return unionRect.insetBy(dx: -margin, dy: -margin)
    }

    func invalidateImageDirtyRect(
        previousPageBounds: CGRect?,
        currentPageBounds: CGRect,
        on page: PDFPage,
        includePDFView: Bool = false
    ) {
        // Margin covers: 8pt handles, 3pt high-contrast border, 24pt rotate stem + 6pt circle + angle pill + 8pt safety margin.
        let margin: CGFloat = 52.0
        let viewRect = Self.dirtyViewRect(
            previousPageBounds: previousPageBounds,
            currentPageBounds: currentPageBounds,
            on: page,
            convertRect: { self.convert($0, from: $1) },
            margin: margin
        )
        if let overlay = coordinator?.overlay(for: page) {
            let overlayRect = overlay.convert(viewRect, from: self).intersection(overlay.bounds)
            if !overlayRect.isNull, !overlayRect.isEmpty {
                overlay.setNeedsDisplay(overlayRect)
            }
        }
        if includePDFView {
            let clamped = viewRect.intersection(bounds)
            if !clamped.isNull, !clamped.isEmpty {
                setNeedsDisplay(clamped)
            }
            if let docView = documentView {
                let docRect = docView.convert(viewRect, from: self).intersection(docView.bounds)
                if !docRect.isNull, !docRect.isEmpty {
                    docView.setNeedsDisplay(docRect)
                }
            }
        }
    }

    func pageDrawTransform(for page: PDFPage, in targetView: NSView) -> CGAffineTransform {
        let o = targetView.convert(convert(CGPoint(x: 0, y: 0), from: page), from: self)
        let xAxis = targetView.convert(convert(CGPoint(x: 1, y: 0), from: page), from: self)
        let yAxis = targetView.convert(convert(CGPoint(x: 0, y: 1), from: page), from: self)
        let pageToTarget = CGAffineTransform(
            a: xAxis.x - o.x, b: xAxis.y - o.y,
            c: yAxis.x - o.x, d: yAxis.y - o.y,
            tx: o.x, ty: o.y
        )
        return page.transform(for: displayBox).inverted().concatenating(pageToTarget)
    }

    func refreshPDFKitPageCachePreservingViewport(preservingSelection: Bool = false) {
        guard let doc = document else { return }
        let savedScale = scaleFactor
        let savedAutoScales = autoScales
        let savedPage = currentPage
        let savedSelection = preservingSelection ? currentSelection : nil
        let savedHighlights = preservingSelection ? highlightedSelections : nil
        let previousRestoringAppearance = coordinator?.isRestoringPageAppearance ?? false
        if preservingSelection { coordinator?.isRestoringPageAppearance = true }
        let scrollView = documentView?.enclosingScrollView
            ?? subviews.compactMap { $0 as? NSScrollView }.first
        let savedClipOrigin = scrollView?.contentView.bounds.origin
        let previousApplying = coordinator?.isApplyingAutoFit ?? false
        coordinator?.isApplyingAutoFit = true

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        document = nil
        document = doc
        autoScales = savedAutoScales
        scaleFactor = savedScale
        if let savedPage, displayMode == .singlePage || displayMode == .twoUp {
            go(to: savedPage)
        }
        layoutDocumentView()
        let activeScrollView = documentView?.enclosingScrollView ?? scrollView
        if let activeScrollView, let savedClipOrigin {
            activeScrollView.contentView.scroll(to: savedClipOrigin)
            activeScrollView.reflectScrolledClipView(activeScrollView.contentView)
        }
        if preservingSelection {
            setCurrentSelection(savedSelection, animate: false)
            highlightedSelections = savedHighlights
        }
        CATransaction.commit()

        coordinator?.isRestoringPageAppearance = previousRestoringAppearance
        coordinator?.isApplyingAutoFit = previousApplying
        coordinator?.updatePageOverlays()
    }

    func hideCommittedImageAnnotation(_ annotation: PDFAnnotation, on page: PDFPage) {
        if let existing = hiddenImageAnnotation, existing.annotation !== annotation {
            existing.annotation.shouldDisplay = true
        }
        annotation.shouldDisplay = false
        hiddenImageAnnotation = (annotation, page)
        invalidateImageDirtyRect(previousPageBounds: nil, currentPageBounds: annotation.bounds, on: page)
    }

    func updateLiveImageTransformLayer(draft: ImageObjectDraft, on page: PDFPage) {
        wantsLayer = true
        let container: CALayer
        let content: CALayer
        if let existingContainer = liveImageTransformContainer, let existingContent = liveImageContentLayer {
            container = existingContainer
            content = existingContent
        } else {
            let newContainer = CALayer()
            newContainer.masksToBounds = true
            newContainer.zPosition = 996
            let newContent = CALayer()
            newContent.contentsGravity = .resize
            newContainer.addSublayer(newContent)
            layer?.addSublayer(newContainer)
            liveImageTransformContainer = newContainer
            liveImageContentLayer = newContent
            container = newContainer
            content = newContent
        }

        let viewCenter = convert(draft.center, from: page)
        let pX = convert(draft.toPagePoint(CGPoint(x: draft.size.width / 2, y: 0)), from: page)
        let pY = convert(draft.toPagePoint(CGPoint(x: 0, y: draft.size.height / 2)), from: page)
        let vx = CGPoint(x: pX.x - viewCenter.x, y: pX.y - viewCenter.y)
        let vy = CGPoint(x: pY.x - viewCenter.x, y: pY.y - viewCenter.y)
        let viewW = max(1, hypot(vx.x, vx.y) * 2)
        let viewH = max(1, hypot(vy.x, vy.y) * 2)
        let viewAngle = atan2(vx.y, vx.x)

        let fullLocal = draft.fullImageLocalRect
        let scaleX = viewW / max(1, draft.size.width)
        let scaleY = viewH / max(1, draft.size.height)
        let contentFrame = CGRect(
            x: viewW / 2 + fullLocal.minX * scaleX,
            y: viewH / 2 + fullLocal.minY * scaleY,
            width: fullLocal.width * scaleX,
            height: fullLocal.height * scaleY
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.isHidden = false
        container.setAffineTransform(.identity)
        container.bounds = CGRect(x: 0, y: 0, width: viewW, height: viewH)
        container.position = viewCenter
        container.setAffineTransform(CGAffineTransform(rotationAngle: viewAngle))
        if (content.contents as AnyObject?) !== (draft.image.cgImage as AnyObject?) {
            content.contents = draft.image.cgImage
        }
        content.frame = contentFrame
        CATransaction.commit()
    }

    func endLiveImageTransformIfNeeded(refreshCache: Bool = true) {
        liveImageTransformContainer?.removeFromSuperlayer()
        liveImageTransformContainer = nil
        liveImageContentLayer = nil
        if let hidden = hiddenImageAnnotation {
            hiddenImageAnnotation = nil
            hidden.annotation.shouldDisplay = true
            if refreshCache && activeImageInteraction == nil {
                refreshPDFKitPageCachePreservingViewport()
            }
        }
    }

    var isReadOnlyPDF: Bool {
        guard let document else { return true }
        return document.isEncrypted || document.isLocked || !document.allowsCommenting
    }

    var currentImageObjectDraft: (annotation: PDFAnnotation, page: PDFPage, draft: ImageObjectDraft, isCropping: Bool)? {
        if let interaction = activeImageInteraction,
           interaction.currentPage.document === document {
            return (interaction.annotation, interaction.currentPage, interaction.currentDraft, coordinator?.parent.imageObjectPhase == .cropping)
        }
        if let session = coordinator?.parent.imageObjectSession,
           let ann = session.annotation,
           session.page.document === document {
            return (ann, session.page, session.draft, coordinator?.parent.imageObjectPhase == .cropping)
        }
        if let ann = coordinator?.parent.selectedImageAnnotation,
           let page = ann.page,
           let doc = document,
           page.document === doc {
            let pageIndex = doc.index(for: page)
            if pageIndex != NSNotFound,
               let draft = PDFImageStampStore.draft(from: ann, on: page, pageIndex: pageIndex) {
                return (ann, page, draft, false)
            }
        }
        return nil
    }

    // MARK: - Edit > Paste & Menu Validation

    public func validateImageMenuItem(_ item: Any) -> Bool? {
        let action: Selector? = (item as? NSMenuItem)?.action ?? (item as? NSValidatedUserInterfaceItem)?.action
        guard let action else { return nil }

        switch action {
        case #selector(NSText.paste(_:)):
            if inlineTextEditor != nil { return nil }
            let route = ImagePasteboardReader.route(
                for: .general,
                focus: .pdfCanvas(isEditingTextBox: false, isReadOnly: isReadOnlyPDF)
            )
            return route == .pdfImagePaste
        case #selector(rotateImageLeft(_:)),
             #selector(rotateImageRight(_:)),
             #selector(cropSelectedImage(_:)),
             #selector(deleteSelectedImage(_:)):
            return !isReadOnlyPDF && coordinator?.parent.selectedImageAnnotation != nil
        case #selector(resetCropSelectedImage(_:)):
            guard !isReadOnlyPDF,
                  let current = currentImageObjectDraft else { return false }
            return current.draft.cropRect != CGRect(x: 0, y: 0, width: 1, height: 1)
        default:
            return nil
        }
    }

    func handleImagePasteAction(_ sender: Any?) -> Bool {
        guard inlineTextEditor == nil else { return false }
        let route = ImagePasteboardReader.route(
            for: .general,
            focus: .pdfCanvas(isEditingTextBox: false, isReadOnly: isReadOnlyPDF)
        )
        switch route {
        case .pdfImagePaste:
            switch ImagePasteboardReader.read(from: .general) {
            case .images(let payloads):
                let target = visiblePastePlacement()
                coordinator?.parent.onImagePasteRequested?(payloads, target.pageIndex, target.centerInPage)
            case .error(let err):
                coordinator?.parent.onImagePasteBlocked?(err.localizedDescription)
            case .fallthroughToDefault:
                return false
            }
            return true
        case .disabled(let reason):
            if let reason {
                coordinator?.parent.onImagePasteBlocked?(reason)
                return true
            }
            return false
        case .defaultPaste, .markdownImagePaste:
            return false
        }
    }

    func handleReadOnlyPasteShortcutIfNeeded(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods == .command,
              event.charactersIgnoringModifiers?.lowercased() == "v",
              inlineTextEditor == nil,
              isReadOnlyPDF,
              ImagePasteboardReader.hasSupportedImagePaste(on: .general) else {
            return false
        }
        coordinator?.parent.onImagePasteBlocked?("This PDF does not allow editing.")
        return true
    }

    func visiblePastePlacement() -> (pageIndex: Int, centerInPage: CGPoint) {
        guard let doc = document, doc.pageCount > 0 else {
            return (0, CGPoint(x: 306, y: 396))
        }
        let visible = visibleRect
        var bestPage: PDFPage?
        var bestArea: CGFloat = -1
        var bestIntersection: CGRect = .zero

        for page in visiblePages {
            let pageBoundsInView = convert(page.bounds(for: displayBox), from: page)
            let inter = visible.intersection(pageBoundsInView)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > bestArea {
                bestArea = area
                bestPage = page
                bestIntersection = inter
            }
        }

        guard let targetPage = bestPage ?? currentPage ?? doc.page(at: 0) else {
            return (0, CGPoint(x: 306, y: 396))
        }
        let pageIndex = max(0, doc.index(for: targetPage))
        let pageBounds = targetPage.bounds(for: displayBox)
        let centerInPage: CGPoint
        if bestArea > 1 {
            let viewCenter = CGPoint(x: bestIntersection.midX, y: bestIntersection.midY)
            centerInPage = convert(viewCenter, to: targetPage)
        } else {
            centerInPage = CGPoint(x: pageBounds.midX, y: pageBounds.midY)
        }
        return (pageIndex, centerInPage)
    }

    // MARK: - Context Menu & Actions

    func appendImageContextMenuItems(to menu: NSMenu, at windowPoint: CGPoint) {
        let viewPoint = convert(windowPoint, from: nil)
        let targetAnn: PDFAnnotation?
        if let hit = hitImageAnnotation(atViewPoint: viewPoint) {
            targetAnn = hit.annotation
            if coordinator?.parent.selectedImageAnnotation !== hit.annotation {
                coordinator?.parent.onImageObjectSelected?(hit.annotation)
            }
        } else {
            targetAnn = coordinator?.parent.selectedImageAnnotation
        }
        guard targetAnn != nil, !isReadOnlyPDF else { return }

        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let cropItem = menu.addItem(withTitle: "Crop Image", action: #selector(cropSelectedImage(_:)), keyEquivalent: "")
        cropItem.target = self
        let resetItem = menu.addItem(withTitle: "Reset Crop", action: #selector(resetCropSelectedImage(_:)), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(.separator())
        let rotLeft = menu.addItem(withTitle: "Rotate Image Left", action: #selector(rotateImageLeft(_:)), keyEquivalent: "l")
        rotLeft.keyEquivalentModifierMask = [.command, .option]
        rotLeft.target = self
        let rotRight = menu.addItem(withTitle: "Rotate Image Right", action: #selector(rotateImageRight(_:)), keyEquivalent: "r")
        rotRight.keyEquivalentModifierMask = [.command, .option]
        rotRight.target = self
        menu.addItem(.separator())
        let delItem = menu.addItem(withTitle: "Delete Image", action: #selector(deleteSelectedImage(_:)), keyEquivalent: "")
        delItem.target = self
    }

    @objc public func rotateImageLeft(_ sender: Any?) {
        guard let ann = coordinator?.parent.selectedImageAnnotation else { return }
        coordinator?.parent.onImageObjectRotate90?(ann, false)
    }

    @objc public func rotateImageRight(_ sender: Any?) {
        guard let ann = coordinator?.parent.selectedImageAnnotation else { return }
        coordinator?.parent.onImageObjectRotate90?(ann, true)
    }

    @objc public func cropSelectedImage(_ sender: Any?) {
        guard let ann = coordinator?.parent.selectedImageAnnotation else { return }
        if let page = ann.page {
            hideCommittedImageAnnotation(ann, on: page)
        }
        coordinator?.parent.onImageObjectCropBegin?(ann)
    }

    @objc public func resetCropSelectedImage(_ sender: Any?) {
        guard let ann = coordinator?.parent.selectedImageAnnotation else { return }
        coordinator?.parent.onImageObjectResetCrop?(ann)
    }

    @objc public func deleteSelectedImage(_ sender: Any?) {
        guard let ann = coordinator?.parent.selectedImageAnnotation else { return }
        coordinator?.parent.onImageObjectDelete?(ann)
    }

    // MARK: - Handle Positions & Hit Testing

    func imageHandleViewPoint(_ handle: ImageObjectHandle, draft: ImageObjectDraft, on page: PDFPage) -> CGPoint {
        if handle == .rotate {
            let topCenter = convert(draft.toPagePoint(CGPoint(x: 0, y: draft.size.height / 2)), from: page)
            let centerView = convert(draft.center, from: page)
            let dx = topCenter.x - centerView.x
            let dy = topCenter.y - centerView.y
            let len = max(1, hypot(dx, dy))
            return CGPoint(x: topCenter.x + (dx / len) * 24.0, y: topCenter.y + (dy / len) * 24.0)
        }
        let local = CGPoint(
            x: handle.signX * draft.size.width / 2,
            y: handle.signY * draft.size.height / 2
        )
        return convert(draft.toPagePoint(local), from: page)
    }

    func cropHandleViewPoint(_ handle: ImageObjectHandle, draft: ImageObjectDraft, on page: PDFPage) -> CGPoint {
        let full = draft.fullImageLocalRect
        let cropLocalX = full.minX + (handle.signX * 0.5 + 0.5) * draft.cropRect.width * full.width + draft.cropRect.minX * full.width
        let cropLocalY = full.minY + (handle.signY * 0.5 + 0.5) * draft.cropRect.height * full.height + draft.cropRect.minY * full.height
        return convert(draft.toPagePoint(CGPoint(x: cropLocalX, y: cropLocalY)), from: page)
    }

    func hitImageHandle(atViewPoint viewPoint: CGPoint, draft: ImageObjectDraft, on page: PDFPage, isCropping: Bool) -> ImageObjectHandle? {
        let hitRadius: CGFloat = 9.0
        if isCropping {
            for handle in ImageObjectHandle.allCases where handle != .rotate {
                let pt = cropHandleViewPoint(handle, draft: draft, on: page)
                if hypot(viewPoint.x - pt.x, viewPoint.y - pt.y) <= hitRadius {
                    return handle
                }
            }
            return nil
        }
        let rotPt = imageHandleViewPoint(.rotate, draft: draft, on: page)
        if hypot(viewPoint.x - rotPt.x, viewPoint.y - rotPt.y) <= hitRadius {
            return .rotate
        }
        for handle in ImageObjectHandle.allCases where handle != .rotate {
            let pt = imageHandleViewPoint(handle, draft: draft, on: page)
            if hypot(viewPoint.x - pt.x, viewPoint.y - pt.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    func hitImageAnnotation(atViewPoint viewPoint: CGPoint) -> (annotation: PDFAnnotation, page: PDFPage, draft: ImageObjectDraft)? {
        guard let page = page(for: viewPoint, nearest: false),
              let doc = document else { return nil }
        let pageIndex = doc.index(for: page)
        guard pageIndex != NSNotFound else { return nil }
        let pagePoint = convert(viewPoint, to: page)

        for annotation in page.annotations.reversed() where PDFImageStampStore.isPreviewPlusPlusImage(annotation) {
            if let draft = PDFImageStampStore.draft(from: annotation, on: page, pageIndex: pageIndex),
               draft.contains(pagePoint, tolerance: 2.0 / max(0.25, scaleFactor)) {
                return (annotation, page, draft)
            }
        }
        return nil
    }

    // MARK: - Mouse & Keyboard Event Handling

    func handleImageMouseDown(_ event: NSEvent) -> Bool {
        guard !isReadOnlyPDF, inlineTextEditor == nil else { return false }
        let viewPoint = convert(event.locationInWindow, from: nil)

        // 1. If actively cropping, handle crop handles / pan / outside click commit
        if let current = currentImageObjectDraft, current.isCropping {
            if let handle = hitImageHandle(atViewPoint: viewPoint, draft: current.draft, on: current.page, isCropping: true) {
                let pagePoint = convert(viewPoint, to: current.page)
                let local = current.draft.toLocalPoint(pagePoint)
                hideCommittedImageAnnotation(current.annotation, on: current.page)
                activeImageInteraction = ImageInteractionSession(
                    annotation: current.annotation,
                    sourcePage: current.page,
                    currentPage: current.page,
                    currentDraft: current.draft,
                    previousDraftBounds: current.draft.bounds,
                    kind: .cropHandle(handle: handle, initialDraft: current.draft, startLocal: local)
                )
                return true
            }
            let pagePoint = convert(viewPoint, to: current.page)
            if current.draft.contains(pagePoint) {
                let local = current.draft.toLocalPoint(pagePoint)
                hideCommittedImageAnnotation(current.annotation, on: current.page)
                activeImageInteraction = ImageInteractionSession(
                    annotation: current.annotation,
                    sourcePage: current.page,
                    currentPage: current.page,
                    currentDraft: current.draft,
                    previousDraftBounds: current.draft.bounds,
                    kind: .cropPan(initialDraft: current.draft, startLocal: local)
                )
                return true
            }
            // Click outside commits crop
            endLiveImageTransformIfNeeded(refreshCache: false)
            coordinator?.parent.onImageObjectCommit?()
            coordinator?.skipNextAnnotationCacheRefresh = true
            refreshPDFKitPageCachePreservingViewport()
            return true
        }

        // 2. If an image is selected, check its resize / rotate handles first
        if let current = currentImageObjectDraft,
           let handle = hitImageHandle(atViewPoint: viewPoint, draft: current.draft, on: current.page, isCropping: false) {
            let pagePoint = convert(viewPoint, to: current.page)
            if handle == .rotate {
                coordinator?.parent.onImageObjectTransformBegin?(.rotate, current.annotation)
                hideCommittedImageAnnotation(current.annotation, on: current.page)
                updateLiveImageTransformLayer(draft: current.draft, on: current.page)
                let angle = atan2(pagePoint.y - current.draft.center.y, pagePoint.x - current.draft.center.x) * 180.0 / .pi
                activeImageInteraction = ImageInteractionSession(
                    annotation: current.annotation,
                    sourcePage: current.page,
                    currentPage: current.page,
                    currentDraft: current.draft,
                    previousDraftBounds: current.draft.bounds,
                    kind: .rotate(initialRotation: current.draft.rotation, startAngle: Double(angle))
                )
                return true
            }
            coordinator?.parent.onImageObjectTransformBegin?(.resize, current.annotation)
            hideCommittedImageAnnotation(current.annotation, on: current.page)
            updateLiveImageTransformLayer(draft: current.draft, on: current.page)
            let anchorLocal = CGPoint(
                x: -handle.signX * current.draft.size.width / 2,
                y: -handle.signY * current.draft.size.height / 2
            )
            let anchorPage = current.draft.toPagePoint(anchorLocal)
            activeImageInteraction = ImageInteractionSession(
                annotation: current.annotation,
                sourcePage: current.page,
                currentPage: current.page,
                currentDraft: current.draft,
                previousDraftBounds: current.draft.bounds,
                kind: .resize(handle: handle, initialDraft: current.draft, anchorPagePoint: anchorPage)
            )
            return true
        }

        // 3. Hit-test Preview++ image stamps (true rotated shape)
        if let hit = hitImageAnnotation(atViewPoint: viewPoint) {
            window?.makeFirstResponder(self)
            selectStickyNote(nil)
            coordinator?.parent.onImageObjectSelected?(hit.annotation)
            if event.clickCount == 2 {
                hideCommittedImageAnnotation(hit.annotation, on: hit.page)
                coordinator?.parent.onImageObjectCropBegin?(hit.annotation)
                return true
            }
            let centerView = convert(hit.draft.center, from: hit.page)
            let pointerOffsetInView = CGPoint(x: viewPoint.x - centerView.x, y: viewPoint.y - centerView.y)
            coordinator?.parent.onImageObjectTransformBegin?(.move, hit.annotation)
            hideCommittedImageAnnotation(hit.annotation, on: hit.page)
            updateLiveImageTransformLayer(draft: hit.draft, on: hit.page)
            activeImageInteraction = ImageInteractionSession(
                annotation: hit.annotation,
                sourcePage: hit.page,
                currentPage: hit.page,
                currentDraft: hit.draft,
                previousDraftBounds: hit.draft.bounds,
                kind: .move(pointerOffsetInView: pointerOffsetInView)
            )
            return true
        }

        // 4. Click outside deselects any selected image object
        if coordinator?.parent.selectedImageAnnotation != nil {
            coordinator?.parent.onImageObjectSelected?(nil)
            coordinator?.updatePageOverlays()
        }
        return false
    }

    func handleImageMouseDragged(_ event: NSEvent) -> Bool {
        guard var interaction = activeImageInteraction else { return false }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let previousPage = interaction.currentPage
        let previousBounds = interaction.previousDraftBounds
        interaction.hasDragged = true

        var draft = interaction.currentDraft
        var isLiveLayerTransform = false

        switch interaction.kind {
        case .move(let pointerOffsetInView):
            isLiveLayerTransform = true
            let targetPage = page(for: viewPoint, nearest: true) ?? interaction.currentPage
            let desiredCenterView = CGPoint(
                x: viewPoint.x - pointerOffsetInView.x,
                y: viewPoint.y - pointerOffsetInView.y
            )
            let targetPageBounds = targetPage.bounds(for: displayBox)
            draft.center = convert(desiredCenterView, to: targetPage)
            if let doc = document {
                let targetIdx = doc.index(for: targetPage)
                if targetIdx != NSNotFound {
                    draft.pageIndex = targetIdx
                }
            }
            draft.clamp(to: targetPageBounds)
            interaction.currentPage = targetPage
            coordinator?.parent.imageObjectSession?.page = targetPage
            coordinator?.parent.imageObjectSession?.draft = draft
            coordinator?.parent.onImageObjectDraftUpdated?(draft, targetPage)

        case .rotate(let initialRotation, let startAngle):
            isLiveLayerTransform = true
            let pagePoint = convert(viewPoint, to: interaction.currentPage)
            let pageBounds = interaction.currentPage.bounds(for: displayBox)
            let currentAngle = Double(atan2(pagePoint.y - draft.center.y, pagePoint.x - draft.center.x) * 180.0 / .pi)
            var newRotation = initialRotation + (currentAngle - startAngle)
            newRotation = normalizeAngle(newRotation)

            // Viewer-relative angle for snapping
            let pageRot = Double(((interaction.currentPage.rotation % 360) + 360) % 360)
            var viewerAngle = normalizeAngle(newRotation - pageRot)
            if event.modifierFlags.contains(.shift) {
                viewerAngle = (viewerAngle / 15.0).rounded() * 15.0
            } else {
                for cardinal in [0.0, 90.0, 180.0, 270.0, 360.0] {
                    if abs(viewerAngle - cardinal) <= 3.0 {
                        viewerAngle = cardinal == 360.0 ? 0.0 : cardinal
                        break
                    }
                }
            }
            draft.rotation = normalizeAngle(viewerAngle + pageRot)
            draft.clamp(to: pageBounds)
            coordinator?.parent.imageObjectSession?.draft = draft
            coordinator?.parent.onImageObjectDraftUpdated?(draft, interaction.currentPage)

        case .resize(let handle, let initialDraft, let anchorPagePoint):
            isLiveLayerTransform = true
            let pagePoint = convert(viewPoint, to: interaction.currentPage)
            let pageBounds = interaction.currentPage.bounds(for: displayBox)
            let fromCenter = event.modifierFlags.contains(.option)
            let freeStretch = event.modifierFlags.contains(.shift)
            let resized = Self.computeResizedDraft(
                initial: initialDraft,
                handle: handle,
                dragPagePoint: pagePoint,
                anchorPagePoint: anchorPagePoint,
                fromCenter: fromCenter,
                proportional: handle.isCorner && !freeStretch,
                pageBounds: pageBounds
            )
            draft = resized
            coordinator?.parent.imageObjectSession?.draft = draft
            coordinator?.parent.onImageObjectDraftUpdated?(draft, interaction.currentPage)

        case .cropPan(let initialDraft, let startLocal):
            let pagePoint = convert(viewPoint, to: interaction.currentPage)
            let pageBounds = interaction.currentPage.bounds(for: displayBox)
            let currentLocal = initialDraft.toLocalPoint(pagePoint)
            let full = initialDraft.fullImageLocalRect
            let dxNorm = (currentLocal.x - startLocal.x) / max(1, full.width)
            let dyNorm = (currentLocal.y - startLocal.y) / max(1, full.height)
            var next = initialDraft.cropRect
            next.origin.x = min(max(0.0, initialDraft.cropRect.origin.x + dxNorm), 1.0 - initialDraft.cropRect.width)
            next.origin.y = min(max(0.0, initialDraft.cropRect.origin.y + dyNorm), 1.0 - initialDraft.cropRect.height)
            var updated = initialDraft
            updated.applyCrop(next, clampedTo: pageBounds)
            draft = updated
            coordinator?.parent.imageObjectSession?.draft = draft
            coordinator?.parent.onImageObjectDraftUpdated?(draft, interaction.currentPage)

        case .cropHandle(let handle, let initialDraft, let startLocal):
            let pagePoint = convert(viewPoint, to: interaction.currentPage)
            let pageBounds = interaction.currentPage.bounds(for: displayBox)
            let currentLocal = initialDraft.toLocalPoint(pagePoint)
            let full = initialDraft.fullImageLocalRect
            let dxNorm = (currentLocal.x - startLocal.x) / max(1, full.width)
            let dyNorm = (currentLocal.y - startLocal.y) / max(1, full.height)

            let initialCrop = initialDraft.cropRect
            var minX = initialCrop.minX
            var maxX = initialCrop.maxX
            var minY = initialCrop.minY
            var maxY = initialCrop.maxY
            let minSpanX = min(1.0, ImageObjectDraft.minimumCropPixels / max(1, initialDraft.image.pixelSize.width))
            let minSpanY = min(1.0, ImageObjectDraft.minimumCropPixels / max(1, initialDraft.image.pixelSize.height))

            if handle.signX < 0 {
                minX = min(max(0.0, initialCrop.minX + dxNorm), maxX - minSpanX)
            } else if handle.signX > 0 {
                maxX = max(min(1.0, initialCrop.maxX + dxNorm), minX + minSpanX)
            }
            if handle.signY < 0 {
                minY = min(max(0.0, initialCrop.minY + dyNorm), maxY - minSpanY)
            } else if handle.signY > 0 {
                maxY = max(min(1.0, initialCrop.maxY + dyNorm), minY + minSpanY)
            }
            let nextCrop = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            var updated = initialDraft
            updated.applyCrop(nextCrop, clampedTo: pageBounds)
            draft = updated
            coordinator?.parent.imageObjectSession?.draft = draft
            coordinator?.parent.onImageObjectDraftUpdated?(draft, interaction.currentPage)
        }

        interaction.currentDraft = draft
        interaction.previousDraftBounds = draft.bounds
        activeImageInteraction = interaction

        if isLiveLayerTransform {
            updateLiveImageTransformLayer(draft: draft, on: interaction.currentPage)
        }

        if previousPage !== interaction.currentPage {
            invalidateImageDirtyRect(previousPageBounds: nil, currentPageBounds: previousBounds, on: previousPage)
            invalidateImageDirtyRect(previousPageBounds: nil, currentPageBounds: draft.bounds, on: interaction.currentPage)
        } else {
            invalidateImageDirtyRect(previousPageBounds: previousBounds, currentPageBounds: draft.bounds, on: interaction.currentPage)
        }
        return true
    }

    func handleImageMouseUp(_ event: NSEvent) -> Bool {
        guard let interaction = activeImageInteraction else { return false }
        activeImageInteraction = nil
        switch interaction.kind {
        case .cropPan, .cropHandle:
            invalidateImageDirtyRect(previousPageBounds: interaction.previousDraftBounds, currentPageBounds: interaction.previousDraftBounds, on: interaction.currentPage)
            // Stay in crop mode until Return or outside click
            return true
        case .move, .resize, .rotate:
            if let hidden = hiddenImageAnnotation {
                hiddenImageAnnotation = nil
                hidden.annotation.shouldDisplay = true
            }
            if interaction.hasDragged {
                coordinator?.parent.onImageObjectCommit?()
                coordinator?.skipNextAnnotationCacheRefresh = true
                refreshPDFKitPageCachePreservingViewport()
                liveImageTransformContainer?.removeFromSuperlayer()
                liveImageTransformContainer = nil
                liveImageContentLayer = nil
            } else {
                coordinator?.parent.onImageObjectCancel?()
                liveImageTransformContainer?.removeFromSuperlayer()
                liveImageTransformContainer = nil
                liveImageContentLayer = nil
                invalidateImageDirtyRect(previousPageBounds: interaction.annotation.bounds, currentPageBounds: interaction.annotation.bounds, on: interaction.sourcePage)
            }
            return true
        }
    }

    func handleImageKeyDown(_ event: NSEvent) -> Bool {
        guard inlineTextEditor == nil else { return false }
        let phase = coordinator?.parent.imageObjectPhase ?? .idle
        let selected = coordinator?.parent.selectedImageAnnotation

        // Return commits crop, or enters crop when image is selected
        if event.keyCode == 36 || event.keyCode == 76 {
            if phase == .cropping {
                endLiveImageTransformIfNeeded(refreshCache: false)
                coordinator?.parent.onImageObjectCommit?()
                coordinator?.skipNextAnnotationCacheRefresh = true
                refreshPDFKitPageCachePreservingViewport()
                return true
            }
            if let selected, !isReadOnlyPDF {
                if let page = selected.page {
                    hideCommittedImageAnnotation(selected, on: page)
                }
                coordinator?.parent.onImageObjectCropBegin?(selected)
                return true
            }
        }

        // Escape cancels crop/transform or deselects image
        if event.keyCode == 53 {
            if phase == .cropping || activeImageInteraction != nil {
                activeImageInteraction = nil
                endLiveImageTransformIfNeeded(refreshCache: false)
                coordinator?.parent.onImageObjectCancel?()
                refreshPDFKitPageCachePreservingViewport()
                return true
            }
            if selected != nil {
                coordinator?.parent.onImageObjectSelected?(nil)
                coordinator?.updatePageOverlays()
                return true
            }
        }

        guard let selected, !isReadOnlyPDF, phase != .cropping else { return false }

        // Delete / Backspace removes selected image
        if event.keyCode == 51 || event.keyCode == 117 {
            coordinator?.parent.onImageObjectDelete?(selected)
            return true
        }

        // Arrow keys nudge in viewer space
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty else { return false }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let viewerDelta: CGPoint
        switch event.keyCode {
        case 123: viewerDelta = CGPoint(x: -step, y: 0)
        case 124: viewerDelta = CGPoint(x: step, y: 0)
        case 125: viewerDelta = CGPoint(x: 0, y: -step)
        case 126: viewerDelta = CGPoint(x: 0, y: step)
        default: return false
        }
        let pageRot = selected.page?.rotation ?? 0
        let pageDelta = ImageObjectController.viewerDeltaToPageDelta(viewerDelta, pageRotation: pageRot)
        coordinator?.parent.onImageObjectNudge?(selected, pageDelta)
        return true
    }

    public static func computeResizedDraft(
        initial: ImageObjectDraft,
        handle: ImageObjectHandle,
        dragPagePoint: CGPoint,
        anchorPagePoint: CGPoint,
        fromCenter: Bool,
        proportional: Bool,
        pageBounds: CGRect
    ) -> ImageObjectDraft {
        var result = initial
        let minSide = ImageObjectDraft.minimumDisplaySize
        let aspect = initial.size.height > 0 ? initial.size.width / initial.size.height : 1.0

        if fromCenter {
            let local = initial.toLocalPoint(dragPagePoint)
            var newW = handle.signX != 0 ? max(minSide, abs(local.x) * 2) : initial.size.width
            var newH = handle.signY != 0 ? max(minSide, abs(local.y) * 2) : initial.size.height
            if proportional {
                let scaleW = newW / max(1, initial.size.width)
                let scaleH = newH / max(1, initial.size.height)
                let scale = max(scaleW, scaleH)
                newW = max(minSide, initial.size.width * scale)
                newH = max(minSide, newW / max(0.01, aspect))
                if newH < minSide {
                    newH = minSide
                    newW = minSide * aspect
                }
            }
            result.size = CGSize(width: newW, height: newH)
            result.clamp(to: pageBounds, preserveAspect: proportional)
            return result
        }

        // Resize with opposite corner/edge anchored in page space
        let anchorLocal = initial.toLocalPoint(anchorPagePoint)
        let dragLocal = initial.toLocalPoint(dragPagePoint)

        var newW = initial.size.width
        var newH = initial.size.height
        if handle.signX != 0 {
            newW = max(minSide, handle.signX * (dragLocal.x - anchorLocal.x))
        }
        if handle.signY != 0 {
            newH = max(minSide, handle.signY * (dragLocal.y - anchorLocal.y))
        }
        if proportional {
            let scaleW = newW / max(1, initial.size.width)
            let scaleH = newH / max(1, initial.size.height)
            let scale = max(scaleW, scaleH)
            newW = max(minSide, initial.size.width * scale)
            newH = max(minSide, newW / max(0.01, aspect))
            if newH < minSide {
                newH = minSide
                newW = minSide * aspect
            }
        }

        let newCenterLocal = CGPoint(
            x: handle.signX == 0 ? 0 : anchorLocal.x + handle.signX * newW / 2,
            y: handle.signY == 0 ? 0 : anchorLocal.y + handle.signY * newH / 2
        )
        result.size = CGSize(width: newW, height: newH)
        result.center = initial.toPagePoint(newCenterLocal)
        result.clamp(to: pageBounds, preserveAspect: proportional)
        return result
    }

    private func normalizeAngle(_ degrees: Double) -> Double {
        var d = degrees.truncatingRemainder(dividingBy: 360.0)
        if d < 0 { d += 360.0 }
        return d
    }
}
