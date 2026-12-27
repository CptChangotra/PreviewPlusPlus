import AppKit
import PDFKit
import PreviewCore
import SwiftUI

extension PDFCanvasView.Coordinator {
    func updateZoom(in pdfView: PDFView, layoutChanged: Bool) {
        let liveResizeActive = isLiveResizing || pdfView.inLiveResize
        let wasWaitingForOpenZoom = needsOpenZoom
        applyOpenZoomIfNeeded(to: pdfView)
        if !liveResizeActive {
            reportFitMetricsIfNeeded(from: pdfView)
        }

        if lastFitRevision != parent.fitRevision {
            lastFitRevision = parent.fitRevision
            applyFit(mode: .fitPage, to: pdfView)
        } else if lastFitWidthRevision != parent.fitWidthRevision {
            lastFitWidthRevision = parent.fitWidthRevision
            applyFit(mode: .fitWidth, to: pdfView)
        } else if lastFitHeightRevision != parent.fitHeightRevision {
            lastFitHeightRevision = parent.fitHeightRevision
            applyFit(mode: .fitPage, to: pdfView)
        } else if lastZoomRevision != parent.zoomRevision, parent.zoomScale > 0.09 {
            lastZoomRevision = parent.zoomRevision
            let clamped = AutoFitCalculator.clampScale(parent.zoomScale)
            isApplyingAutoFit = true
            lastProgrammaticScale = clamped
            programmaticScaleAt = Date()
            pdfView.autoScales = false
            pdfView.scaleFactor = CGFloat(clamped)
            isApplyingAutoFit = false
        } else if wasWaitingForOpenZoom && !needsOpenZoom {
            // applyOpenZoomIfNeeded already synchronized scale; avoid triggering animated refit on frame 1.
            lastObservedZoomMode = parent.zoomMode
        } else if parent.openZoom == nil && parent.zoomMode == .custom && parent.zoomScale > 0.09 {
            let clamped = AutoFitCalculator.clampScale(parent.zoomScale)
            if abs(Double(pdfView.scaleFactor) - clamped) > 0.002 {
                isApplyingAutoFit = true
                lastProgrammaticScale = clamped
                programmaticScaleAt = Date()
                pdfView.autoScales = false
                pdfView.scaleFactor = CGFloat(clamped)
                isApplyingAutoFit = false
            }
            lastObservedZoomMode = .custom
        } else if !wasWaitingForOpenZoom && !liveResizeActive {
            let modeChanged = lastObservedZoomMode != parent.zoomMode
            lastObservedZoomMode = parent.zoomMode
            if parent.zoomMode.isFitMode && (modeChanged || viewportNeedsRefit(for: pdfView)) {
                applyAutoFitIfNeeded(to: pdfView, animated: modeChanged || layoutChanged)
            }
        }
    }

    @discardableResult
    func updateReadingLayout(for mode: TabZoomMode, in pdfView: PDFView) -> Bool {
        let layout = parent.displayMode.readingLayout(for: mode)
        let layoutChanged = pdfView.displayMode != layout
        let shouldRestoreMinimumScale = mode != .fitPage && pdfView.minScaleFactor < AutoFitCalculator.minScale
        guard layoutChanged || shouldRestoreMinimumScale else { return false }
        isApplyingAutoFit = true
        defer { isApplyingAutoFit = false }
        if layoutChanged {
            let page = pdfView.currentPage
            pdfView.displayMode = layout
            if let page, pdfView.currentPage !== page {
                pdfView.go(to: page)
            }
            lastFittedViewportSize = .zero
        }
        if shouldRestoreMinimumScale {
            pdfView.minScaleFactor = AutoFitCalculator.minScale
        }
        return layoutChanged
    }

    private static func fitArea(of pdfView: PDFView) -> CGSize {
        (pdfView as? InteractivePDFView)?.unobscuredSize ?? pdfView.bounds.size
    }

