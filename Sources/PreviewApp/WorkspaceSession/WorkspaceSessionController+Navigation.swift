import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import SwiftUI

extension WorkspaceSessionController {
    public func updateTabPDFPosition(
        tabID: UUID,
        pageIndex: Int,
        zoomScale: Double,
        zoomMode: TabZoomMode? = nil,
        recordHistoryJump: Bool = false
    ) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let oldPage = tabs[idx].pdfPageIndex
        if oldPage != pageIndex,
           let session = activeFreeTextSession,
           session.tabID == tabID,
           session.pageIndex != pageIndex {
            finishFreeTextEditing()
        }
        let resolvedMode = zoomMode ?? tabs[idx].zoomMode
        guard oldPage != pageIndex
            || abs(tabs[idx].zoomScale - zoomScale) > 0.004
            || tabs[idx].zoomMode != resolvedMode else { return }
        tabs[idx].pdfPageIndex = pageIndex
        tabs[idx].zoomScale = zoomScale
        tabs[idx].zoomMode = resolvedMode
        if !isNavigatingHistory && oldPage != pageIndex {
            ensureHistoryInitialized(for: tabID, fallbackLocation: NavigationLocation(pageIndex: oldPage))
            let newLoc = NavigationLocation(pageIndex: pageIndex)
            if recordHistoryJump || abs(pageIndex - oldPage) > 2 {
                tabHistories[tabID]?.visit(newLoc)
            } else {
                tabHistories[tabID]?.updateCurrentInPlace(newLoc)
            }
        }
        try? coordinator.store.updateTabPosition(
            tabID: tabID,
            pdfPageIndex: pageIndex,
            scrollOffsetY: tabs[idx].scrollOffsetY,
            zoomScale: zoomScale,
            zoomMode: resolvedMode
        )
    }

    public func updateTabZoomMode(_ mode: TabZoomMode, for tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        guard tabs[idx].zoomMode != mode else { return }
        tabs[idx].zoomMode = mode
        try? coordinator.store.updateTabPosition(
            tabID: tabID,
            pdfPageIndex: tabs[idx].pdfPageIndex,
            scrollOffsetY: tabs[idx].scrollOffsetY,
            zoomScale: tabs[idx].zoomScale,
            zoomMode: mode
        )
    }

    public func stepPDFPage(by delta: Int) {
        guard let (tab, doc) = activePDFDocument(), let idx = activeTabIndex else { return }
        let next = min(max(0, tab.pdfPageIndex + delta), max(0, doc.pageCount - 1))
        updateTabPDFPosition(tabID: tab.id, pageIndex: next, zoomScale: tabs[idx].zoomScale, recordHistoryJump: true)
    }

    func handlePDFArrow(_ direction: MoveCommandDirection) -> Bool {
        guard let (tab, document) = activePDFDocument(), !document.isLocked, document.pageCount > 0 else {
            return false
        }
        let isContinuous = pdfDisplayMode(for: tab).readingLayout(for: tab.zoomMode).isContinuous
        if isContinuous && (direction == .up || direction == .down) {
            return false // Let PDFKit scroll the focused document.
        }
        switch direction {
        case .up, .left: stepPDFPage(by: -1)
        case .down, .right: stepPDFPage(by: 1)
        @unknown default: return false
        }
        return true
    }

    public func setEPUBChapter(_ chapterIndex: Int, for tabID: UUID) {
        let old = epubChapterIndices[tabID, default: 0]
        if !isNavigatingHistory && old != chapterIndex {
            ensureHistoryInitialized(for: tabID)
            updateEPUBHistorySpot(for: tabID)
        }
        epubChapterIndices[tabID] = chapterIndex
        if old != chapterIndex {
            clearEPUBSelection(for: tabID)
            epubLiveCFIs.removeValue(forKey: tabID)
            epubLiveScrollOffsets.removeValue(forKey: tabID)
            epubLiveScrollRatios.removeValue(forKey: tabID)
            epubBookStates[tabID]?.cfi = nil
            epubBookStates[tabID]?.scrollOffsetY = nil
            epubBookStates[tabID]?.scrollRatio = nil
            // The reader selects a reveal again on every chapter load; a stale one would jump to it on the next page.
            epubSearchReveals.removeValue(forKey: tabID)
        }
        if !isNavigatingHistory && old != chapterIndex {
            tabHistories[tabID]?.visit(NavigationLocation(chapterIndex: chapterIndex))
        }
    }

    /// A link led to another spot in the chapter that is already open.
    func recordEPUBJumpWithinChapter(for tabID: UUID) {
        ensureHistoryInitialized(for: tabID)
        updateEPUBHistorySpot(for: tabID)
        tabHistories[tabID]?.visit(NavigationLocation(chapterIndex: epubChapterIndices[tabID, default: 0]))
    }

    /// Without a passage, a link to the chapter that is already open leaves the page where it is.
    func openEPUBPassage(_ passage: EPUBTextRevealRequest?, inChapter chapter: Int, for tabID: UUID) {
        guard epubDocuments[tabID]?.chapters.indices.contains(chapter) == true else { return }
        if passage != nil, epubChapterIndices[tabID, default: 0] == chapter { recordEPUBJumpWithinChapter(for: tabID) }
        setEPUBChapter(chapter, for: tabID)
        guard let passage else { return }
        // An open Find bar would move the page to its own match. A book that took a while to open can be behind another tab.
        if uiState.activeTabID == tabID { isFindPresented = false }
        epubSearchReveals[tabID] = passage
    }

    /// Shown once. Otherwise the reader would be taken back to it whenever the tab opens again.
    /// The next chapter can be waiting to show the same words.
    func finishEPUBReveal(_ request: EPUBTextRevealRequest, inChapter chapter: Int, for tabID: UUID) {
        guard epubChapterIndices[tabID, default: 0] == chapter, epubSearchReveals[tabID] == request else { return }
        epubSearchReveals.removeValue(forKey: tabID)
    }

    /// Scrolling is not recorded as it happens, so the place being left is filled in just before leaving it.
    func updateEPUBHistorySpot(for tabID: UUID) {
        guard tabs.first(where: { $0.id == tabID })?.kind == .epub, let current = tabHistories[tabID]?.current else { return }
        tabHistories[tabID]?.updateCurrentInPlace(NavigationLocation(
            filePath: current.filePath,
            chapterIndex: epubChapterIndices[tabID, default: 0],
            epubSpot: epubSpot(for: tabID)
        ))
    }

    private func epubSpot(for tabID: UUID) -> EPUBSpot? {
        let spot = EPUBSpot(
            cfi: epubInitialCFI(for: tabID),
            scrollY: epubInitialScrollY(for: tabID),
            scrollRatio: epubInitialScrollRatio(for: tabID)
        )
        return spot == EPUBSpot() ? nil : spot
    }

    func setEPUBOutsideChapters(_ isOutside: Bool, for tabID: UUID) {
        guard epubTabsOutsideChapters.contains(tabID) != isOutside else { return }
        if isOutside { epubTabsOutsideChapters.insert(tabID) } else { epubTabsOutsideChapters.remove(tabID) }
    }

    func stepEPUBChapter(by delta: Int) {
        guard let tab = activeTab, let document = epubDocuments[tab.id], !document.chapters.isEmpty else { return }
        let last = document.chapters.count - 1
        let current = min(max(0, epubChapterIndices[tab.id, default: 0]), last)
        let next = min(max(0, current + delta), last)
        setEPUBChapter(next, for: tab.id)
    }

    /// Goes to a page by its number in the file, or by the number printed on it, such as "iv".
    func goToPDFPage(named name: String) -> Bool {
        guard let (_, doc) = activePDFDocument() else { return false }
        let name = name.trimmingCharacters(in: .whitespaces)
        let index: Int? = if let number = Int(name) {
            (1...max(1, doc.pageCount)).contains(number) ? number - 1 : nil
        } else {
            name.isEmpty ? nil : (0..<doc.pageCount).first { doc.page(at: $0)?.label?.caseInsensitiveCompare(name) == .orderedSame }
        }
        guard let index else {
            showStatus("There is no page “\(name)”.")
            return false
        }
        goToPDFPage(index)
        return true
    }

    public func goToPDFPage(_ index: Int) {
        guard let (tab, doc) = activePDFDocument(), let idx = activeTabIndex else { return }
        let clamped = min(max(0, index), max(0, doc.pageCount - 1))
        if activeFreeTextSession?.tabID == tab.id { finishFreeTextEditing() }
        updateTabPDFPosition(tabID: tab.id, pageIndex: clamped, zoomScale: tabs[idx].zoomScale, recordHistoryJump: true)
    }

    public func jumpToMarkdownLocation(_ cursorLocation: Int, in tabID: UUID) {
        guard let textView = markdownController(for: tabID).textView else { return }
        let oldLocation = textView.selectedRange().location
        if !isNavigatingHistory && oldLocation != cursorLocation {
            ensureHistoryInitialized(for: tabID, fallbackLocation: NavigationLocation(cursorLocation: oldLocation))
            tabHistories[tabID]?.visit(NavigationLocation(cursorLocation: cursorLocation))
        }
        let maxLen = (textView.string as NSString).length
        let safeRange = NSRange(location: min(max(0, cursorLocation), maxLen), length: 0)
        textView.setSelectedRange(safeRange)
        textView.scrollRangeToVisible(safeRange)
    }

    public var canGoBack: Bool {
        guard let tabID = uiState.activeTabID else { return false }
        return epubTabsOutsideChapters.contains(tabID) || tabHistories[tabID]?.canGoBack ?? false
    }

    public var canGoForward: Bool {
        guard let tabID = uiState.activeTabID else { return false }
        return tabHistories[tabID]?.canGoForward ?? false
    }

    @discardableResult
    public func navigateBack() -> Bool {
        guard let tabID = uiState.activeTabID else { return false }
        if epubTabsOutsideChapters.remove(tabID) != nil {
            // The chapter's place was kept, so going back to it takes no step in the history.
            epubSpotRequests[tabID] = EPUBSpotRequest(spot: epubSpot(for: tabID) ?? EPUBSpot(scrollY: 0))
            return true
        }
        updateEPUBHistorySpot(for: tabID)
        guard var history = tabHistories[tabID],
              let target = history.goBack() else { return false }
        tabHistories[tabID] = history
        applyNavigationLocation(target, in: tabID)
        return true
    }

    @discardableResult
    public func navigateForward() -> Bool {
        guard let tabID = uiState.activeTabID else { return false }
        updateEPUBHistorySpot(for: tabID)
        guard var history = tabHistories[tabID],
              let target = history.goForward() else { return false }
        tabHistories[tabID] = history
        applyNavigationLocation(target, in: tabID)
        return true
    }

    func ensureHistoryInitialized(for tabID: UUID, fallbackLocation: NavigationLocation? = nil) {
        if tabHistories[tabID] == nil {
            tabHistories[tabID] = NavigationHistoryStack(initialLocation: fallbackLocation ?? initialNavigationLocation(for: tabID))
        }
    }

    func initialNavigationLocation(for tabID: UUID) -> NavigationLocation? {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return nil }
        let filePath = tab.fileURL.standardizedFileURL.path
        switch tab.kind {
        case .pdf:
            return NavigationLocation(filePath: filePath, pageIndex: tab.pdfPageIndex)
        case .epub:
            return NavigationLocation(filePath: filePath, chapterIndex: epubChapterIndices[tabID, default: 0], epubSpot: epubSpot(for: tabID))
        case .markdown, .text, .rtf, .json:
            let loc = markdownController(for: tabID).textView?.selectedRange().location ?? 0
            return NavigationLocation(filePath: filePath, cursorLocation: loc)
        case .image, .unsupported:
            return NavigationLocation(filePath: filePath)
        case .graph, .translation:
            return NavigationLocation()
        }
    }

    private func applyNavigationLocation(_ location: NavigationLocation, in tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        isNavigatingHistory = true
        defer { isNavigatingHistory = false }

        if let targetFilePath = location.filePath,
           WorkspaceScopeGate.resolveCanonicalURL(URL(fileURLWithPath: targetFilePath)).path
               != WorkspaceScopeGate.resolveCanonicalURL(tabs[idx].fileURL).path {
            autosaveBeforeReplacingTab(tabID)
            let targetURL = URL(fileURLWithPath: targetFilePath).standardizedFileURL
            let targetKind = DocumentKind.detect(for: targetURL)
            guard targetKind != .unsupported, targetKind != .graph else { return }
            unloadCachedResources(for: tabID, preserveHistory: true)
            forgetMarkdownView(for: tabID)
            markdownTexts.removeValue(forKey: tabID)
            documentVersions.removeValue(forKey: tabID)
            documentLoadErrors.removeValue(forKey: tabID)
            documentSaveErrors.removeValue(forKey: tabID)
            documentConflicts.remove(tabID)
            tabs[idx].filePath = targetURL.path
            tabs[idx].title = targetURL.lastPathComponent
            tabs[idx].kind = targetKind
            if targetKind == .pdf { newPDFTabIDs.insert(tabID) }
            loadDocumentIfNeeded(for: tabID)
            persistTabsAndUI()
        }

        if let pageIndex = location.pageIndex, tabs[idx].kind == .pdf {
            let maxPage = max(0, (pdfDocuments[tabID]?.pageCount ?? Int.max) - 1)
            let clamped = min(max(0, pageIndex), maxPage)
            if activeFreeTextSession?.tabID == tabID { finishFreeTextEditing() }
            updateTabPDFPosition(tabID: tabID, pageIndex: clamped, zoomScale: tabs[idx].zoomScale)
        } else if let chapterIndex = location.chapterIndex, tabs[idx].kind == .epub {
            let clamped = max(0, chapterIndex)
            if epubChapterIndices[tabID] != clamped {
                clearEPUBSelection(for: tabID)
                epubLiveCFIs.removeValue(forKey: tabID)
                epubLiveScrollOffsets.removeValue(forKey: tabID)
                epubLiveScrollRatios.removeValue(forKey: tabID)
                epubBookStates[tabID]?.cfi = nil
                epubBookStates[tabID]?.scrollOffsetY = nil
                epubBookStates[tabID]?.scrollRatio = nil
            }
            epubChapterIndices[tabID] = clamped
            // What was still to be shown is in the chapter being left.
            epubSearchReveals.removeValue(forKey: tabID)
            if let spot = location.epubSpot {
                epubLiveCFIs[tabID] = spot.cfi
                epubLiveScrollOffsets[tabID] = spot.scrollY
                epubLiveScrollRatios[tabID] = spot.scrollRatio
                epubSpotRequests[tabID] = EPUBSpotRequest(spot: spot)
            }
        } else if let anchor = location.headingAnchor, tabs[idx].kind == .markdown {
            scrollTabToHeading(tabID, anchor: anchor)
        } else if let cursorLocation = location.cursorLocation, tabs[idx].kind.isEditableText,
                  let textView = markdownController(for: tabID).textView {
            let maxLen = (textView.string as NSString).length
            let safeRange = NSRange(location: min(max(0, cursorLocation), maxLen), length: 0)
            textView.setSelectedRange(safeRange)
            textView.scrollRangeToVisible(safeRange)
        }
    }
}
