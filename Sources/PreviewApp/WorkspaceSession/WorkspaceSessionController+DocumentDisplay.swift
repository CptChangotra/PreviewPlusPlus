import AppKit
import PDFKit
import PreviewCore
import PreviewPDF

extension WorkspaceSessionController {
    func pdfDisplayMode(for tab: TabState) -> PDFDisplayMode {
        Self.mapPDFDisplayMode(tab.pdfLayout ?? defaultPDFDisplayMode)
    }

    public func epubDisplayMode(for tab: TabState) -> DefaultPDFDisplayMode {
        tab.pdfLayout ?? defaultPDFDisplayMode
    }

    public static let pdfDisplayModes: [PDFDisplayMode] = [
        .singlePage,
        .singlePageContinuous,
        .twoUp,
        .twoUpContinuous
    ]

    func setPDFDisplayMode(_ mode: PDFDisplayMode) {
        guard let index = activeTabIndex,
              tabs[index].kind == .pdf || tabs[index].kind == .epub,
              let layout = DefaultPDFDisplayMode.allCases.first(where: { Self.mapPDFDisplayMode($0) == mode }) else { return }
        tabs[index].pdfLayout = layout
        persistTabsAndUI()
        if activeTab?.kind == .pdf, activeZoomMode == .fitPage, mode.isContinuous {
            zoomToFitWidth()
        }
    }

    public func cyclePDFDisplayMode(by delta: Int) {
        let modes = Self.pdfDisplayModes
        let currentIndex = modes.firstIndex(of: pdfDisplayMode) ?? 1
        let nextIndex = (currentIndex + delta + modes.count) % modes.count
        setPDFDisplayMode(modes[nextIndex])
        let label = switch pdfDisplayMode {
        case .singlePage: "Single Page"
        case .singlePageContinuous: "Continuous Scroll"
        case .twoUp: "Two Pages"
        case .twoUpContinuous: "Two Pages Continuous"
        @unknown default: "View Mode"
        }
        showStatus(label)
    }

    public func rotateActiveDocument(by degrees: Int) {
        guard let tab = activeTab else { return }
        switch tab.kind {
        case .pdf:
            rotateCurrentPDFPage(by: degrees)
        case .image:
            imageRotations[tab.id, default: 0] += Double(degrees)
        case .markdown, .epub, .graph, .unsupported:
            break
        }
    }

    func finishPDFOpenZoom(for tabID: UUID) {
        newPDFTabIDs.remove(tabID)
    }

    public func updatePDFFitMetrics(_ metrics: PDFZoomFitMetrics, for tabID: UUID) {
        pdfFitMetricsByTab[tabID] = metrics
    }

    public func zoomToFitWidth() {
        guard let idx = activeTabIndex else { return }
        let tabID = tabs[idx].id
        let kind = tabs[idx].kind
        guard kind == .pdf || kind == .image || kind == .epub else { return }
        tabs[idx].zoomMode = .fitWidth
        if kind == .pdf {
            pdfFitWidthRevisions[tabID, default: 0] += 1
        }
        try? coordinator.store.updateTabPosition(
            tabID: tabID,
            pdfPageIndex: tabs[idx].pdfPageIndex,
            scrollOffsetY: tabs[idx].scrollOffsetY,
            zoomScale: tabs[idx].zoomScale,
            zoomMode: .fitWidth
        )
        if let metrics = pdfFitMetricsByTab[tabID], kind == .pdf {
            showStatus("Fit Width (\(Int((metrics.fitWidthScale * 100).rounded()))%)")
        } else {
            showStatus("Fit Width")
        }
    }

    public func zoomToFitHeight() {
        guard let idx = activeTabIndex else { return }
        let tabID = tabs[idx].id
        let kind = tabs[idx].kind
        guard kind == .pdf || kind == .image || kind == .epub else { return }
        tabs[idx].zoomMode = .fitPage
        if kind == .pdf {
            pdfFitHeightRevisions[tabID, default: 0] += 1
        }
        try? coordinator.store.updateTabPosition(
            tabID: tabID,
            pdfPageIndex: tabs[idx].pdfPageIndex,
            scrollOffsetY: tabs[idx].scrollOffsetY,
            zoomScale: tabs[idx].zoomScale,
            zoomMode: .fitPage
        )
        if let metrics = pdfFitMetricsByTab[tabID], kind == .pdf {
            showStatus("Fit Height (\(Int((metrics.fitHeightScale * 100).rounded()))%)")
        } else {
            showStatus("Fit Height")
        }
    }

