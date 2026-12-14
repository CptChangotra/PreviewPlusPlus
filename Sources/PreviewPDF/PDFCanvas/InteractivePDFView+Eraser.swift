import AppKit
import PDFKit

extension InteractivePDFView {
    struct InkEraseSession {
        let page: PDFPage
        let pageIndex: Int
        let initialAnnotations: [PDFAnnotation]
        var cachedStrokes: [PDFInkEraser.CachedStroke]
        var lastPagePoint: CGPoint
        var didModify: Bool = false
    }

    var effectiveEraserMode: PDFEraserMode {
        if isPencilEraserActive { return .stroke }
        return isOptionHeldForEraser ? eraserMode.toggled : eraserMode
    }

    var isEraserActive: Bool {
        (interactionMode == .eraseInk || isPencilEraserActive) && !isReadOnlyPDF
    }

    private var eraserStrokeToleranceInPage: CGFloat {
        PDFEraserPreferences.strokeHitTolerance / max(scaleFactor, 0.01)
    }

    private var eraserPartialRadiusInPage: CGFloat {
        (eraserSize / 2.0) / max(scaleFactor, 0.01)
    }

    private var eraserSampleSpacingInPage: CGFloat {
        min(2.0, 2.0 / max(scaleFactor, 0.01))
    }

    // MARK: - Eraser Mouse & Tablet Input

    func handleEraserMouseDown(_ event: NSEvent) -> Bool {
        if event.subtype == .tabletPoint || event.subtype == .tabletProximity {
            isPencilEraserActive = event.pointingDeviceType == .eraser
        }
        guard isEraserActive else { return false }
        isOptionHeldForEraser = event.modifierFlags.contains(.option)

        let viewPoint = convert(event.locationInWindow, from: nil)
        guard let page = page(for: viewPoint, nearest: false),
              let doc = document else {
            return true
        }
        let pageIndex = doc.index(for: page)
        guard pageIndex != NSNotFound else { return true }
        let pagePoint = convert(viewPoint, to: page)

        let initialAnnotations = page.annotations
        let cachedStrokes = initialAnnotations.compactMap { PDFInkEraser.makeCachedStroke(for: $0) }

        var session = InkEraseSession(
            page: page,
            pageIndex: pageIndex,
            initialAnnotations: initialAnnotations,
            cachedStrokes: cachedStrokes,
            lastPagePoint: pagePoint,
            didModify: false
        )

        var dirtyPageRect = CGRect.null
        switch effectiveEraserMode {
        case .stroke:
            // Single click in Stroke mode deletes only the topmost touched ink stroke.
            let tol = eraserStrokeToleranceInPage
            for idx in stride(from: session.cachedStrokes.count - 1, through: 0, by: -1) {
                let stroke = session.cachedStrokes[idx]
                let threshold = stroke.lineWidth / 2.0 + tol
                guard stroke.bounds.insetBy(dx: -threshold, dy: -threshold).contains(pagePoint) else {
                    continue
                }
                if PDFInkEraser.polylines(stroke.polylines, hitBy: pagePoint, threshold: threshold) {
                    page.removeAnnotation(stroke.annotation)
                    session.cachedStrokes.remove(at: idx)
                    session.didModify = true
                    dirtyPageRect = dirtyPageRect.union(stroke.bounds)
                    break
                }
            }
        case .partial:
            applyPartialErase(samples: [pagePoint], to: &session, dirtyPageRect: &dirtyPageRect)
        }

        activeEraseSession = session

        if !dirtyPageRect.isNull, !dirtyPageRect.isEmpty {
            annotationsChanged(on: page)
            invalidateAnnotationDirtyRect(previousBounds: nil, currentBounds: dirtyPageRect, on: page)
        }
        updateEraserVisuals(at: viewPoint)
        return true
    }

