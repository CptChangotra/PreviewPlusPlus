import AppKit
import PDFKit

/// Shows a text box under the pointer while it is dragged.
///
/// Moving the annotation itself on every mouse event makes PDFKit draw its page tiles again, which flickers and lags.
/// These are two pictures above the page instead: the box, and the page without it over the place it came from.
struct TextBoxDragPicture {
    let box = CALayer()
    let cover = CALayer()
    let sourcePage: PDFPage
    let sourceBounds: CGRect
    /// Where the box is now, so it stays on its page when the page scrolls.
    var bounds: CGRect
    var page: PDFPage
    var scrollObserver: NSObjectProtocol?
}

extension InteractivePDFView {
    func beginTextBoxDragPicture(of annotation: PDFAnnotation, on page: PDFPage) {
        endTextBoxDragPicture()
        var picture = TextBoxDragPicture(
            sourcePage: page, sourceBounds: annotation.bounds, bounds: annotation.bounds, page: page
        )
        let frame = convert(annotation.bounds, from: page)
        let isDark = usesDarkPages.withLock { $0 }
        let transform = pageDrawTransform(for: page, in: self)

        picture.box.contents = pictureImage(of: frame) { context in
            context.concatenate(transform)
            // PDFKit applies the page's rotation and crop itself here.
            annotation.draw(with: self.displayBox, in: context)
        }.flatMap { isDark ? Self.darkened($0) : $0 }

        let wasShown = annotation.shouldDisplay
        annotation.shouldDisplay = false
        picture.cover.contents = pictureImage(of: frame) { context in
            context.concatenate(transform)
            PDFPageRendering(isDark: isDark).draw(page, to: context)
        }
        annotation.shouldDisplay = wasShown

        wantsLayer = true
        for (layer, depth) in [(picture.cover, 994), (picture.box, 995)] {
            layer.zPosition = CGFloat(depth)
            layer.contentsGravity = .resize
            self.layer?.addSublayer(layer)
        }
        if let clipView = documentView?.enclosingScrollView?.contentView {
            clipView.postsBoundsChangedNotifications = true
            picture.scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clipView, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let picture = self.textBoxDragPicture else { return }
                    self.moveTextBoxDragPicture(to: picture.bounds, on: picture.page)
                }
            }
        }
        textBoxDragPicture = picture
        moveTextBoxDragPicture(to: annotation.bounds, on: page)
    }

    func moveTextBoxDragPicture(to bounds: CGRect, on page: PDFPage) {
        guard let picture = textBoxDragPicture else { return }
        textBoxDragPicture?.bounds = bounds
        textBoxDragPicture?.page = page
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.cover.frame = convert(picture.sourceBounds, from: picture.sourcePage)
        picture.box.frame = convert(bounds, from: page)
        CATransaction.commit()
    }

    func endTextBoxDragPicture() {
        if let observer = textBoxDragPicture?.scrollObserver { NotificationCenter.default.removeObserver(observer) }
        textBoxDragPicture?.box.removeFromSuperlayer()
        textBoxDragPicture?.cover.removeFromSuperlayer()
        textBoxDragPicture = nil
    }

    /// PDFKit draws the dropped box a moment later. Until then the pictures stand in for it.
    func endTextBoxDragPictureOnceDrawn() {
        guard let box = textBoxDragPicture?.box else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            // Another drag may have started since.
            if self?.textBoxDragPicture?.box === box { self?.endTextBoxDragPicture() }
        }
    }

    private func pictureImage(of frame: CGRect, draw: (CGContext) -> Void) -> CGImage? {
        let scale = window?.backingScaleFactor ?? 2
        let width = Int((frame.width * scale).rounded(.up)), height = Int((frame.height * scale).rounded(.up))
        guard width > 0, height > 0, width * height <= 40_000_000, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else { return nil }
        context.scaleBy(x: CGFloat(width) / frame.width, y: CGFloat(height) / frame.height)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        draw(context)
        return context.makeImage()
    }

    /// The dark page colors for a picture that is see-through around its text.
    private static func darkened(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: image.bitmapInfo.rawValue
        ), let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.assumingMemoryBound(to: UInt32.self)
        let alphas = (0..<width * height).map { pixels[$0] >> 24 }
        func channels(_ pixel: UInt32, _ change: (UInt32) -> UInt32) -> UInt32 {
            change(pixel & 0xFF) | change(pixel >> 8 & 0xFF) << 8 | change(pixel >> 16 & 0xFF) << 16
        }
        for (index, alpha) in alphas.enumerated() where alpha > 0 {
            pixels[index] = channels(pixels[index]) { min(255, ($0 * 255 + alpha / 2) / alpha) }
        }
        PDFDarkPalette.apply(to: pixels, width: width, height: height, rowLength: width)
        for (index, alpha) in alphas.enumerated() {
            pixels[index] = alpha << 24 | channels(pixels[index]) { ($0 * alpha + 127) / 255 }
        }
        return context.makeImage()
    }
}
