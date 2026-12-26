import AppKit
import PDFKit
import IOSurface
import PreviewCore
import Synchronization

/// Turning dark pages on or off redraws every tile on background threads, which PDFKit shows as a
/// hard cut or a blank page. A picture of the old look covers the canvas until the new tiles are
/// drawn, then a soft edge wipes it away from top to bottom.
enum PageAppearanceWaveTiming {
    static let sweepDuration: CFTimeInterval = 0.32
    /// The soft edge, as a share of the canvas height.
    static let edge: CGFloat = 0.35
    /// The wave starts after this long even if some tiles are still missing.
    static let tileLimit: Duration = .milliseconds(400)
}

/// What PDFKit's tile threads have drawn for the wave in progress.
struct PageAppearanceTiles {
    var generation = 0
    var isDark = false
    var boxes: [ObjectIdentifier: [CGRect]] = [:]
    var checkIsScheduled = false

    /// A draw counts only if it started in this generation and with the look being waited for.
    mutating func record(_ page: ObjectIdentifier, box: CGRect, generation: Int, isDark: Bool) -> Bool {
        guard generation == self.generation, isDark == self.isDark else { return false }
        boxes[page, default: []].append(box)
        return true
    }

    /// Whether a small grid of points over every visible part is inside a drawn box.
    static func covers<Key: Hashable>(_ visible: [Key: CGRect], with boxes: [Key: [CGRect]]) -> Bool {
        let steps = 4
        return visible.allSatisfy { page, rect in
            // Stay just inside, so a box that stops a fraction short of the edge still counts.
            let inner = rect.insetBy(dx: min(1, rect.width / 4), dy: min(1, rect.height / 4))
            let drawn = boxes[page] ?? []
            return (0...steps).allSatisfy { column in
                (0...steps).allSatisfy { row in
                    let point = CGPoint(
                        x: inner.minX + inner.width * CGFloat(column) / CGFloat(steps),
                        y: inner.minY + inner.height * CGFloat(row) / CGFloat(steps)
                    )
                    return drawn.contains { $0.insetBy(dx: -0.5, dy: -0.5).contains(point) }
                }
            }
        }
    }
}

@MainActor
final class PageAppearanceWave {
    enum Phase { case idle, waiting, sweeping }

    /// The view as it was after the switch. Any difference ends the wave.
    struct Viewport: Equatable {
        let size: CGSize
        let scale: CGFloat
        let origin: CGPoint
        let page: ObjectIdentifier?
        let displayMode: PDFDisplayMode
        let document: ObjectIdentifier?
    }

    let cover: CALayer
    let coverIsDark: Bool
    var phase = Phase.waiting
    var generation = 0
    var viewport: Viewport?
    var observers: [NSObjectProtocol] = []
    var clickMonitor: DocumentClickMonitor?
    var deadline: Task<Void, Never>?

    init(cover: CALayer, coverIsDark: Bool) {
        self.cover = cover
        self.coverIsDark = coverIsDark
    }
}

extension InteractivePDFView {
    var pageAppearanceWavePhase: PageAppearanceWave.Phase { pageAppearanceWave?.phase ?? .idle }

    /// Call before anything about the old look changes. Returns false if the switch should be a plain one.
    func preparePageAppearanceWave(toDark: Bool) -> Bool {
        if let wave = pageAppearanceWave, wave.phase == .waiting {
            // The cover still shows the last look the reader saw, so keep it and wait for the new choice.
            expectPageAppearanceTiles(toDark: toDark, for: wave)
            return true
        }
        finishPageAppearanceWave()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard window != nil, !isHiddenOrHasHiddenAncestor, document?.isLocked == false,
              !bounds.isEmpty, let picture = pageAppearancePicture() else { return false }
        guard let layer else { return false }

        let cover = picture
        cover.name = "PreviewPlusPlusPageAppearanceCover"
        cover.zPosition = 990   // Above the pages, below the live tool layers. A layer takes no clicks.
        // The copy carries the view layer's place in its own parent. The cover sits inside that layer.
        cover.transform = CATransform3DIdentity
        cover.sublayerTransform = CATransform3DIdentity
        cover.isGeometryFlipped = false
        cover.frame = bounds
        layer.addSublayer(cover)

        let wave = PageAppearanceWave(cover: cover, coverIsDark: usesDarkPages.withLock { $0 })
        pageAppearanceWave = wave
        expectPageAppearanceTiles(toDark: toDark, for: wave)
        return true
    }