    func handleEraserMouseDragged(_ event: NSEvent) -> Bool {
        if event.subtype == .tabletPoint || event.subtype == .tabletProximity {
            isPencilEraserActive = event.pointingDeviceType == .eraser
        }
        guard var session = activeEraseSession else {
            return isEraserActive
        }
        isOptionHeldForEraser = event.modifierFlags.contains(.option)

        let viewPoint = convert(event.locationInWindow, from: nil)
        let pagePoint = convert(viewPoint, to: session.page)
        let samples = PDFInkEraser.samplePoints(
            from: session.lastPagePoint,
            to: pagePoint,
            maxSpacing: eraserSampleSpacingInPage
        )
        session.lastPagePoint = pagePoint

        var dirtyPageRect = CGRect.null
        switch effectiveEraserMode {
        case .stroke:
            applyStrokeErase(samples: samples, to: &session, dirtyPageRect: &dirtyPageRect)
        case .partial:
            applyPartialErase(samples: samples, to: &session, dirtyPageRect: &dirtyPageRect)
        }

        activeEraseSession = session

        if !dirtyPageRect.isNull, !dirtyPageRect.isEmpty {
            annotationsChanged(on: session.page)
            invalidateAnnotationDirtyRect(previousBounds: nil, currentBounds: dirtyPageRect, on: session.page)
        }
        updateEraserVisuals(at: viewPoint)
        return true
    }

    func handleEraserMouseUp(_ event: NSEvent) -> Bool {
        guard let session = activeEraseSession else {
            return isEraserActive
        }
        commitActiveEraseSession(session)
        let viewPoint = convert(event.locationInWindow, from: nil)
        updateEraserVisuals(at: viewPoint)
        return true
    }

    func finishActiveEraseSessionIfNeeded() {
        guard let session = activeEraseSession else { return }
        commitActiveEraseSession(session)
    }

    private func commitActiveEraseSession(_ session: InkEraseSession) {
        activeEraseSession = nil
        if session.didModify {
            let finalAnnotations = session.page.annotations
            coordinator?.parent.onInkEraseSessionCompleted?(
                session.pageIndex,
                session.initialAnnotations,
                finalAnnotations
            )
        }
    }

    // MARK: - Erase Application

    private func applyStrokeErase(
        samples: [CGPoint],
        to session: inout InkEraseSession,
        dirtyPageRect: inout CGRect
    ) {
        guard !samples.isEmpty, !session.cachedStrokes.isEmpty else { return }
        let tol = eraserStrokeToleranceInPage
        let sweepRect = boundingRect(of: samples)

        var idx = session.cachedStrokes.count - 1
        while idx >= 0 {
            let stroke = session.cachedStrokes[idx]
            let threshold = stroke.lineWidth / 2.0 + tol
            if stroke.bounds.insetBy(dx: -threshold, dy: -threshold).intersects(sweepRect) {
                var hit = false
                for pt in samples {
                    if stroke.bounds.insetBy(dx: -threshold, dy: -threshold).contains(pt),
                       PDFInkEraser.polylines(stroke.polylines, hitBy: pt, threshold: threshold) {
                        hit = true
                        break
                    }
                }
                if hit {
                    session.page.removeAnnotation(stroke.annotation)
                    session.cachedStrokes.remove(at: idx)
                    session.didModify = true
                    dirtyPageRect = dirtyPageRect.union(stroke.bounds)
                }
            }
            idx -= 1
        }
    }

    private func applyPartialErase(
        samples: [CGPoint],
        to session: inout InkEraseSession,
        dirtyPageRect: inout CGRect
    ) {
        guard !samples.isEmpty, !session.cachedStrokes.isEmpty else { return }
        let radius = eraserPartialRadiusInPage
        let sweepRect = boundingRect(of: samples)

        var idx = session.cachedStrokes.count - 1
        while idx >= 0 {
            let stroke = session.cachedStrokes[idx]
            let effectiveRadius = stroke.lineWidth / 2.0 + radius
            let expandedBounds = stroke.bounds.insetBy(dx: -effectiveRadius, dy: -effectiveRadius)
            if expandedBounds.intersects(sweepRect) {
                let relevantSamples = samples.filter { expandedBounds.contains($0) }
                if !relevantSamples.isEmpty {
                    let (fragments, modified) = PDFInkEraser.subtractCircles(
                        centers: relevantSamples,
                        radius: effectiveRadius,
                        from: stroke.polylines,
                        minimumLength: PDFEraserPreferences.minimumFragmentLength
                    )
                    if modified {
                        let replacements = fragments.compactMap {
                            PDFInkEraser.makeInkAnnotation(from: $0, copyingStyleFrom: stroke.annotation)
                        }
                        PDFInkEraser.replaceAnnotationPreservingZOrder(
                            stroke.annotation,
                            with: replacements,
                            on: session.page
                        )
                        let newCached = replacements.compactMap { PDFInkEraser.makeCachedStroke(for: $0) }
                        session.cachedStrokes.replaceSubrange(idx...idx, with: newCached)
                        session.didModify = true
                        dirtyPageRect = dirtyPageRect.union(stroke.bounds)
                    }
                }
            }
            idx -= 1
        }
    }

