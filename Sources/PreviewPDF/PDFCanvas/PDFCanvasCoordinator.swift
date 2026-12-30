import AppKit
import PDFKit
import PreviewCore

extension PDFCanvasView {
    @MainActor
    public final class Coordinator: NSObject, @preconcurrency PDFViewDelegate, @preconcurrency PDFPageOverlayViewProvider, NSTextViewDelegate {
        var parent: PDFCanvasView
        private var clickMonitor: DocumentClickMonitor?
        private var lastRevision: Int = -1
        private var lastAnnotationRevision: Int = -1
        var isRestoringPageAppearance = false
        var lastZoomRevision: Int = 0
        var lastDarkPagesRevision: Int = 0
        var lastFitRevision: Int = 0
        var lastFitWidthRevision: Int = 0
        var lastFitHeightRevision: Int = 0
        var lastReportedMetrics: PDFZoomFitMetrics?
        var lastObservedZoomMode: TabZoomMode?
        var lastFittedViewportSize: CGSize = .zero
        var lastFittedPageSize: CGSize = .zero
        var lastProgrammaticScale: Double?
        var programmaticScaleAt: Date?
        var lastSearchQuery: String = ""
        var lastSearchOptions = DocumentFindOptions()
        var lastSearchDocumentID: ObjectIdentifier?
        var lastSearchMatchIndex: Int = 0
        enum SearchMatch {
            case native(PDFSelection)
            case recognized(PDFPage, CGRect)
        }
        var lastRecognizedPages: [Int: [RecognizedTextLine]] = [:]
        var cachedSearchMatches: [SearchMatch] = []
        weak var observedPDFView: InteractivePDFView?
        var isLiveResizing = false
        var isApplyingAutoFit = false
        var skipNextAnnotationCacheRefresh = false
        private struct StampSnapshot: Equatable {
            let id: ObjectIdentifier
            let bounds: CGRect
            let shouldDisplay: Bool
            let modificationDate: Date?
            let contents: String?
        }
        private var lastVisibleStampSignature: [StampSnapshot] = []
        var needsOpenZoom = false
        nonisolated(unsafe) var crispSettleTask: Task<Void, Never>?

        init(parent: PDFCanvasView) {
            self.parent = parent
        }

        deinit {
            crispSettleTask?.cancel()
            NotificationCenter.default.removeObserver(self)
        }

        func tearDown(_ pdfView: InteractivePDFView) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            pdfView.isHidden = true
            parent.onViewRegistered?(nil)
            crispSettleTask?.cancel()
            crispSettleTask = nil
            clickMonitor = nil
            pdfView.dismissStickyNotePopover(commit: false)
            pdfView.endLinkPeek()
            NotificationCenter.default.removeObserver(self)
            pdfView.delegate = nil
            pdfView.finishPageAppearanceWave()
            pdfView.pageOverlayViewProvider = nil
            pdfView.coordinator = nil
            // A closed view can outlive its tab by several switches, and PDFKit keeps every tile it drew until then.
            pdfView.document = nil
        }