    /// Call once the switch and the layout that goes with it are done.
    func startWaitingForPageAppearanceTiles() {
        guard let wave = pageAppearanceWave, wave.phase == .waiting else { return }
        wave.viewport = pageAppearanceViewport()
        if wave.observers.isEmpty { observeViewChanges(for: wave) }
        let generation = wave.generation
        wave.deadline?.cancel()
        wave.deadline = Task { [weak self] in
            try? await Task.sleep(for: PageAppearanceWaveTiming.tileLimit)
            guard !Task.isCancelled else { return }
            self?.revealPageAppearance(generation: generation)
        }
        checkPageAppearanceTiles(generation: generation)
    }

    /// Removes the cover and returns to idle. Safe to call at any time.
    func finishPageAppearanceWave() {
        guard let wave = pageAppearanceWave else { return }
        pageAppearanceWave = nil
        pageAppearanceWaveGeneration.store(0, ordering: .releasing)
        wave.deadline?.cancel()
        wave.observers.forEach(NotificationCenter.default.removeObserver)
        wave.clickMonitor = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wave.cover.mask = nil
        wave.cover.sublayers = nil
        wave.cover.removeFromSuperlayer()
        CATransaction.commit()
    }

    /// Scrolling, zooming, resizing or changing page, layout or document shows the new look at once.
    func endPageAppearanceWaveIfViewChanged() {
        guard let viewport = pageAppearanceWave?.viewport, viewport != pageAppearanceViewport() else { return }
        finishPageAppearanceWave()
    }

    /// Runs on PDFKit's tile threads.
    nonisolated func recordPageAppearanceTile(_ page: PDFPage, box: CGRect, generation: Int, isDark: Bool) {
        let needsCheck = pageAppearanceTiles.withLock { tiles in
            guard tiles.record(ObjectIdentifier(page), box: box, generation: generation, isDark: isDark),
                  !tiles.checkIsScheduled else { return false }
            tiles.checkIsScheduled = true
            return true
        }
        if needsCheck {
            DispatchQueue.main.async { [weak self] in
                self?.checkPageAppearanceTiles(generation: generation)
            }
        }
    }

    /// The visible part of every visible page, in the space `draw(_:to:)` reports its clip in.
    func visiblePageAppearanceAreas() -> [ObjectIdentifier: CGRect] {
        var areas: [ObjectIdentifier: CGRect] = [:]
        for page in visiblePages {
            let shown = convert(page.bounds(for: .cropBox), from: page).intersection(bounds)
            guard shown.width > 1, shown.height > 1 else { continue }
            areas[ObjectIdentifier(page)] = convert(shown, to: page).applying(page.transform(for: .cropBox))
        }
        return areas
    }

    func checkPageAppearanceTiles(generation: Int) {
        let boxes = pageAppearanceTiles.withLock { tiles in
            tiles.checkIsScheduled = false
            return tiles.generation == generation ? tiles.boxes : nil
        }
        guard let boxes, let wave = pageAppearanceWave, wave.generation == generation,
              wave.phase == .waiting, wave.viewport != nil else { return }
        let visible = visiblePageAppearanceAreas()
        guard pageAppearanceTilesAreReady(visible, boxes) else { return }
        // One more turn, so the drawn tiles are on screen.
        DispatchQueue.main.async { [weak self] in
            self?.revealPageAppearance(generation: generation)
        }
    }