    func viewportNeedsRefit(for pdfView: PDFView) -> Bool {
        let size = Self.fitArea(of: pdfView)
        guard size.width > 40, size.height > 40 else { return false }
        return abs(size.width - lastFittedViewportSize.width) >= 1.0
            || abs(size.height - lastFittedViewportSize.height) >= 1.0
    }

    private func currentPageForFit(in pdfView: PDFView) -> PDFPage? {
        if pdfView.displayMode == .singlePage || pdfView.displayMode == .twoUp {
            return pdfView.currentPage ?? pdfView.document?.page(at: 0)
        }
        let center = NSPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY)
        return pdfView.page(for: center, nearest: true) ?? pdfView.currentPage ?? pdfView.document?.page(at: 0)
    }

    func computeFitMetrics(for pdfView: PDFView, page overridePage: PDFPage? = nil) -> PDFZoomFitMetrics? {
        guard let page = overridePage ?? currentPageForFit(in: pdfView) else { return nil }
        let size = Self.displayedSize(of: page, in: pdfView)
        // Use pdfView.bounds.size (not clipView.bounds.size) so scrollbar appearance never triggers feedback jitter.
        let viewport = Self.fitArea(of: pdfView)
        guard viewport.width > 40, viewport.height > 40 else { return nil }
        let scrollerReserve: CGFloat = NSScroller.preferredScrollerStyle == .legacy ? ThinScroller.width : 0.0
        let twoUp = (pdfView.displayMode == .twoUp || pdfView.displayMode == .twoUpContinuous)

        guard let fitWidth = AutoFitCalculator.fitWidthScale(
            viewportSize: viewport,
            pageSize: size,
            twoUp: twoUp,
            horizontalPadding: 16.0,
            scrollbarReserve: scrollerReserve
        ), let estimatedFitPage = AutoFitCalculator.fitPageScale(
            viewportSize: viewport,
            pageSize: size,
            twoUp: twoUp,
            horizontalPadding: 16.0,
            verticalPadding: 16.0,
            scrollbarReserve: scrollerReserve
        ) else {
            return nil
        }
        var fitPage = estimatedFitPage
        if pdfView.displayMode == .singlePage || pdfView.displayMode == .twoUp {
            // PDFKit measures the whole visible spread, including mixed page sizes and page breaks.
            let nativeScale = pdfView.scaleFactorForSizeToFit
            if nativeScale.isFinite && nativeScale > 0 {
                let shortestSide = min(viewport.width, viewport.height)
                let roundingMargin = (shortestSide - 2) / shortestSide
                fitPage = min(AutoFitCalculator.maxScale, nativeScale * roundingMargin)
            }
        }
        return PDFZoomFitMetrics(fitWidthScale: fitWidth, fitHeightScale: fitPage)
    }

    private func allowSmallFitPageScale(_ target: Double, mode: TabZoomMode, in pdfView: PDFView) {
        if mode == .fitPage && target < pdfView.minScaleFactor {
            pdfView.minScaleFactor = target
        }
    }

    private static func displayedSize(of page: PDFPage, in pdfView: PDFView) -> CGSize {
        let raw = page.pageRef?.getBoxRect(pdfView.displayBox == .mediaBox ? .mediaBox : .cropBox)
        let bounds = raw ?? page.bounds(for: pdfView.displayBox)
        return raw != nil && abs(page.rotation) % 180 == 90
            ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
    }

    private func captureScrollAnchor(in pdfView: PDFView) -> (page: PDFPage, ratioY: CGFloat)? {
        let inset = (pdfView as? InteractivePDFView)?.topInset ?? 0
        let topY = pdfView.isFlipped ? (pdfView.bounds.minY + inset + 4) : (pdfView.bounds.maxY - inset - 4)
        let topPoint = NSPoint(x: pdfView.bounds.midX, y: topY)
        guard let anchorPage = pdfView.page(for: topPoint, nearest: true) ?? pdfView.currentPage else { return nil }
        let pageBounds = anchorPage.bounds(for: pdfView.displayBox)
        guard pageBounds.height > 1 else { return nil }
        let pointInPage = pdfView.convert(topPoint, to: anchorPage)
        let ratioY = min(1.0, max(0.0, (pointInPage.y - pageBounds.minY) / pageBounds.height))
        return (anchorPage, ratioY)
    }

    private func restoreScrollAnchor(_ anchor: (page: PDFPage, ratioY: CGFloat)?, in pdfView: PDFView) {
        if let anchor {
            let pageBounds = anchor.page.bounds(for: pdfView.displayBox)
            let targetY = pageBounds.minY + anchor.ratioY * pageBounds.height
            let dest = PDFDestination(page: anchor.page, at: NSPoint(x: pageBounds.minX, y: targetY))
            pdfView.go(to: dest)
        }
        if let clipView = pdfView.documentView?.enclosingScrollView?.contentView {
            var origin = clipView.bounds.origin
            if origin.x != 0 {
                origin.x = 0
                clipView.setBoundsOrigin(origin)
            }
        }
    }

    func applyFit(mode: TabZoomMode, to pdfView: PDFView) {
        updateReadingLayout(for: mode, in: pdfView)
        guard let page = currentPageForFit(in: pdfView),
              let metrics = computeFitMetrics(for: pdfView, page: page) else { return }
        let target = (mode == .fitWidth) ? metrics.fitWidthScale : metrics.fitHeightScale
        let anchor = mode == .fitWidth ? captureScrollAnchor(in: pdfView) : nil
        lastFittedViewportSize = Self.fitArea(of: pdfView)
        lastFittedPageSize = Self.displayedSize(of: page, in: pdfView)
        lastObservedZoomMode = mode
        lastProgrammaticScale = target
        programmaticScaleAt = Date()
        isApplyingAutoFit = true
        pdfView.autoScales = false
        allowSmallFitPageScale(target, mode: mode, in: pdfView)
        pdfView.scaleFactor = CGFloat(target)
        isApplyingAutoFit = false
        if mode == .fitWidth {
            restoreScrollAnchor(anchor, in: pdfView)
        }

        let zoomBinding = parent.$zoomScale
        let modeBinding = parent.$zoomMode
        DispatchQueue.main.async {
            if modeBinding.wrappedValue != mode { modeBinding.wrappedValue = mode }
            if abs(zoomBinding.wrappedValue - target) > 0.002 {
                zoomBinding.wrappedValue = target
            }
        }
    }

    func applyAutoFitIfNeeded(to pdfView: PDFView, animated: Bool, restoreAnchor: Bool = true) {
        guard parent.zoomMode.isFitMode,
              let page = currentPageForFit(in: pdfView),
              let metrics = computeFitMetrics(for: pdfView, page: page) else { return }
        lastFittedViewportSize = Self.fitArea(of: pdfView)
        lastFittedPageSize = Self.displayedSize(of: page, in: pdfView)

        let mode = parent.zoomMode
        let target = mode == .fitWidth ? metrics.fitWidthScale : metrics.fitHeightScale
        let epsilon = mode == .fitPage ? 0.000001 : 0.002
        guard AutoFitCalculator.shouldUpdateScale(current: Double(pdfView.scaleFactor), target: target, epsilon: epsilon) else {
            return
        }

        let preservesScroll = restoreAnchor && mode == .fitWidth
        let anchor = preservesScroll ? captureScrollAnchor(in: pdfView) : nil
        let shouldAnimate = animated && mode == .fitWidth
            && !pdfView.inLiveResize
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        lastProgrammaticScale = target
        programmaticScaleAt = Date()
        isApplyingAutoFit = true
        pdfView.autoScales = false
        allowSmallFitPageScale(target, mode: mode, in: pdfView)
        if shouldAnimate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                pdfView.animator().scaleFactor = CGFloat(target)
            }
        } else {
            pdfView.scaleFactor = CGFloat(target)
        }
        isApplyingAutoFit = false
        if preservesScroll {
            restoreScrollAnchor(anchor, in: pdfView)
        }

        let zoomBinding = parent.$zoomScale
        DispatchQueue.main.async {
            if abs(zoomBinding.wrappedValue - target) > 0.002 {
                zoomBinding.wrappedValue = target
            }
        }

        crispSettleTask?.cancel()
        crispSettleTask = Task { @MainActor [weak pdfView] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let pdfView else { return }
            pdfView.layoutDocumentView()
            pdfView.documentView?.setNeedsDisplay(pdfView.documentView?.bounds ?? .zero)
        }
    }

    func applyOpenZoomIfNeeded(to pdfView: PDFView) {
        guard needsOpenZoom,
              pdfView.bounds.width > 40,
              pdfView.bounds.height > 40,
              let page = pdfView.currentPage ?? pdfView.document?.page(at: 0) else { return }
        var scale = parent.zoomScale
        var resolvedMode = parent.zoomMode
        if let options = parent.openZoom {
            let size = Self.displayedSize(of: page, in: pdfView)
            switch size.width > size.height ? options.landscape : options.portrait {
            case .fitWidth:
                resolvedMode = .fitWidth
            case .fitHeight:
                resolvedMode = parent.displayMode.isContinuous ? .fitHeight : .fitPage
            case .oneHundredPercent:
                scale = 1
                resolvedMode = .custom
            case .originalSize:
                resolvedMode = .custom
                if let screen = pdfView.window?.screen ?? NSScreen.main,
                   let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                    let widthMM = CGDisplayScreenSize(number.uint32Value).width
                    scale = widthMM > 0 ? Double(screen.frame.width / widthMM * 25.4 / 72) : 1
                } else {
                    scale = 1
                }
            }
        }
        updateReadingLayout(for: resolvedMode, in: pdfView)
        if resolvedMode.isFitMode {
            guard let metrics = computeFitMetrics(for: pdfView, page: page) else { return }
            scale = (resolvedMode == .fitWidth) ? metrics.fitWidthScale : metrics.fitHeightScale
        }
        needsOpenZoom = false
        let target = resolvedMode == .fitPage ? scale : AutoFitCalculator.clampScale(scale)
        lastFittedViewportSize = Self.fitArea(of: pdfView)
        lastFittedPageSize = Self.displayedSize(of: page, in: pdfView)
        lastObservedZoomMode = resolvedMode
        lastProgrammaticScale = target
        programmaticScaleAt = Date()
        isApplyingAutoFit = true
        pdfView.autoScales = false
        allowSmallFitPageScale(target, mode: resolvedMode, in: pdfView)
        pdfView.scaleFactor = CGFloat(target)
        isApplyingAutoFit = false
        let zoom = parent.$zoomScale
        let mode = parent.$zoomMode
        let applied = parent.onOpenZoomApplied
        let actualScale = Double(pdfView.scaleFactor)
        DispatchQueue.main.async { [weak pdfView] in
            mode.wrappedValue = resolvedMode
            zoom.wrappedValue = actualScale
            applied?()
            // A new view of a document that was shown before, as on every return to a tab, can wait a quarter
            // of a second for PDFKit's own timer to ask for its pages. Laying them out here draws them at once.
            pdfView?.layoutDocumentView()
        }
    }

    func reportFitMetricsIfNeeded(from pdfView: PDFView) {
        guard let metrics = computeFitMetrics(for: pdfView) else { return }
        if let prev = lastReportedMetrics,
           abs(prev.fitWidthScale - metrics.fitWidthScale) < 0.003,
           abs(prev.fitHeightScale - metrics.fitHeightScale) < 0.003 {
            return
        }
        lastReportedMetrics = metrics
        DispatchQueue.main.async {
            self.parent.onFitMetricsChanged?(metrics)
        }
    }

    @objc func handlePageChange(_ notification: Notification) {
        guard !isApplyingAutoFit, let pdfView = notification.object as? PDFView,
              let doc = pdfView.document,
              let page = pdfView.currentPage else { return }
        reportFitMetricsIfNeeded(from: pdfView)
        if parent.zoomMode.isFitMode && !needsOpenZoom {
            let pageSize = Self.displayedSize(of: page, in: pdfView)
            if parent.zoomMode == .fitPage
                || abs(pageSize.width - lastFittedPageSize.width) >= 1.0
                || abs(pageSize.height - lastFittedPageSize.height) >= 1.0 {
                applyAutoFitIfNeeded(to: pdfView, animated: false, restoreAnchor: false)
            }
        }
        let index = doc.index(for: page)
        if parent.currentPageIndex != index {
            DispatchQueue.main.async { [weak pdfView] in
                guard pdfView?.currentPage === page else { return }
                self.parent.currentPageIndex = index
            }
        }
    }

    /// PDFKit's context menu changes the layout on the view itself. Without passing it on, the
    /// next update would put the tab's old layout back.
    @objc func handleDisplayModeChange(_ notification: Notification) {
        guard !isApplyingAutoFit, let pdfView = notification.object as? PDFView else { return }
        lastFittedViewportSize = .zero
        parent.onDisplayModeChanged?(pdfView.displayMode)
    }

    @objc func handleLiveResizeWillStart(_ notification: Notification) {
        guard let pdfView = observedPDFView,
              let window = pdfView.window,
              notification.object as AnyObject? === window else { return }
        isLiveResizing = true
        crispSettleTask?.cancel()
        // Fitted pages keep their size until the resize ends, so a narrower view would show a scroller until then.
        // PDFKit switches it on while resizing, so it has to be transparent rather than switched off.
        if parent.zoomMode.isFitMode {
            pdfView.documentView?.enclosingScrollView?.horizontalScroller?.alphaValue = 0
        }
    }

    @objc func handleLiveResizeDidEnd(_ notification: Notification) {
        guard let pdfView = observedPDFView,
              let window = pdfView.window,
              notification.object as AnyObject? === window else { return }
        isLiveResizing = false
        defer { pdfView.documentView?.enclosingScrollView?.horizontalScroller?.alphaValue = 1 }
        guard !needsOpenZoom, pdfView.bounds.width > 40, pdfView.bounds.height > 40 else { return }
        reportFitMetricsIfNeeded(from: pdfView)
        if parent.zoomMode.isFitMode && viewportNeedsRefit(for: pdfView) {
            applyAutoFitIfNeeded(to: pdfView, animated: false, restoreAnchor: true)
        }
        updatePageOverlays()
        pdfView.layoutDocumentView()
    }

    @objc func handleFrameChange(_ notification: Notification) {
        guard !isApplyingAutoFit, let pdfView = notification.object as? PDFView else { return }
        guard !(isLiveResizing || pdfView.inLiveResize) else { return }
        let newSize = Self.fitArea(of: pdfView)
        guard newSize.width > 40, newSize.height > 40 else { return }
        if needsOpenZoom {
            applyOpenZoomIfNeeded(to: pdfView)
            reportFitMetricsIfNeeded(from: pdfView)
            return
        }
        reportFitMetricsIfNeeded(from: pdfView)
        if parent.zoomMode.isFitMode && viewportNeedsRefit(for: pdfView) {
            applyAutoFitIfNeeded(to: pdfView, animated: false, restoreAnchor: true)
        }
    }

    @objc func handleScaleChange(_ notification: Notification) {
        guard !isApplyingAutoFit, !needsOpenZoom,
              let pdfView = notification.object as? PDFView,
              !(isLiveResizing || pdfView.inLiveResize) else { return }
        let actualScale = Double(pdfView.scaleFactor)
        if let lastProg = lastProgrammaticScale, abs(actualScale - lastProg) < 0.01 {
            return
        }
        if let at = programmaticScaleAt, Date().timeIntervalSince(at) < 0.30,
           let lastProg = lastProgrammaticScale, abs(actualScale - lastProg) < 0.08 {
            return
        }
        let scale = AutoFitCalculator.clampScale(actualScale)
        if abs(parent.zoomScale - scale) > 0.015 || parent.zoomMode != .custom {
            lastProgrammaticScale = nil
            DispatchQueue.main.async {
                self.parent.zoomMode = .custom
                self.parent.zoomScale = scale
            }
        }
    }
}
