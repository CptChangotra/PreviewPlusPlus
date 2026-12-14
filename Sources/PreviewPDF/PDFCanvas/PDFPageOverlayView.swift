import AppKit
import PDFKit
import PreviewCore
import VisionKit

final class PDFPageOverlayView: NSView {
    weak var pdfView: PDFView?
    weak var page: PDFPage?
    weak var coordinator: PDFCanvasView.Coordinator?

    init(pdfView: PDFView, page: PDFPage, coordinator: PDFCanvasView.Coordinator) {
        self.pdfView = pdfView
        self.page = page
        self.coordinator = coordinator
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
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
            if let pdfView = pdfView as? InteractivePDFView {
                pdfView.updateInlineTextGeometry(in: self)
                pdfView.focusTextBoxEditor()
                pdfView.positionTextBoxGrips()
            }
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

    func containsVisibleResizeGrip(at point: NSPoint) -> Bool {
        textBoxResizeGrips.values.contains { !$0.isHidden && $0.frame.contains(point) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        let hitsEditor = inlineTextEditor.map { !$0.isHidden && $0.frame.contains(local) } ?? false
        if hitsEditor || containsVisibleResizeGrip(at: local) {
            return super.hitTest(point)
        }
        if let pdfView = pdfView as? InteractivePDFView, let page {
            let pointInPDFView = pdfView.convert(local, from: self)
            if coordinator?.parent.imageObjectPhase == .cropping {
                return nil
            }
            if let current = pdfView.currentImageObjectDraft, current.page === page,
               pdfView.hitImageHandle(atViewPoint: pointInPDFView, draft: current.draft, on: page, isCropping: current.isCropping) != nil {
                return nil
            }
            if pdfView.hitImageAnnotation(atViewPoint: pointInPDFView) != nil {
                return nil
            }
            if coordinator?.parent.interactionMode == .browse {
                let pointOnPage = pdfView.convert(pointInPDFView, to: page)
                if page.annotation(at: pointOnPage)?.type == "FreeText" {
                    return nil
                }
            }
        }
        guard coordinator?.parent.interactionMode == .browse, let overlay = textOverlay else { return nil }
        let overlayPoint = overlay.convert(point, from: superview)
        return overlay.hasText(at: overlayPoint) ? super.hitTest(point) : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let page, let pdfView, let coordinator else { return }
        for annotation in coordinator.parent.selectedTextBoxes where annotation.page === page {
            let frame = convert(pdfView.convert(annotation.bounds, from: page), from: pdfView)
            NSColor.controlAccentColor.setStroke()
            let outline = NSBezierPath(rect: frame)
            outline.lineWidth = 1
            outline.stroke()
        }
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
        drawImageObjectOverlay()
    }

    private func drawImageObjectOverlay() {
        guard let page, let pdfView = pdfView as? InteractivePDFView, let coordinator else { return }
        let activeSession = coordinator.parent.imageObjectSession
        let isSessionOnThisPage = activeSession?.page === page
        let selectedAnn = coordinator.parent.selectedImageAnnotation
        let isSelectedOnThisPage = selectedAnn?.page === page

        guard isSessionOnThisPage || isSelectedOnThisPage else { return }

        let draft: ImageObjectDraft
        let isCropping: Bool
        let underlyingBounds: CGRect?
        let isTransforming: Bool

        if let activeSession, isSessionOnThisPage {
            draft = activeSession.draft
            isCropping = coordinator.parent.imageObjectPhase == .cropping
            underlyingBounds = activeSession.annotation?.bounds
            isTransforming = true
        } else if let selectedAnn,
                  let doc = pdfView.document,
                  case let idx = doc.index(for: page), idx != NSNotFound,
                  let resolved = PDFImageStampStore.draft(from: selectedAnn, on: page, pageIndex: idx) {
            draft = resolved
            isCropping = false
            underlyingBounds = nil
            isTransforming = false
        } else {
            return
        }

        guard let cg = NSGraphicsContext.current?.cgContext else { return }

        // 1. When transforming or cropping, paint underlying PDF page content over the original annotation rect
        // so the committed annotation stays hidden without mutating the PDFAnnotation.
        if isTransforming, let underlyingBounds {
            let hideRect = convert(pdfView.convert(underlyingBounds, from: page), from: pdfView).insetBy(dx: -8, dy: -8)
            cg.saveGState()
            cg.clip(to: hideRect)
            NSColor.white.setFill()
            hideRect.fill()
            if let pageRef = page.pageRef {
                let pageBounds = page.bounds(for: pdfView.displayBox)
                let viewPageRect = convert(pdfView.convert(pageBounds, from: page), from: pdfView)
                let pdfBox: CGPDFBox = pdfView.displayBox == .mediaBox ? .mediaBox : .cropBox
                let drawTransform = pageRef.getDrawingTransform(pdfBox, rect: viewPageRect, rotate: 0, preserveAspectRatio: true)
                cg.concatenate(drawTransform)
                cg.drawPDFPage(pageRef)
            }
            cg.restoreGState()

            // 2. Draw live draft image (or full uncropped image + dimmed outside area in crop mode)
            let viewCenter = convert(pdfView.convert(draft.center, from: page), from: pdfView)
            let pX = convert(pdfView.convert(draft.toPagePoint(CGPoint(x: draft.size.width / 2, y: 0)), from: page), from: pdfView)
            let pY = convert(pdfView.convert(draft.toPagePoint(CGPoint(x: 0, y: draft.size.height / 2)), from: page), from: pdfView)
            let vx = CGPoint(x: pX.x - viewCenter.x, y: pX.y - viewCenter.y)
            let vy = CGPoint(x: pY.x - viewCenter.x, y: pY.y - viewCenter.y)
            let viewW = max(1, hypot(vx.x, vx.y) * 2)
            let viewH = max(1, hypot(vy.x, vy.y) * 2)
            let viewAngle = atan2(vx.y, vx.x)

            cg.saveGState()
            cg.translateBy(x: viewCenter.x, y: viewCenter.y)
            cg.rotate(by: viewAngle)
            let fullLocal = draft.fullImageLocalRect
            let scaleX = viewW / max(1, draft.size.width)
            let scaleY = viewH / max(1, draft.size.height)
            let fullViewRect = CGRect(
                x: fullLocal.minX * scaleX,
                y: fullLocal.minY * scaleY,
                width: fullLocal.width * scaleX,
                height: fullLocal.height * scaleY
            )
            let cropViewRect = CGRect(x: -viewW / 2, y: -viewH / 2, width: viewW, height: viewH)

            if isCropping {
                // Draw full uncropped image without tinting
                cg.draw(draft.image.cgImage, in: fullViewRect)
                // Dim outside crop rect using even-odd fill
                let dimPath = CGMutablePath()
                dimPath.addRect(fullViewRect)
                dimPath.addRect(cropViewRect)
                cg.addPath(dimPath)
                cg.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
                cg.fillPath(using: .evenOdd)
            } else {
                cg.clip(to: cropViewRect)
                cg.draw(draft.image.cgImage, in: fullViewRect)
            }
            cg.restoreGState()
        }

        // 3. Draw selection / crop outline and constant-size handles
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let c0 = convert(pdfView.convert(draft.toPagePoint(CGPoint(x: -draft.size.width / 2, y: -draft.size.height / 2)), from: page), from: pdfView)
        let c1 = convert(pdfView.convert(draft.toPagePoint(CGPoint(x: draft.size.width / 2, y: -draft.size.height / 2)), from: page), from: pdfView)
        let c2 = convert(pdfView.convert(draft.toPagePoint(CGPoint(x: draft.size.width / 2, y: draft.size.height / 2)), from: page), from: pdfView)
        let c3 = convert(pdfView.convert(draft.toPagePoint(CGPoint(x: -draft.size.width / 2, y: draft.size.height / 2)), from: page), from: pdfView)

        let boxPath = NSBezierPath()
        boxPath.move(to: c0)
        boxPath.line(to: c1)
        boxPath.line(to: c2)
        boxPath.line(to: c3)
        boxPath.close()

        if highContrast {
            NSColor.white.setStroke()
            boxPath.lineWidth = 3.0
            boxPath.stroke()
        }
        (isCropping ? NSColor.systemYellow : NSColor.controlAccentColor).setStroke()
        boxPath.lineWidth = highContrast ? 2.0 : 1.5
        boxPath.stroke()

        if !isCropping {
            let topMid = CGPoint(x: (c2.x + c3.x) / 2, y: (c2.y + c3.y) / 2)
            let rotPt = convert(pdfView.imageHandleViewPoint(.rotate, draft: draft, on: page), from: pdfView)
            let stem = NSBezierPath()
            stem.move(to: topMid)
            stem.line(to: rotPt)
            stem.lineWidth = highContrast ? 2.0 : 1.5
            NSColor.controlAccentColor.setStroke()
            stem.stroke()

            drawHandleCircle(at: rotPt, radius: 5.5, fill: .white, stroke: .controlAccentColor, highContrast: highContrast)
        }

        for handle in ImageObjectHandle.allCases where handle != .rotate {
            let pt = convert(pdfView.imageHandleViewPoint(handle, draft: draft, on: page), from: pdfView)
            drawHandleSquare(at: pt, size: 8.0, fill: .white, stroke: isCropping ? .systemYellow : .controlAccentColor, highContrast: highContrast)
        }

        // Angle readout while rotating
        if case .transforming(.rotate) = coordinator.parent.imageObjectPhase {
            let pageRot = Double(((page.rotation % 360) + 360) % 360)
            var viewerAngle = (draft.rotation - pageRot).truncatingRemainder(dividingBy: 360.0)
            if viewerAngle < 0 { viewerAngle += 360.0 }
            let text = "\(Int(round(viewerAngle)))°"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let attr = NSAttributedString(string: text, attributes: attrs)
            let textSize = attr.size()
            let rotPt = convert(pdfView.imageHandleViewPoint(.rotate, draft: draft, on: page), from: pdfView)
            let pillRect = CGRect(
                x: rotPt.x - textSize.width / 2 - 7,
                y: rotPt.y + 12,
                width: textSize.width + 14,
                height: textSize.height + 6
            )
            NSColor.black.withAlphaComponent(0.78).setFill()
            NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6).fill()
            attr.draw(at: CGPoint(x: pillRect.minX + 7, y: pillRect.minY + 3))
        }
    }

    private func drawHandleSquare(at center: CGPoint, size: CGFloat, fill: NSColor, stroke: NSColor, highContrast: Bool) {
        let rect = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        let path = NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = highContrast ? 2.0 : 1.5
        path.stroke()
    }

    private func drawHandleCircle(at center: CGPoint, radius: CGFloat, fill: NSColor, stroke: NSColor, highContrast: Bool) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let path = NSBezierPath(ovalIn: rect)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = highContrast ? 2.0 : 1.5
        path.stroke()
    }

