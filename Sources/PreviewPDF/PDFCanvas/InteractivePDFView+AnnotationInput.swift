import AppKit
import PDFKit

extension InteractivePDFView {
    struct AnnotationDragSession {
        let annotation: PDFAnnotation
        let sourcePage: PDFPage
        let sourcePageIndex: Int
        let originalBounds: CGRect
        var previousBounds: CGRect
        var currentPage: PDFPage
        let pointerOffsetInPage: CGPoint
        let startViewPoint: CGPoint
        let mouseDownEvent: NSEvent
        var hasExceededDragThreshold: Bool = false
        var proposedBounds: CGRect?
    }

    func handleAnnotationMouseDown(_ event: NSEvent) -> Bool {
        consumesTextBoxDismissal = false
        consumesStickyNoteDismissal = false
        pendingTextBoxPlacement = nil
        pendingTextCaret = nil
        let viewPoint = convert(event.locationInWindow, from: nil)
        if let editing = coordinator?.parent.textBoxEditing, editing.page.document === document {
            consumesTextBoxDismissal = true
            if !isTextBoxEditingControl(atWindowPoint: event.locationInWindow) { dismissTextBoxEditor() }
            return true
        }
        if coordinator?.parent.selectedTextBoxes.isEmpty == false, dismissTextBoxSelectionOnClick(event) {
            consumesTextBoxDismissal = true
            return true
        }
        if wasStickyNotePopoverJustDismissed(by: event) {
            dismissStickyNotePopover(commit: true)
            consumesStickyNoteDismissal = true
            return true
        }
        if selectedStickyNote != nil, dismissStickyNoteSelectionOnClick(event) {
            consumesStickyNoteDismissal = true
            return true
        }
        guard let page = page(for: viewPoint, nearest: true),
              let doc = document else {
            return false
        }
        let pagePoint = convert(viewPoint, to: page)
        let pageIndex = doc.index(for: page)
        let extendingTextBoxSelection = event.modifierFlags.contains(.shift)
        let hitTextBox = page.annotation(at: pagePoint).flatMap { $0.type == "FreeText" ? $0 : nil }
        if [.browse, .freeText].contains(interactionMode), document?.canBeAnnotated == true,
           let hitTextBox, extendingTextBoxSelection, event.clickCount == 1 {
            coordinator?.parent.onTextBoxSelectionChanged?(hitTextBox, true)
            window?.makeFirstResponder(self)
            return true
        }
        if [.browse, .stickyNote].contains(interactionMode),
           event.clickCount == 2, let note = hitStickyNote(atPagePoint: pagePoint, on: page) {
            selectStickyNote(note)
            editStickyNote(note, at: pagePoint, on: page)
            return true
        }

        switch interactionMode {
        case .browse, .freeText:
            if event.clickCount == 2, let hitTextBox {
                pendingTextCaret = (page, pagePoint)
                coordinator?.parent.onFreeTextAnnotationTapped?(hitTextBox, pageIndex, displayBox)
                return true
            }
            if event.clickCount == 1,
               let hit = PDFDocumentEngine.movableAnnotation(at: pagePoint, on: page) {
                beginAnnotationDrag(hit, on: page, pageIndex: pageIndex, pagePoint: pagePoint, viewPoint: viewPoint, event: event)
                return true
            }
            guard interactionMode == .freeText else { return false }
            if page.bounds(for: displayBox).contains(pagePoint) {
                pendingTextBoxPlacement = (page, viewPoint)
            }
        case .highlight, .underline, .strikeOut:
            return false
        case .stickyNote:
            if event.clickCount == 1,
               let hit = PDFDocumentEngine.movableAnnotation(at: pagePoint, on: page) {
                beginAnnotationDrag(hit, on: page, pageIndex: pageIndex, pagePoint: pagePoint, viewPoint: viewPoint, event: event)
                return true
            }
            if page.bounds(for: displayBox).contains(pagePoint) {
                editStickyNote(at: pagePoint, on: page)
            }
        case .placeSignature:
            hideLiveImagePreview()
            coordinator?.parent.onSignaturePlacementRequested?(pagePoint, pageIndex)
        case .placeImage:
            hideLiveImagePreview()
            coordinator?.parent.onImagePlacementRequested?(pagePoint, pageIndex)
        case .ink, .rectangle, .ellipse, .line, .arrow, .redact:
            guard page.bounds(for: displayBox).contains(pagePoint) else { return true }
            activeInkPage = page
            activeStrokePoints = [pagePoint]
            ensureLiveStrokeLayer(startingAt: viewPoint)
        case .eraseInk:
            coordinator?.parent.onEraseInk?(pagePoint, pageIndex)
        }
        return true
    }