        func makePDFView() -> InteractivePDFView {
            let pdfView = InteractivePDFView()
            observedPDFView = pdfView
            let parent = self.parent
            clickMonitor = DocumentClickMonitor(view: pdfView, onClick: parent.onDocumentClick)
            pdfView.autoScales = false
            pdfView.displaysPageBreaks = true
            // A rebuilt canvas must not replay the last switch.
            lastDarkPagesRevision = parent.darkPagesRevision
            updatePageAppearance(in: pdfView, refreshExistingTiles: false)
            pdfView.delegate = self
            pdfView.pageOverlayViewProvider = self
            pdfView.coordinator = self
            if parent.openZoom == nil && parent.zoomScale > 0.09 {
                pdfView.scaleFactor = CGFloat(AutoFitCalculator.clampScale(parent.zoomScale))
            }
            parent.onViewRegistered?(pdfView)

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handlePageChange(_:)),
                name: .PDFViewPageChanged,
                object: pdfView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleSelectionChange(_:)),
                name: .PDFViewSelectionChanged,
                object: pdfView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleScaleChange(_:)),
                name: .PDFViewScaleChanged,
                object: pdfView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleDisplayModeChange(_:)),
                name: .PDFViewDisplayModeChanged,
                object: pdfView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleFormFieldTyping(_:)),
                name: NSText.didChangeNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleAnnotationHit(_:)),
                name: .PDFViewAnnotationHit,
                object: pdfView
            )
            pdfView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleFrameChange(_:)),
                name: NSView.frameDidChangeNotification,
                object: pdfView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleLiveResizeWillStart(_:)),
                name: NSWindow.willStartLiveResizeNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleLiveResizeDidEnd(_:)),
                name: NSWindow.didEndLiveResizeNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleLiveResizeWillStart(_:)),
                name: .previewPlusPlusDividerLiveResizeWillStart,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleLiveResizeDidEnd(_:)),
                name: .previewPlusPlusDividerLiveResizeDidEnd,
                object: nil
            )

            return pdfView
        }

        func update(_ pdfView: InteractivePDFView, from configuration: PDFCanvasView) {
            parent = configuration
            clickMonitor?.onClick = configuration.onDocumentClick

            // When closing/unloading, hide immediately inside a disabled transaction without resetting zoom/layout.
            if configuration.document == nil {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                pdfView.isHidden = true
                CATransaction.commit()
                pdfView.linkPeek.dismiss()
                return
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }

            let liveResizeActive = isLiveResizing || pdfView.inLiveResize
            let sameDocAndSearch = pdfView.document === configuration.document
                && lastRevision == configuration.documentRevision
                && lastSearchQuery == configuration.searchQuery
            if !(liveResizeActive && sameDocAndSearch) {
                updatePageOverlays()
            }
            let previousMode = pdfView.interactionMode
            pdfView.interactionMode = configuration.interactionMode
            if previousMode != configuration.interactionMode {
                pdfView.linkPeek.dismiss()
                pdfView.handleInteractionModeTransition(from: previousMode, to: configuration.interactionMode)
            }
            pdfView.inkColor = configuration.inkColor
            pdfView.brushSize = configuration.brushSize
            pdfView.eraserMode = configuration.eraserMode
            pdfView.eraserSize = configuration.eraserSize
            pdfView.cursorColor = configuration.cursorColor
            pdfView.pendingPlacementImage = configuration.pendingPlacementImage
            pdfView.updateCursorBadgeVisibility()
            if previousMode != configuration.interactionMode {
                pdfView.showPreviewUnderRestingPointer()
            }
            let editorHadFocus = pdfView.inlineTextEditor?.textView === pdfView.window?.firstResponder
                && pdfView.inlineTextEditor != nil
            let startsWave = updatePageAppearance(
                in: pdfView,
                refreshExistingTiles: pdfView.document === configuration.document
                    && lastRevision == configuration.documentRevision
            )

            let layoutChanged = updateReadingLayout(for: configuration.zoomMode, in: pdfView)
            if layoutChanged && configuration.zoomMode == .custom {
                // PDFKit can adjust its scale during a layout change.
                isApplyingAutoFit = true
                pdfView.autoScales = false
                pdfView.scaleFactor = CGFloat(AutoFitCalculator.clampScale(configuration.zoomScale))
                isApplyingAutoFit = false
            }

            updateDocument(in: pdfView)
            pdfView.documentView?.unregisterDraggedTypes()
            updateZoom(in: pdfView, layoutChanged: layoutChanged)
            if !(liveResizeActive && sameDocAndSearch) {
                updateSearch(in: pdfView)
            }
            pdfView.isActivePane = configuration.isFocused && configuration.document?.isLocked == false
            if configuration.imageObjectSession == nil && pdfView.activeImageInteraction == nil {
                pdfView.endLiveImageTransformIfNeeded()
            }
            pdfView.syncTextBoxEditor(configuration.textBoxEditing, usesDarkPages: configuration.usesDarkPages)
            if editorHadFocus { pdfView.focusTextBoxEditor() }
            pdfView.positionTextBoxGrips()
            if pdfView.isHidden {
                pdfView.isHidden = false
            }

            if isEditing(pdfView) {
                pdfView.finishPageAppearanceWave()
            } else if startsWave {
                pdfView.startWaitingForPageAppearanceTiles()
            } else {
                pdfView.endPageAppearanceWaveIfViewChanged()
            }
        }

        /// A text box or image being edited, or a stroke, erase or drag in progress.
        private func isEditing(_ pdfView: InteractivePDFView) -> Bool {
            parent.textBoxEditing != nil || pdfView.inlineTextEditor != nil
                || parent.imageObjectSession != nil || pdfView.activeImageInteraction != nil
                || pdfView.activeInkPage != nil || pdfView.activeEraseSession != nil
                || pdfView.activeAnnotationDrag != nil || pdfView.activeTextBoxResize != nil
        }

        private static let defaultCanvasBackground = NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(srgbRed: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1.0)
            }
            return NSColor(calibratedRed: 0.880, green: 0.880, blue: 0.886, alpha: 1.0)
        }

        /// Returns true when the switch was asked for and a wave should play.
        @discardableResult
        private func updatePageAppearance(in pdfView: InteractivePDFView, refreshExistingTiles: Bool) -> Bool {
            let flips = pdfView.usesDarkPages.withLock { $0 } != parent.usesDarkPages
            let wasAsked = parent.darkPagesRevision != lastDarkPagesRevision
            lastDarkPagesRevision = parent.darkPagesRevision
            var playsWave = false
            if !refreshExistingTiles {
                pdfView.finishPageAppearanceWave()
            } else if flips {
                // Take the picture now, before the canvas colour changes.
                if wasAsked && !isEditing(pdfView) {
                    playsWave = pdfView.preparePageAppearanceWave(toDark: parent.usesDarkPages)
                } else {
                    pdfView.finishPageAppearanceWave()
                }
            }
            var background = parent.canvasBackgroundColor ?? Self.defaultCanvasBackground
            if parent.usesDarkPages {
                // Dark pages sit on the dark canvas even when the rest of the window is light.
                let canvas = background
                NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
                    background = canvas.usingColorSpace(.sRGB) ?? canvas
                }
            }
            if pdfView.backgroundColor != background {
                pdfView.backgroundColor = background
            }
            pdfView.setDarkPages(parent.usesDarkPages, refreshExistingTiles: refreshExistingTiles)
            return playsWave
        }

        private func updateDocument(in pdfView: PDFView) {
            let changedDocument = pdfView.document !== parent.document
            if changedDocument || lastRevision != parent.documentRevision {
                lastRevision = parent.documentRevision
                (pdfView as? InteractivePDFView)?.linkPeek.dismiss()
                let savedPageIndex = parent.currentPageIndex
                isApplyingAutoFit = true
                pdfView.document = parent.document
                if parent.openZoom == nil && parent.zoomScale > 0.09 {
                    let clamped = AutoFitCalculator.clampScale(parent.zoomScale)
                    pdfView.autoScales = false
                    pdfView.scaleFactor = CGFloat(clamped)
                    lastProgrammaticScale = clamped
                    programmaticScaleAt = Date()
                }
                if let doc = parent.document, savedPageIndex >= 0, savedPageIndex < doc.pageCount,
                   let targetPage = doc.page(at: savedPageIndex) {
                    pdfView.go(to: targetPage)
                }
                isApplyingAutoFit = false
                lastFittedViewportSize = .zero
                if changedDocument {
                    needsOpenZoom = parent.document != nil
                    lastFittedPageSize = .zero
                    lastProgrammaticScale = nil
                }
                lastVisibleStampSignature = visibleStampSignature(in: pdfView)
            } else if let doc = parent.document,
                      let currentPage = pdfView.currentPage,
                      doc.index(for: currentPage) != parent.currentPageIndex,
                      parent.currentPageIndex >= 0,
                      parent.currentPageIndex < doc.pageCount,
                      let targetPage = doc.page(at: parent.currentPageIndex) {
                pdfView.go(to: targetPage)
            }

            if lastAnnotationRevision != parent.annotationRevision {
                lastAnnotationRevision = parent.annotationRevision
                invalidateAnnotationsDisplay(in: pdfView)
            }
        }

        func invalidateAnnotationsDisplay(in pdfView: PDFView) {
            let currentStampSignature = visibleStampSignature(in: pdfView)
            let stampChanged = currentStampSignature != lastVisibleStampSignature
            lastVisibleStampSignature = currentStampSignature

            if skipNextAnnotationCacheRefresh {
                skipNextAnnotationCacheRefresh = false
                updatePageOverlays()
                return
            }
            if stampChanged,
               let interactive = pdfView as? InteractivePDFView,
               interactive.inlineTextEditor == nil,
               interactive.activeImageInteraction == nil,
               interactive.activeAnnotationDrag == nil,
               interactive.activeInkPage == nil,
               interactive.activeEraseSession == nil {
                interactive.refreshPDFKitPageCachePreservingViewport()
                return
            }
            if pdfView.document != nil {
                let pagesToInvalidate = Array(Set(pdfView.visiblePages + (pdfView.currentPage.map { [$0] } ?? [])))
                for page in pagesToInvalidate {
                    pdfView.annotationsChanged(on: page)
                }
            }
            pdfView.setNeedsDisplay(pdfView.visibleRect)
            if let docView = pdfView.documentView {
                let visibleDocRect = docView.convert(pdfView.visibleRect, from: pdfView).intersection(docView.bounds)
                if !visibleDocRect.isNull, !visibleDocRect.isEmpty {
                    docView.setNeedsDisplay(visibleDocRect)
                }
            }
            updatePageOverlays()
        }

        private func visibleStampSignature(in pdfView: PDFView) -> [StampSnapshot] {
            guard pdfView.document != nil else { return [] }
            let pages = Array(Set(pdfView.visiblePages + (pdfView.currentPage.map { [$0] } ?? [])))
            return pages
                .flatMap(\.annotations)
                .filter { $0.type == "Stamp" }
                .map {
                    StampSnapshot(
                        id: ObjectIdentifier($0),
                        bounds: $0.bounds,
                        shouldDisplay: $0.shouldDisplay,
                        modificationDate: $0.modificationDate,
                        contents: $0.contents
                    )
                }
        }

        private let pageOverlays = NSMapTable<PDFPage, PDFPageOverlayView>.weakToWeakObjects()

        /// Without this, PDFKit opens every kind of link, including local programs.
        public func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
            if url.isFileURL || url.scheme == nil, let onOpenFileLink = parent.onOpenFileLink {
                onOpenFileLink(url, nil)
            } else {
                DocumentLink.open(url)
            }
        }

        /// A link to a page of another PDF.
        public func pdfViewOpenPDF(_ sender: PDFView, forRemoteGoToAction action: PDFActionRemoteGoTo) {
            // PDFKit has no URL here when the document was not read from a file, although Swift sees a non-optional.
            guard let url = action.value(forKey: "URL") as? URL, let onOpenFileLink = parent.onOpenFileLink else {
                NSSound.beep()
                return
            }
            onOpenFileLink(url, action.pageIndex)
        }

        public func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
            let overlay = PDFPageOverlayView(pdfView: view, page: page, coordinator: self)
            pageOverlays.setObject(overlay, forKey: page)
            return overlay
        }

        func overlay(for page: PDFPage) -> PDFPageOverlayView? {
            pageOverlays.object(forKey: page)
        }

        private var pageOverlayViews: [PDFPageOverlayView] {
            pageOverlays.objectEnumerator()?.allObjects as? [PDFPageOverlayView] ?? []
        }

        func updatePageOverlays() {
            (observedPDFView)?.syncDarkPaperBackingLayers()
            for overlay in pageOverlayViews {
                overlay.updateTextInteraction()
                overlay.needsDisplay = true
            }
        }

        func hideTextBoxResizeGrips(except page: PDFPage? = nil) {
            for overlay in pageOverlayViews where overlay.page !== page {
                overlay.hideTextBoxResizeGrips()
            }
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.onFreeTextTextChanged?(textView.string)
        }

        public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            parent.onEscapePressed?()
            return true
        }

        /// PDFKit edits a text field in a text view of its own and doesn't report the change.
        @objc func handleFormFieldTyping(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView, let pdfView = observedPDFView,
                  textView !== pdfView.inlineTextEditor?.textView, textView.isDescendant(of: pdfView) else { return }
            parent.onFormChanged?()
        }

        @objc func handleAnnotationHit(_ notification: Notification) {
            guard let annotation = notification.userInfo?["PDFAnnotationHit"] as? PDFAnnotation,
                  annotation.type == "Widget", annotation.widgetFieldType != .text else { return }
            observedPDFView?.performFormSwitch(annotation)
            // A Reset button changes its fields only after this.
            Task { [weak self] in self?.parent.onFormChanged?() }
        }

        @objc func handleSelectionChange(_ notification: Notification) {
            guard !isRestoringPageAppearance, let pdfView = notification.object as? PDFView else { return }
            parent.onSelectionChanged?(pdfView.currentSelection)
        }
    }
}
