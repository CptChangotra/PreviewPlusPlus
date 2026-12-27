import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewMarkdown
import PreviewPDF

extension WorkspaceSessionController {
    func pdfDisplayMode(for tab: TabState) -> PDFDisplayMode {
        Self.mapPDFDisplayMode(tab.pdfLayout ?? defaultPDFDisplayMode)
    }

    func updateDefaultPDFDisplayMode(_ mode: DefaultPDFDisplayMode) {
        guard defaultPDFDisplayMode != mode else { return }
        for index in tabs.indices where tabs[index].kind == .pdf && tabs[index].pdfLayout == nil {
            tabs[index].pdfLayout = defaultPDFDisplayMode
        }
        persistTabsAndUI()
        defaultPDFDisplayMode = mode
    }

    /// Dark pages belong to one tab. `default` is the Settings choice for tabs that never picked.
    func usesDarkPDFPages(for tab: TabState?, default appearance: PDFPageAppearance, systemIsDark: Bool) -> Bool {
        // Read the live tab: some views hold a copy from before the change.
        let live = tab.flatMap { tab in tabs.first { $0.id == tab.id } } ?? tab
        return live?.pdfDarkPages ?? appearance.usesDarkPages(systemIsDark: systemIsDark)
    }

    func setActivePDFDarkPages(_ isDark: Bool) {
        guard let index = activeTabIndex, tabs[index].kind == .pdf else { return }
        let appearance = UserDefaults.standard.string(forKey: PDFPageAppearance.defaultsKey)
            .flatMap(PDFPageAppearance.init(rawValue:)) ?? .defaultAppearance
        let systemIsDark = NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if usesDarkPDFPages(for: tabs[index], default: appearance, systemIsDark: systemIsDark) != isDark {
            pdfDarkPagesRevisions[tabs[index].id, default: 0] += 1
        }
        tabs[index].pdfDarkPages = isDark
        persistTabsAndUI()
    }

    public static let pdfDisplayModes: [PDFDisplayMode] = [
        .singlePage,
        .singlePageContinuous,
        .twoUp,
        .twoUpContinuous
    ]

    func setPDFDisplayMode(_ mode: PDFDisplayMode) {
        guard let index = activeTabIndex,
              tabs[index].kind == .pdf,
              let layout = DefaultPDFDisplayMode.allCases.first(where: { Self.mapPDFDisplayMode($0) == mode }) else { return }
        tabs[index].pdfLayout = layout
        persistTabsAndUI()
        if activeZoomMode == .fitPage, mode.isContinuous {
            zoomToFitWidth()
        }
    }

    public func cyclePDFDisplayMode(by delta: Int) {
        let modes = Self.pdfDisplayModes
        let currentIndex = modes.firstIndex(of: pdfDisplayMode) ?? 1
        let nextIndex = (currentIndex + delta + modes.count) % modes.count
        setPDFDisplayMode(modes[nextIndex])
        showStatus(pdfDisplayModeName)
    }

    var pdfDisplayModeName: String {
        (activeTab?.pdfLayout ?? defaultPDFDisplayMode).displayName
    }

    public func rotateActiveDocument(by degrees: Int) {
        guard let tab = activeTab else { return }
        switch tab.kind {
        case .pdf:
            rotateCurrentPDFPage(by: degrees)
        case .image:
            imageRotations[tab.id, default: 0] += Double(degrees)
        case .markdown, .text, .rtf, .json, .epub, .graph, .translation, .unsupported:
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
            var bookState = epubBookStates[tab.id] ?? EPUBBookState(chapterIndex: epubChapterIndices[tab.id, default: 0])
            bookState.zoomScale = tabs[idx].zoomScale
            bookState.displayMode = tabs[idx].pdfLayout
            epubBookStates[tab.id] = bookState
            try? coordinator.store.saveEPUBBookState(bookState, forFilePath: tabs[idx].fileURL.path)
        case .markdown:
            // Notes reflow, so zoom is the text size shared by every note (also in Settings).
            let range = MarkdownStyle.sizeRange
            let current = UserDefaults.standard.object(forKey: MarkdownStyle.sizeKey) as? Double ?? MarkdownStyle.defaultSize
            let step = (delta ?? 0) < 0 ? -2.0 : 2.0
            let next = reset || delta == nil ? MarkdownStyle.defaultSize : min(range.upperBound, max(range.lowerBound, current + step))
            UserDefaults.standard.set(next, forKey: MarkdownStyle.sizeKey)
        case .text, .rtf, .json, .graph, .translation, .unsupported:
            break
        }
    }