    func handleAnnotationMouseDragged(_ event: NSEvent) -> Bool {
        if consumesTextBoxDismissal || consumesStickyNoteDismissal || pendingTextBoxPlacement != nil { return true }
        if var drag = activeAnnotationDrag {
            let viewPoint = convert(event.locationInWindow, from: nil)
            if !drag.hasExceededDragThreshold {
                guard hypot(viewPoint.x - drag.startViewPoint.x, viewPoint.y - drag.startViewPoint.y) >= 3.0 else {
                    return true
                }
                drag.hasExceededDragThreshold = true
                if drag.annotation.type == "FreeText" { beginTextBoxDragPicture(of: drag.annotation, on: drag.sourcePage) }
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
            if drag.annotation.type == "FreeText" {
                drag.currentPage = targetPage
                drag.proposedBounds = TextBoxDraft.clamped(newBounds, to: pageBounds)
                activeAnnotationDrag = drag
                moveTextBoxDragPicture(to: drag.proposedBounds ?? newBounds, on: targetPage)
                updateDragSelectionLayer(around: convert(drag.proposedBounds ?? newBounds, from: targetPage))
                return true
            }
            let previousPage = drag.currentPage
            let previousBounds = drag.previousBounds
            if targetPage !== drag.currentPage {
                drag.currentPage.removeAnnotation(drag.annotation)
                targetPage.addAnnotation(drag.annotation)
                drag.currentPage = targetPage
            }
            drag.annotation.bounds = newBounds
            drag.previousBounds = newBounds
            activeAnnotationDrag = drag
            positionTextBoxGrips()

            updateDragSelectionLayer(around: convert(newBounds, from: targetPage))
            annotationsChanged(on: previousPage)
            if targetPage !== previousPage {
                annotationsChanged(on: targetPage)
                invalidateAnnotationDirtyRect(previousBounds: nil, currentBounds: previousBounds, on: previousPage)
                invalidateAnnotationDirtyRect(previousBounds: nil, currentBounds: newBounds, on: targetPage)
            } else {
                invalidateAnnotationDirtyRect(previousBounds: previousBounds, currentBounds: newBounds, on: targetPage)
            }
            return true
        }
        if interactionMode == .eraseInk {
            let point = convert(event.locationInWindow, from: nil)
            if let page = page(for: point, nearest: false), let document {
                coordinator?.parent.onEraseInk?(convert(point, to: page), document.index(for: page))
            }
            return true
        }
        guard let page = activeInkPage else {
            return false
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
            return true
        }
        activeStrokePoints.append(pagePoint)
        appendPointToLiveStroke(viewPoint)
        return true
    }

    enum MouseUpAction {
        case handled
        case replay(NSEvent)
        case forward
    }

    func finishAnnotationGesture(_ event: NSEvent) -> MouseUpAction {
        if consumesTextBoxDismissal {
            consumesTextBoxDismissal = false
            return .handled
        }
        if consumesStickyNoteDismissal {
            consumesStickyNoteDismissal = false
            return .handled
        }
        if finishTextBoxPlacement(event) { return .handled }
        if let drag = activeAnnotationDrag {
            activeAnnotationDrag = nil
            if drag.annotation.type == "FreeText" {
                coordinator?.parent.onTextBoxSelectionChanged?(drag.annotation, false)
                window?.makeFirstResponder(self)
                if let bounds = drag.proposedBounds {
                    coordinator?.parent.onTextBoxChanged?(drag.annotation, bounds, drag.currentPage, displayBox)
                }
                endTextBoxDragPictureOnceDrawn()
                clearDragSelectionLayer()
                clearSnapGuides()
                positionTextBoxGrips()
                return .handled
            }
            if drag.annotation.type == "Text" {
                selectStickyNote(drag.annotation)
                window?.makeFirstResponder(self)
            }
            positionTextBoxGrips()
            clearDragSelectionLayer()
            clearSnapGuides()
            if drag.hasExceededDragThreshold {
                NSCursor.openHand.set()
                annotationsChanged(on: drag.currentPage)
                invalidateAnnotationDirtyRect(previousBounds: drag.previousBounds, currentBounds: drag.annotation.bounds, on: drag.currentPage)
                let targetIndex = document?.index(for: drag.currentPage) ?? drag.sourcePageIndex
                coordinator?.parent.onAnnotationMoved?(
                    drag.annotation,
                    drag.sourcePageIndex,
                    drag.originalBounds,
                    targetIndex,
                    drag.annotation.bounds
                )
                return .handled
            }
            if drag.annotation.type == "Text" {
                return .handled
            }
            return .replay(drag.mouseDownEvent)
        }
        if interactionMode == .eraseInk { return .handled }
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
            return .handled
        }
        return .forward
    }