    override func accessibilityChildren() -> [Any]? {
        var children = super.accessibilityChildren() ?? []
        guard let page, let pdfView = pdfView as? InteractivePDFView,
              let current = pdfView.currentImageObjectDraft, current.page === page else {
            return children
        }
        let bodyFrame = convert(pdfView.convert(current.draft.bounds, from: page), from: pdfView)
        let bodyEl = NSAccessibilityElement()
        bodyEl.setAccessibilityParent(self)
        bodyEl.setAccessibilityRole(.image)
        bodyEl.setAccessibilityLabel(current.isCropping ? "Crop" : "Image, selected")
        bodyEl.setAccessibilityFrameInParentSpace(bodyFrame)
        children.append(bodyEl)

        for handle in ImageObjectHandle.allCases {
            if current.isCropping && handle == .rotate { continue }
            let pt = convert(pdfView.imageHandleViewPoint(handle, draft: current.draft, on: page), from: pdfView)
            let el = NSAccessibilityElement()
            el.setAccessibilityParent(self)
            el.setAccessibilityRole(.handle)
            el.setAccessibilityLabel(current.isCropping ? "Crop \(handle.accessibilityLabel)" : handle.accessibilityLabel)
            el.setAccessibilityFrameInParentSpace(CGRect(x: pt.x - 7, y: pt.y - 7, width: 14, height: 14))
            children.append(el)
        }
        return children
    }
}
