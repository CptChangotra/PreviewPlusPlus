import AppKit
import PDFKit
import PreviewCore

extension InteractivePDFView {
    static let supportedImageDragTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        .png,
        .tiff,
        NSPasteboard.PasteboardType("public.jpeg"),
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("public.image")
    ]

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
        let signature = SignatureImage.placementSize(for: image.size)
        let targetWidth: CGFloat = isSignature ? signature.width : min(220, max(80, image.size.width))
        let aspect = image.size.width > 0 ? (image.size.height / image.size.width) : 1.0
        let targetHeight: CGFloat = isSignature ? signature.height : (targetWidth * aspect)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.isHidden = false
        previewLayer.contents = image
        // Dark ink would disappear against a dark page until it is placed.
        previewLayer.backgroundColor = isSignature && usesDarkPages.withLock { $0 } ? CGColor(gray: 1, alpha: 0.85) : nil
        previewLayer.contentsGravity = .resizeAspect
        previewLayer.bounds = CGRect(x: 0, y: 0, width: targetWidth * zoom, height: targetHeight * zoom)
        previewLayer.position = viewPoint
        CATransaction.commit()
    }

    func hideLiveImagePreview() {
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

    func updatePointerPreview(at point: CGPoint) {
        updateCursorBadge(at: point)
        if (interactionMode == .placeImage || interactionMode == .placeSignature), let image = pendingPlacementImage {
            showLiveImagePreview(image, at: point, isSignature: interactionMode == .placeSignature)
        }
    }

    /// Mouse events place a tool's indicator only once the pointer moves, so a tool armed from the
    /// keyboard asks where the pointer is resting.
    func showPreviewUnderRestingPointer() {
        guard let window, let location = pointerLocationInWindow(window) else { return }
        let point = convert(location, from: nil)
        guard visibleRect.contains(point) else { return }
        updatePointerPreview(at: point)
        if isEraserActive {
            updateEraserVisuals(at: point)
        }
    }

    func previewImageDrop(_ sender: NSDraggingInfo) -> Bool {
        guard let image = extractDroppedImage(from: sender.draggingPasteboard) else { return false }
        let point = convert(sender.draggingLocation, from: nil)
        showLiveImagePreview(image, at: point, isSignature: false)
        return true
    }

    func completeImageDrop(_ sender: NSDraggingInfo) -> Bool? {
        hideLiveImagePreview()
        guard let image = extractDroppedImage(from: sender.draggingPasteboard) else {
            return nil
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