    public func zoomActiveDocument(by delta: Double?, reset: Bool = false, fit: Bool = false) {
        guard let idx = activeTabIndex else { return }
        let tab = tabs[idx]
        switch tab.kind {
        case .pdf:
            if fit {
                tabs[idx].zoomMode = .fitPage
                pdfFitRevisions[tab.id, default: 0] += 1
            } else if reset {
                tabs[idx].zoomMode = .custom
                tabs[idx].zoomScale = 1.0
                pdfZoomRevisions[tab.id, default: 0] += 1
            } else {
                tabs[idx].zoomMode = .custom
                let current = tab.zoomScale > 0.09 ? tab.zoomScale : 1.0
                let result = PDFZoomSnapCalculator.nextScale(
                    currentScale: current,
                    delta: delta ?? 0,
                    fitMetrics: pdfFitMetricsByTab[tab.id]
                )
                tabs[idx].zoomScale = result.scale
                pdfZoomRevisions[tab.id, default: 0] += 1
                if let snapped = result.snappedTo {
                    showStatus("\(snapped.rawValue) (\(Int((result.scale * 100).rounded()))%)")
                }
            }
            try? coordinator.store.updateTabPosition(
                tabID: tab.id,
                pdfPageIndex: tabs[idx].pdfPageIndex,
                scrollOffsetY: tabs[idx].scrollOffsetY,
                zoomScale: tabs[idx].zoomScale,
                zoomMode: tabs[idx].zoomMode
            )
        case .image:
            if fit {
                tabs[idx].zoomMode = .fitPage
            } else if reset {
                tabs[idx].zoomMode = .custom
                tabs[idx].zoomScale = 1.0
            } else if let delta {
                tabs[idx].zoomMode = .custom
                tabs[idx].zoomScale = AutoFitCalculator.clampScale(tabs[idx].zoomScale + delta)
            }
            try? coordinator.store.updateTabPosition(
                tabID: tab.id,
                pdfPageIndex: tabs[idx].pdfPageIndex,
                scrollOffsetY: tabs[idx].scrollOffsetY,
                zoomScale: tabs[idx].zoomScale,
                zoomMode: tabs[idx].zoomMode
            )
        case .epub:
            if fit {
                tabs[idx].zoomMode = .fitPage
            } else if reset {
                tabs[idx].zoomMode = .custom
                tabs[idx].zoomScale = 1.0
            } else if let delta {
                tabs[idx].zoomMode = .custom
                let current = tab.zoomScale > 0.09 ? tab.zoomScale : 1.0
                tabs[idx].zoomScale = min(max(current + delta, 0.5), 3.0)
            }
            try? coordinator.store.updateTabPosition(
                tabID: tab.id,
                pdfPageIndex: tabs[idx].pdfPageIndex,
                scrollOffsetY: tabs[idx].scrollOffsetY,
                zoomScale: tabs[idx].zoomScale,
                zoomMode: tabs[idx].zoomMode
            )
        case .markdown, .graph, .unsupported:
            break
        }
    }

    public var canZoomActiveDocument: Bool {
        guard let kind = activeTab?.kind else { return false }
        return kind == .pdf || kind == .image || kind == .epub
    }

    public var activeZoomMode: TabZoomMode {
        activeTab?.zoomMode ?? .fitWidth
    }

    public var activeZoomPercent: Int {
        guard let tab = activeTab else { return 100 }
        let scale = tab.zoomScale > 0.05 ? tab.zoomScale : 1.0
        return Int((scale * 100.0).rounded())
    }

    public func zoomActiveImage(by delta: Double?, reset: Bool = false) {
        zoomActiveDocument(by: delta, reset: reset)
    }

    public static func mapPDFDisplayMode(_ mode: DefaultPDFDisplayMode) -> PDFDisplayMode {
        switch mode {
        case .singlePage: return .singlePage
        case .singlePageContinuous: return .singlePageContinuous
        case .twoUp: return .twoUp
        case .twoUpContinuous: return .twoUpContinuous
        }
    }

    public var pdfDisplayMode: PDFDisplayMode {
        activeTab.map { pdfDisplayMode(for: $0) } ?? Self.mapPDFDisplayMode(defaultPDFDisplayMode)
    }
}
