import AppKit
import PDFKit

/// Gives everything PDFKit shows above the page tiles its dark page colors.
///
/// - Highlights, underlines, selected text and search hits multiply their color with what is below. On dark paper
///   that hides the mark and tints its text. Here they lighten with the dark palette's color instead, which leaves
///   white text white.
/// - Text boxes, drawings and shapes are pictures in their paper colors, so black ones vanish. Here a picture in
///   dark colors stands in for each.
///
/// PDFKit adds these layers and sets their colors whenever it likes, without telling the view: when a page scrolls
/// into view, on many scroll steps, and when the pointer enters or leaves a mark. A color is changed back the moment
/// it is set, because one frame in the wrong color is a visible flicker. New layers are looked for whenever Core
/// Animation puts a frame together, because a new page's layers join the others only then. PDFKit keeps layers for
/// a few pages only, however long the document is.
@MainActor
final class PDFDarkMarks {
    private static let multiply = "multiplyBlendMode"
    private static let lighten = "lightenBlendMode"
    private static var key: UInt8 = 0

    /// Shows one mark in its dark color, also when PDFKit sets the paper color again.
    @MainActor
    private final class Mark {
        private weak var layer: CALayer?
        private var paper: CGColor?
        private var dark: CGColor?
        private var observation: NSKeyValueObservation?

        init(_ layer: CALayer) {
            self.layer = layer
            recolor()
            observation = layer.observe(\.backgroundColor) { [weak self] _, _ in
                guard Thread.isMainThread else { return }   // Otherwise the next look at all marks finds it.
                MainActor.assumeIsolated { self?.recolor() }
            }
        }

        func recolor() {
            guard let layer, let color = layer.backgroundColor, color != dark, let original = NSColor(cgColor: color) else { return }
            let dark = PDFPageAppearance.displayColor(original, usesDarkPages: true).cgColor
            paper = color
            self.dark = dark
            show(dark)
        }

        func restore() {
            observation = nil
            if let paper, layer?.backgroundColor == dark { show(paper) }
        }