    public var canZoomActiveDocument: Bool {
        guard let kind = activeTab?.kind else { return false }
        return kind == .pdf || kind == .image || kind == .epub || kind == .markdown
    }

    public var activeZoomMode: TabZoomMode {
        activeTab?.zoomMode ?? .fitWidth
    }

    public var activeZoomPercent: Int {
        guard let tab = activeTab else { return 100 }
        if tab.kind == .markdown {
            let size = UserDefaults.standard.object(forKey: MarkdownStyle.sizeKey) as? Double
            return MarkdownStyle.zoomPercent(forSize: size ?? MarkdownStyle.defaultSize)
        }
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

    // MARK: - EPUB Per-Book Preferences & Position

    public func epubAppearance(for tabID: UUID) -> EPUBAppearanceSettings {
        epubBookStates[tabID]?.appearanceOverride ?? epubGlobalAppearance
    }

    /// The page colours of an EPUB tab, which its tab and floating pills share. Nil for every other kind.
    func epubPalette(for tab: TabState?, systemIsDark: Bool) -> EPUBThemePalette? {
        guard let tab, tab.kind == .epub else { return nil }
        return epubAppearance(for: tab.id).theme.palette(isSystemDark: systemIsDark)
    }

    public func setEPUBAppearance(_ appearance: EPUBAppearanceSettings, for tabID: UUID) {
        var bookState = epubBookStates[tabID] ?? EPUBBookState(chapterIndex: epubChapterIndices[tabID, default: 0])
        let previousTheme = bookState.appearanceOverride?.theme ?? epubGlobalAppearance.theme
        bookState.appearanceOverride = appearance
        bookState.showCoverAlone = appearance.showCoverAlone
        epubBookStates[tabID] = bookState
        if appearance.theme != previousTheme {
            epubGlobalAppearance.selectTheme(appearance.theme)
            try? coordinator.store.saveEPUBGlobalAppearance(epubGlobalAppearance)
        }
        if let tab = tabs.first(where: { $0.id == tabID }) {
            try? coordinator.store.saveEPUBBookState(bookState, forFilePath: tab.fileURL.path)
        }
    }

    public func resetEPUBAppearance(for tabID: UUID) {
        setEPUBAppearance(.default, for: tabID)
    }

    public func epubInitialCFI(for tabID: UUID) -> String? {
        epubLiveCFIs[tabID] ?? epubBookStates[tabID]?.cfi
    }

    public func epubInitialScrollY(for tabID: UUID) -> Double? {
        epubLiveScrollOffsets[tabID] ?? epubBookStates[tabID]?.scrollOffsetY
    }

    public func epubInitialScrollRatio(for tabID: UUID) -> Double? {
        epubLiveScrollRatios[tabID] ?? epubBookStates[tabID]?.scrollRatio
    }

    public func updateEPUBPosition(
        chapterIndex: Int,
        cfi: String?,
        scrollOffsetY: Double? = nil,
        scrollRatio: Double? = nil,
        for tabID: UUID
    ) {
        let chapterChanged = epubChapterIndices[tabID] != chapterIndex
        if chapterChanged {
            epubChapterIndices[tabID] = chapterIndex
        }
        if let cfi, !cfi.isEmpty {
            epubLiveCFIs[tabID] = cfi
        } else if chapterChanged {
            epubLiveCFIs.removeValue(forKey: tabID)
            epubBookStates[tabID]?.cfi = nil
        }

        if let scrollOffsetY, scrollOffsetY >= 0 {
            epubLiveScrollOffsets[tabID] = scrollOffsetY
        } else if chapterChanged {
            epubLiveScrollOffsets.removeValue(forKey: tabID)
            epubBookStates[tabID]?.scrollOffsetY = nil
        }

        if let scrollRatio, scrollRatio >= 0 {
            epubLiveScrollRatios[tabID] = scrollRatio
        } else if chapterChanged {
            epubLiveScrollRatios.removeValue(forKey: tabID)
            epubBookStates[tabID]?.scrollRatio = nil
        }

        // In live UI sessions, keep same-chapter scroll updates out of @Observable/SQLite hot path
        // and persist after a short debounce; flush immediately on chapter change or in tests.
        guard !coordinator.usesPersistentAppServices || chapterChanged else {
            scheduleEPUBStateSave(for: tabID, chapterIndex: chapterIndex)
            return
        }

        commitEPUBPositionSave(for: tabID, chapterIndex: chapterIndex)
    }

    private func scheduleEPUBStateSave(for tabID: UUID, chapterIndex: Int) {
        epubStateSaveTask?.cancel()
        epubStateSaveTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.commitEPUBPositionSave(for: tabID, chapterIndex: chapterIndex)
        }
    }