    func handleInteractionModeTransition(from oldMode: PDFInteractionMode, to newMode: PDFInteractionMode) {
        if oldMode == .eraseInk {
            finishActiveEraseSessionIfNeeded()
        }
        if newMode != .eraseInk && !isPencilEraserActive {
            hideEraserVisuals()
        }
        if stickyNotePopover?.isShown == true {
            dismissStickyNotePopover(commit: true)
        }
        if newMode != .browse && newMode != .stickyNote {
            selectStickyNote(nil)
        }
        if let page = activeInkPage, let doc = document {
            let pageIndex = doc.index(for: page)
            let points = activeStrokePoints
            activeStrokePoints.removeAll()
            activeInkPage = nil
            liveStrokeLayer?.removeFromSuperlayer()
            liveStrokeLayer = nil
            if oldMode == .ink, points.count >= 2, pageIndex != NSNotFound {
                coordinator?.parent.onInkStrokeCompleted?(points, pageIndex)
            }
        }
        if newMode == .browse {
            cursorBadgeLayer?.isHidden = true
            hideLiveImagePreview()
            NSCursor.arrow.set()
            window?.invalidateCursorRects(for: self)
        }
    }

    func finishTextMarkup() {
        if let subtype = interactionMode.markupSubtype,
           let selection = currentSelection,
           !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            coordinator?.parent.onMarkupSelectionCompleted?(selection, subtype)
            currentSelection = nil
        }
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
            previousBounds: annotation.bounds,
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

    func invalidateAnnotationDirtyRect(previousBounds: CGRect?, currentBounds: CGRect, on page: PDFPage) {
        // Covers selection outline (2pt), border/stroke width, handles, and 8pt safety margin.
        let margin: CGFloat = 16.0
        let viewRect = Self.dirtyViewRect(
            previousPageBounds: previousBounds,
            currentPageBounds: currentBounds,
            on: page,
            convertRect: { self.convert($0, from: $1) },
            margin: margin
        )
        let clampedViewRect = viewRect.intersection(bounds)
        if !clampedViewRect.isNull, !clampedViewRect.isEmpty {
            setNeedsDisplay(clampedViewRect)
        }
        if let docView = documentView {
            let docRect = docView.convert(viewRect, from: self).intersection(docView.bounds)
            if !docRect.isNull, !docRect.isEmpty {
                docView.setNeedsDisplay(docRect)
            }
        }
        if let overlay = coordinator?.overlay(for: page) {
            let overlayRect = overlay.convert(viewRect, from: self).intersection(overlay.bounds)
            if !overlayRect.isNull, !overlayRect.isEmpty {
                overlay.setNeedsDisplay(overlayRect)
            }
        }
    }

    func updateDragSelectionLayer(around rect: CGRect) {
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

    func clearDragSelectionLayer() {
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
}