    /// The new look is ready, or the limit passed. A late call from an older wave does nothing.
    func revealPageAppearance(generation: Int) {
        endPageAppearanceWaveIfViewChanged()
        guard let wave = pageAppearanceWave, wave.generation == generation, wave.phase == .waiting else { return }
        wave.deadline?.cancel()
        pageAppearanceWaveGeneration.store(0, ordering: .releasing)
        // Toggled back before the wave could start: the reader already sees the chosen look.
        guard usesDarkPages.withLock({ $0 }) != wave.coverIsDark, !reducesMotion() else {
            finishPageAppearanceWave()
            return
        }
        sweep(wave)
    }

    private func expectPageAppearanceTiles(toDark: Bool, for wave: PageAppearanceWave) {
        lastPageAppearanceGeneration += 1
        let generation = lastPageAppearanceGeneration
        wave.generation = generation
        // The switch that follows rebuilds the pages, which is not the reader changing the view.
        wave.viewport = nil
        pageAppearanceTiles.withLock { $0 = PageAppearanceTiles(generation: generation, isDark: toDark) }
        pageAppearanceWaveGeneration.store(generation, ordering: .releasing)
    }

    private func sweep(_ wave: PageAppearanceWave) {
        wave.phase = .sweeping
        // A tile that still comes late then shows dark paper, never white.
        syncDarkPaperBackingLayers()

        let cover = wave.cover
        let height = cover.bounds.height
        let band = height * PageAppearanceWaveTiming.edge
        let length = height + band
        // The screen's top is at y = 0 in flipped layer geometry and at y = height otherwise.
        let flipped = cover.contentsAreFlipped()
        let mask = CAGradientLayer()
        mask.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
        mask.locations = [0, NSNumber(value: height / length), 1]
        mask.startPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)   // Opaque, at the bottom of the screen.
        mask.endPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)     // Clear, at its top.
        mask.bounds = CGRect(x: 0, y: 0, width: cover.bounds.width, height: length)
        let start = flipped ? (height - band) / 2 : length / 2
        let end = flipped ? height + length / 2 : -length / 2

        let generation = wave.generation
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard self?.pageAppearanceWave?.generation == generation else { return }
                self?.finishPageAppearanceWave()
            }
        }
        // The end position is set on the mask too, or the old look returns for a frame.
        mask.position = CGPoint(x: cover.bounds.midX, y: end)
        cover.mask = mask
        let animation = CABasicAnimation(keyPath: "position.y")
        animation.fromValue = start
        animation.toValue = end
        animation.duration = PageAppearanceWaveTiming.sweepDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Or the end position shows for the frame before the animation takes over.
        animation.fillMode = .backwards
        mask.add(animation, forKey: "wave")
        CATransaction.commit()
    }

    private func pageAppearanceViewport() -> PageAppearanceWave.Viewport {
        PageAppearanceWave.Viewport(
            size: bounds.size,
            scale: scaleFactor,
            origin: documentView?.enclosingScrollView?.contentView.bounds.origin ?? .zero,
            page: currentPage.map(ObjectIdentifier.init),
            displayMode: displayMode,
            document: document.map(ObjectIdentifier.init)
        )
    }

    private func observeViewChanges(for wave: PageAppearanceWave) {
        let clip = documentView?.enclosingScrollView?.contentView
        clip?.postsBoundsChangedNotifications = true
        let changes: [(Notification.Name, Any)] = [
            (.PDFViewScaleChanged, self), (.PDFViewPageChanged, self), (.PDFViewDisplayModeChanged, self)
        ] + (clip.map { [(NSView.boundsDidChangeNotification, $0)] } ?? [])
        wave.observers = changes.map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.endPageAppearanceWaveIfViewChanged() }
            }
        }
        wave.clickMonitor = DocumentClickMonitor(view: self) { [weak self] in
            self?.finishPageAppearanceWave()
        }
    }

    /// The visible canvas as it looks now, as a still copy of its layers. `cacheDisplay` and
    /// `CALayer.render(in:)` both leave out PDFKit's tiles, which are `IOSurface`s. Nil when no tile
    /// is drawn yet, since there is then no old look to hold.
    func pageAppearancePicture() -> CALayer? {
        guard let root = layer else { return nil }
        // Live tool layers stay on top of the cover, so copying them would show them twice.
        let pointerLayers = [cursorBadgeLayer, eraserCursorLayer, eraserHoverLayer, livePreviewImageLayer]
            .compactMap { $0 }
        var tiles = 0
        let picture = Self.still(of: root, tiles: &tiles) { sublayer in
            sublayer.zPosition < 990 && !pointerLayers.contains { $0 === sublayer }
        }
        guard tiles > 0 else { return nil }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            picture.backgroundColor = backgroundColor.cgColor
        }
        picture.masksToBounds = true
        return picture
    }

    private static func still(
        of source: CALayer, tiles: inout Int, including: (CALayer) -> Bool = { _ in true }
    ) -> CALayer {
        let copy: CALayer
        if let shape = source as? CAShapeLayer {
            let target = CAShapeLayer()
            target.path = shape.path
            target.fillColor = shape.fillColor
            target.strokeColor = shape.strokeColor
            target.lineWidth = shape.lineWidth
            copy = target
        } else {
            copy = CALayer()
        }
        copy.anchorPoint = source.anchorPoint
        copy.bounds = source.bounds
        copy.position = source.position
        copy.zPosition = source.zPosition
        copy.transform = source.transform
        copy.sublayerTransform = source.sublayerTransform
        copy.isGeometryFlipped = source.isGeometryFlipped
        copy.isHidden = source.isHidden
        copy.opacity = source.opacity
        copy.backgroundColor = source.backgroundColor
        copy.cornerRadius = source.cornerRadius
        copy.borderWidth = source.borderWidth
        copy.borderColor = source.borderColor
        copy.masksToBounds = source.masksToBounds
        copy.compositingFilter = source.compositingFilter
        copy.shadowColor = source.shadowColor
        copy.shadowOpacity = source.shadowOpacity
        copy.shadowOffset = source.shadowOffset
        copy.shadowRadius = source.shadowRadius
        copy.shadowPath = source.shadowPath
        copy.contentsScale = source.contentsScale
        copy.contentsGravity = source.contentsGravity
        copy.contentsRect = source.contentsRect
        copy.contentsCenter = source.contentsCenter
        if let surface = source.contents.flatMap({ $0 as AnyObject as? IOSurface }) {
            // PDFKit's tile pool reuses its surfaces, so the picture needs its own pixels.
            if let kept = duplicate(surface) {
                copy.contents = kept
                tiles += 1
            }
        } else {
            copy.contents = source.contents
        }
        if let mask = source.mask { copy.mask = still(of: mask, tiles: &tiles) }
        for sublayer in source.sublayers ?? [] where including(sublayer) {
            copy.addSublayer(still(of: sublayer, tiles: &tiles))
        }
        return copy
    }

    private static func duplicate(_ surface: IOSurface) -> IOSurface? {
        guard surface.planeCount == 0, let copy = IOSurface(properties: [
            .width: surface.width, .height: surface.height,
            .bytesPerElement: surface.bytesPerElement, .pixelFormat: surface.pixelFormat
        ]) else { return nil }
        surface.lock(options: .readOnly, seed: nil)
        copy.lock(options: [], seed: nil)
        defer {
            copy.unlock(options: [], seed: nil)
            surface.unlock(options: .readOnly, seed: nil)
        }
        let rowLength = min(surface.bytesPerRow, copy.bytesPerRow)
        for row in 0..<surface.height {
            memcpy(copy.baseAddress + row * copy.bytesPerRow, surface.baseAddress + row * surface.bytesPerRow, rowLength)
        }
        if let space = IOSurfaceCopyValue(surface, kIOSurfaceColorSpace) {
            IOSurfaceSetValue(copy, kIOSurfaceColorSpace, space)
        }
        return copy
    }
}