    private func commitEPUBPositionSave(for tabID: UUID, chapterIndex: Int) {
        var bookState = epubBookStates[tabID] ?? EPUBBookState(chapterIndex: chapterIndex)
        bookState.chapterIndex = chapterIndex
        if let liveCFI = epubLiveCFIs[tabID], !liveCFI.isEmpty {
            bookState.cfi = liveCFI
        }
        if let scrollY = epubLiveScrollOffsets[tabID] {
            bookState.scrollOffsetY = scrollY
        }
        if let ratio = epubLiveScrollRatios[tabID] {
            bookState.scrollRatio = ratio
        }
        if let doc = epubDocuments[tabID] {
            bookState.bookTitle = doc.title
        }
        bookState.lastOpenedAt = Date()
        if let tab = tabs.first(where: { $0.id == tabID }) {
            bookState.displayMode = tab.pdfLayout ?? bookState.displayMode
            bookState.zoomScale = tab.zoomScale
            epubBookStates[tabID] = bookState
            try? coordinator.store.saveEPUBBookState(bookState, forFilePath: tab.fileURL.path)
            coordinator.refreshRecentWelcomeLists()
        } else {
            epubBookStates[tabID] = bookState
        }
    }

    func flushPendingEPUBStateSaves(for targetTabID: UUID? = nil) {
        epubStateSaveTask?.cancel()
        epubStateSaveTask = nil
        for tab in tabs where tab.kind == .epub {
            if let targetTabID, tab.id != targetTabID { continue }
            if epubLiveCFIs[tab.id] != nil
                || epubLiveScrollOffsets[tab.id] != nil
                || epubLiveScrollRatios[tab.id] != nil
                || epubBookStates[tab.id] != nil {
                commitEPUBPositionSave(for: tab.id, chapterIndex: epubChapterIndices[tab.id, default: 0])
            }
        }
    }

    public func recordEPUBBookOpened(_ document: EPUBDocument, for tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }), tab.kind == .epub else { return }
        var bookState = epubBookStates[tabID] ?? EPUBBookState(chapterIndex: epubChapterIndices[tabID, default: 0])
        bookState.bookTitle = document.title
        bookState.lastOpenedAt = Date()
        bookState.zoomScale = tab.zoomScale
        epubBookStates[tabID] = bookState
        try? coordinator.store.saveEPUBBookState(bookState, forFilePath: tab.fileURL.path)
        coordinator.refreshRecentWelcomeLists()
    }

    public func restoreEPUBBookStateIfNeeded(for tabID: UUID) {
        loadEPUBAnnotationsIfNeeded(for: tabID)
        guard epubBookStates[tabID] == nil,
              let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let filePath = tabs[idx].fileURL.path
        guard let stored = try? coordinator.store.fetchEPUBBookState(forFilePath: filePath) else { return }
        epubBookStates[tabID] = stored
        if let cfi = stored.cfi {
            epubLiveCFIs[tabID] = cfi
        }
        if let scrollY = stored.scrollOffsetY {
            epubLiveScrollOffsets[tabID] = scrollY
        }
        if let ratio = stored.scrollRatio {
            epubLiveScrollRatios[tabID] = ratio
        }
        if let savedMode = stored.displayMode {
            tabs[idx].pdfLayout = savedMode
        }
        if let savedZoom = stored.zoomScale, savedZoom > 0.05 {
            tabs[idx].zoomScale = min(max(savedZoom, 0.5), 3.0)
            tabs[idx].zoomMode = .custom
        }
        if stored.chapterIndex > 0 || epubChapterIndices[tabID] == nil {
            epubChapterIndices[tabID] = max(0, stored.chapterIndex)
        }
    }
}