    private func boundingRect(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: - Cursor & Hover Feedback

    func hideEraserVisuals() {
        eraserCursorLayer?.isHidden = true
        eraserHoverLayer?.isHidden = true
    }

    func updateEraserVisuals(at viewPoint: CGPoint) {
        guard isEraserActive else {
            hideEraserVisuals()
            return
        }

        switch effectiveEraserMode {
        case .partial:
            eraserHoverLayer?.isHidden = true
            NSCursor.crosshair.set()
            showEraserCircleCursor(at: viewPoint, diameter: eraserSize)
        case .stroke:
            eraserCursorLayer?.isHidden = true
            NSCursor.crosshair.set()
            updateStrokeHoverHighlight(at: viewPoint)
        }
    }

    private func showEraserCircleCursor(at viewPoint: CGPoint, diameter: CGFloat) {
        wantsLayer = true
        let ring: CAShapeLayer
        if let existing = eraserCursorLayer {
            ring = existing
        } else {
            let created = CAShapeLayer()
            created.fillColor = NSColor.clear.cgColor
            created.strokeColor = NSColor.labelColor.withAlphaComponent(0.85).cgColor
            created.lineWidth = 1.25
            created.shadowColor = NSColor.windowBackgroundColor.cgColor
            created.shadowOpacity = 0.9
            created.shadowRadius = 1.0
            created.shadowOffset = .zero
            created.zPosition = 999
            layer?.addSublayer(created)
            eraserCursorLayer = created
            ring = created
        }

        let d = max(4.0, diameter)
        let rect = CGRect(x: 0, y: 0, width: d, height: d)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.isHidden = false
        ring.bounds = rect
        ring.path = CGPath(ellipseIn: rect, transform: nil)
        ring.position = viewPoint
        CATransaction.commit()
    }

    private func updateStrokeHoverHighlight(at viewPoint: CGPoint) {
        guard let page = page(for: viewPoint, nearest: false) else {
            eraserHoverLayer?.isHidden = true
            return
        }
        let pagePoint = convert(viewPoint, to: page)
        guard let hit = PDFInkEraser.hitTestTopmostInk(
            at: pagePoint,
            on: page,
            tolerance: eraserStrokeToleranceInPage
        ) else {
            eraserHoverLayer?.isHidden = true
            return
        }

        let lines = PDFInkEraser.polylines(from: hit)
        guard !lines.isEmpty else {
            eraserHoverLayer?.isHidden = true
            return
        }

        wantsLayer = true
        let hover: CAShapeLayer
        if let existing = eraserHoverLayer {
            hover = existing
        } else {
            let created = CAShapeLayer()
            created.fillColor = NSColor.clear.cgColor
            created.strokeColor = NSColor.systemRed.withAlphaComponent(0.55).cgColor
            created.lineCap = .round
            created.lineJoin = .round
            created.zPosition = 998
            layer?.addSublayer(created)
            eraserHoverLayer = created
            hover = created
        }

        let path = CGMutablePath()
        for line in lines where line.count >= 2 {
            let startView = convert(line[0], from: page)
            path.move(to: startView)
            for pt in line.dropFirst() {
                path.addLine(to: convert(pt, from: page))
            }
        }
        let strokeWidth = max(0.5, hit.border?.lineWidth ?? 2.0)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hover.isHidden = false
        hover.lineWidth = (strokeWidth + 4.0) * max(scaleFactor, 0.25)
        hover.path = path
        CATransaction.commit()
    }
}