        private func show(_ color: CGColor) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.backgroundColor = color
            CATransaction.commit()
        }
    }

    /// An empty layer that Core Animation asks to lay itself out while it puts a frame together.
    private final class FrameLayer: CALayer {
        var onLayout: (@MainActor @Sendable () -> Void)?
        override func layoutSublayers() {
            guard Thread.isMainThread, let onLayout else { return }
            MainActor.assumeIsolated { onLayout() }
        }
    }

    private weak var view: PDFView?
    private var observer: CFRunLoopObserver?
    private weak var clipView: NSView?
    private var scrollObserver: (any NSObjectProtocol)?
    private let frameLayer = FrameLayer()

    init(view: PDFView) {
        self.view = view
        frameLayer.onLayout = { [weak self] in
            guard let self, isRunning else { return }
            update(isDark: true)
        }
    }

    var isRunning: Bool { observer != nil }

    func start() {
        followScrolling()
        guard observer == nil else { return }
        // Core Animation commits at 2,000,000.
        observer = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity([.beforeWaiting, .exit]).rawValue, true, 1_999_000
        ) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.lookInNextFrame() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func stop() {
        guard let observer else { return }
        CFRunLoopObserverInvalidate(observer)
        self.observer = nil
        scrollObserver.map(NotificationCenter.default.removeObserver)
        scrollObserver = nil
        clipView = nil
        frameLayer.removeFromSuperlayer()
    }

    private func followScrolling() {
        let current = view?.documentView?.enclosingScrollView?.contentView
        guard current !== clipView || scrollObserver == nil else { return }
        scrollObserver.map(NotificationCenter.default.removeObserver)
        scrollObserver = nil
        clipView = current
        guard let current else { return }
        // PDFKit follows the same notification to add pages, and was there first.
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: current, queue: nil
        ) { [weak self] _ in MainActor.assumeIsolated { self?.scrolled() } }
    }

    private func scrolled() {
        update(isDark: true)
        lookInNextFrame()
    }

    private func lookInNextFrame() {
        guard let layer = view?.layer else { return }
        if frameLayer.superlayer !== layer { layer.addSublayer(frameLayer) }
        frameLayer.setNeedsLayout()
    }

    func update(isDark: Bool) {
        // Document, pages, content (-801), effects, one layer for each mark.
        for page in view?.documentView?.layer?.sublayers ?? [] {
            for content in page.sublayers ?? [] where content.zPosition == -801 {
                for effects in content.sublayers ?? [] {
                    updatePictures(in: effects, on: page, isDark: isDark)
                    for effect in effects.sublayers ?? [] {
                        Self.update(effect, isDark: isDark)
                        // Selections and search hits have one more layer in between.
                        effect.sublayers?.forEach { Self.update($0, isDark: isDark) }
                    }
                }
            }
        }
    }

    private static func update(_ layer: CALayer, isDark: Bool) {
        guard let filter = layer.compositingFilter as? String, filter == multiply || filter == lighten else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let wanted = isDark ? lighten : multiply
        if filter != wanted { layer.compositingFilter = wanted }
        for mark in layer.sublayers ?? [] {
            let known = objc_getAssociatedObject(mark, &key) as? Mark
            if isDark {
                if let known { known.recolor() } else if mark.backgroundColor != nil {
                    objc_setAssociatedObject(mark, &key, Mark(mark), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                }
            } else if let known {
                known.restore()
                objc_setAssociatedObject(mark, &key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
        }
    }

    // MARK: Text boxes, drawings and shapes

    private static let recoloredTypes: Set<String> = [
        "FreeText", "Ink", "Square", "Circle", "Line", "Polygon", "PolyLine"
    ]
    private static var pictureKey: UInt8 = 0

    private final class Picture {
        let layer = CALayer()
        /// Images, signatures and sticky notes keep their colors.
        let isRecolored: Bool
        init(isRecolored: Bool) { self.isRecolored = isRecolored }
    }

    private func updatePictures(in effects: CALayer, on pageLayer: CALayer, isDark: Bool) {
        let layers = effects.sublayers ?? []
        // PDFKit's layers for single marks sit at this depth, above highlights and selections.
        let originals = layers.filter { $0.zPosition == -200 && $0.name != Self.pictureName }
        var kept: Set<ObjectIdentifier> = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for original in originals {
            var picture = objc_getAssociatedObject(original, &Self.pictureKey) as? Picture
            guard isDark else {
                if picture?.isRecolored == true { original.opacity = 1 }
                objc_setAssociatedObject(original, &Self.pictureKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                continue
            }
            if picture == nil {
                guard let type = annotationType(of: original, on: pageLayer) else { continue }
                let created = Picture(isRecolored: Self.recoloredTypes.contains(type))
                created.layer.name = Self.pictureName
                created.layer.zPosition = original.zPosition
                objc_setAssociatedObject(original, &Self.pictureKey, created, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                picture = created
            }
            guard let picture, picture.isRecolored else { continue }
            show(picture, for: original, in: effects)
            kept.insert(ObjectIdentifier(picture.layer))
        }
        for layer in layers where layer.name == Self.pictureName && !kept.contains(ObjectIdentifier(layer)) {
            layer.removeFromSuperlayer()
        }
    }

    private static let pictureName = "PreviewPlusPlusDarkMark"

    private func show(_ picture: Picture, for original: CALayer, in effects: CALayer) {
        let layer = picture.layer
        if layer.contents == nil || original.needsDisplay() || layer.contentsScale != original.contentsScale
            || layer.bounds.size != original.bounds.size {
            layer.contentsScale = original.contentsScale
            layer.contents = Self.darkPicture(of: original)
        }
        if layer.superlayer !== effects { effects.insertSublayer(layer, above: original) }
        if layer.bounds != original.bounds { layer.bounds = original.bounds }
        if layer.anchorPoint != original.anchorPoint { layer.anchorPoint = original.anchorPoint }
        if layer.position != original.position { layer.position = original.position }
        if !CATransform3DEqualToTransform(layer.transform, original.transform) { layer.transform = original.transform }
        if layer.isHidden != original.isHidden { layer.isHidden = original.isHidden }
        // Without a picture, PDFKit's own is better than nothing.
        let opacity: Float = layer.contents == nil ? 1 : 0
        if original.opacity != opacity { original.opacity = opacity }
    }

    /// PDFKit's layers do not say which mark they show, so this goes by where they are.
    private func annotationType(of layer: CALayer, on pageLayer: CALayer) -> String? {
        guard let view, let root = view.layer, let effects = layer.superlayer else { return nil }
        let pageFrame = root.convert(pageLayer.bounds, from: pageLayer)
        guard let page = view.page(for: CGPoint(x: pageFrame.midX, y: pageFrame.midY), nearest: true) else { return nil }
        let frame = root.convert(layer.frame, from: effects)
        // The layer reaches a little further than the mark, depending on its border.
        let slack = 2 * max(1, view.scaleFactor)
        func distance(_ annotation: PDFAnnotation) -> CGFloat? {
            let other = view.convert(annotation.bounds, from: page)
            guard frame.insetBy(dx: -slack, dy: -slack).contains(other),
                  hypot(other.midX - frame.midX, other.midY - frame.midY) < 2 * slack else { return nil }
            return abs(other.width - frame.width) + abs(other.height - frame.height)
        }
        let nearest = page.annotations.filter { $0.type != "Link" && $0.type != "Popup" }
            .compactMap { mark in distance(mark).map { (type: mark.type, distance: $0) } }.min { $0.distance < $1.distance }
        guard let nearest else { return nil }
        return nearest.type
    }

    /// Has PDFKit draw the mark as it does for its own layer, then changes the colors.
    private static func darkPicture(of original: CALayer) -> CGImage? {
        let bounds = original.bounds
        // A page-sized mark at full zoom is shown a little softer rather than taking hundreds of megabytes.
        let scale = min(original.contentsScale, (16_000_000 / max(1, bounds.width * bounds.height)).squareRoot())
        let width = Int((bounds.width * scale).rounded(.up)), height = Int((bounds.height * scale).rounded(.up))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ), let data = context.data else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        original.draw(in: context)
        context.flush()
        PDFDarkPalette.applyKeepingAlpha(
            to: data.assumingMemoryBound(to: UInt32.self), width: width, height: height, rowLength: width
        )
        return context.makeImage()
    }
}
