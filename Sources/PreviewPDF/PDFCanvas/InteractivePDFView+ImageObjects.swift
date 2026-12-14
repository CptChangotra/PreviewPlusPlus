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
            case move(startPagePoint: CGPoint, startCenter: CGPoint)
            case resize(handle: ImageObjectHandle, initialDraft: ImageObjectDraft, anchorPagePoint: CGPoint)
            case rotate(initialRotation: Double, startAngle: Double)
            case cropHandle(handle: ImageObjectHandle, initialDraft: ImageObjectDraft, startLocal: CGPoint)
            case cropPan(initialDraft: ImageObjectDraft, startLocal: CGPoint)
        }

        let annotation: PDFAnnotation
        let page: PDFPage
        let kind: Kind
        var hasDragged: Bool = false
    }

    var isReadOnlyPDF: Bool {
        guard let document else { return true }
        return document.isEncrypted || document.isLocked || !document.allowsCommenting
    }

    var currentImageObjectDraft: (annotation: PDFAnnotation, page: PDFPage, draft: ImageObjectDraft, isCropping: Bool)? {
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

        let targetPage = bestPage ?? currentPage ?? doc.page(at: 0)!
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
                activeImageInteraction = ImageInteractionSession(
                    annotation: current.annotation,
                    page: current.page,
                    kind: .cropHandle(handle: handle, initialDraft: current.draft, startLocal: local)
                )
                return true
            }
            let pagePoint = convert(viewPoint, to: current.page)
            if current.draft.contains(pagePoint) {
                let local = current.draft.toLocalPoint(pagePoint)
                activeImageInteraction = ImageInteractionSession(
                    annotation: current.annotation,
                    page: current.page,
                    kind: .cropPan(initialDraft: current.draft, startLocal: local)
                )
                return true
            }
            // Click outside commits crop
            coordinator?.parent.onImageObjectCommit?()
            annotationsChanged(on: current.page)
            if let overlay = coordinator?.overlay(for: current.page) {
                overlay.setNeedsDisplay(overlay.bounds)
            }
            return true
        }

        // 2. If an image is selected, check its resize / rotate handles first
        if let current = currentImageObjectDraft,
           let handle = hitImageHandle(atViewPoint: viewPoint, draft: current.draft, on: current.page, isCropping: false) {
            let pagePoint = convert(viewPoint, to: current.page)
            if handle == .rotate {
                coordinator?.parent.onImageObjectTransformBegin?(.rotate, current.annotation)
                let angle = atan2(pagePoint.y - current.draft.center.y, pagePoint.x - current.draft.center.x) * 180.0 / .pi
                activeImageInteraction = ImageInteractionSession(
                    annotation: current.annotation,
                    page: current.page,
                    kind: .rotate(initialRotation: current.draft.rotation, startAngle: Double(angle))
                )
                return true
            }
            coordinator?.parent.onImageObjectTransformBegin?(.resize, current.annotation)
            let anchorLocal = CGPoint(
                x: -handle.signX * current.draft.size.width / 2,
                y: -handle.signY * current.draft.size.height / 2
            )
            let anchorPage = current.draft.toPagePoint(anchorLocal)
            activeImageInteraction = ImageInteractionSession(
                annotation: current.annotation,
                page: current.page,
                kind: .resize(handle: handle, initialDraft: current.draft, anchorPagePoint: anchorPage)
            )
            return true
        }

        // 3. Hit-test Preview++ image stamps (true rotated shape)
        if let hit = hitImageAnnotation(atViewPoint: viewPoint) {
            window?.makeFirstResponder(self)
            coordinator?.parent.onImageObjectSelected?(hit.annotation)
            if event.clickCount == 2 {
                coordinator?.parent.onImageObjectCropBegin?(hit.annotation)
                return true
            }
            let pagePoint = convert(viewPoint, to: hit.page)
            coordinator?.parent.onImageObjectTransformBegin?(.move, hit.annotation)
            activeImageInteraction = ImageInteractionSession(
                annotation: hit.annotation,
                page: hit.page,
                kind: .move(startPagePoint: pagePoint, startCenter: hit.draft.center)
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
        let pagePoint = convert(viewPoint, to: interaction.page)
        let pageBounds = interaction.page.bounds(for: displayBox)
        interaction.hasDragged = true
        activeImageInteraction = interaction

        guard var draft = coordinator?.parent.imageObjectSession?.draft else { return true }

        switch interaction.kind {
        case .move(let startPagePoint, let startCenter):
            draft.center = CGPoint(
                x: startCenter.x + (pagePoint.x - startPagePoint.x),
                y: startCenter.y + (pagePoint.y - startPagePoint.y)
            )
            draft.clamp(to: pageBounds)
            coordinator?.parent.imageObjectSession?.draft = draft
            coordinator?.parent.onImageObjectDraftUpdated?(draft)

        case .rotate(let initialRotation, let startAngle):
            let currentAngle = Double(atan2(pagePoint.y - draft.center.y, pagePoint.x - draft.center.x) * 180.0 / .pi)
            var newRotation = initialRotation + (currentAngle - startAngle)
            newRotation = normalizeAngle(newRotation)

            // Viewer-relative angle for snapping
            let pageRot = Double(((interaction.page.rotation % 360) + 360) % 360)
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
            coordinator?.parent.onImageObjectDraftUpdated?(draft)

        case .resize(let handle, let initialDraft, let anchorPagePoint):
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
            coordinator?.parent.onImageObjectDraftUpdated?(draft)

        case .cropPan(let initialDraft, let startLocal):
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
            coordinator?.parent.onImageObjectDraftUpdated?(draft)

        case .cropHandle(let handle, let initialDraft, let startLocal):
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
            coordinator?.parent.onImageObjectDraftUpdated?(draft)
        }
        if let overlay = coordinator?.overlay(for: interaction.page) {
            overlay.setNeedsDisplay(overlay.bounds)
        }
        return true
    }

    func handleImageMouseUp(_ event: NSEvent) -> Bool {
        guard let interaction = activeImageInteraction else { return false }
        activeImageInteraction = nil
        switch interaction.kind {
        case .cropPan, .cropHandle:
            if let overlay = coordinator?.overlay(for: interaction.page) {
                overlay.setNeedsDisplay(overlay.bounds)
            }
            // Stay in crop mode until Return or outside click
            return true
        case .move, .resize, .rotate:
            if interaction.hasDragged {
                coordinator?.parent.onImageObjectCommit?()
            } else {
                coordinator?.parent.onImageObjectCancel?()
            }
            annotationsChanged(on: interaction.page)
            if let overlay = coordinator?.overlay(for: interaction.page) {
                overlay.setNeedsDisplay(overlay.bounds)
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
                coordinator?.parent.onImageObjectCommit?()
                return true
            }
            if let selected, !isReadOnlyPDF {
                coordinator?.parent.onImageObjectCropBegin?(selected)
                return true
            }
        }

        // Escape cancels crop/transform or deselects image
        if event.keyCode == 53 {
            if phase == .cropping || activeImageInteraction != nil {
                activeImageInteraction = nil
                coordinator?.parent.onImageObjectCancel?()
                coordinator?.invalidateAnnotationsDisplay(in: self)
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
