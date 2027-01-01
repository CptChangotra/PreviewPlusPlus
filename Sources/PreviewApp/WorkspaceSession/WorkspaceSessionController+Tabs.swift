import AppKit
import PreviewCore
import SwiftUI

extension WorkspaceSessionController {
    func reorderTab(_ sourceID: UUID, relativeTo targetID: UUID, after: Bool, persist: Bool = true) {
        guard sourceID != targetID,
              let source = tabs.first(where: { $0.id == sourceID }),
              let target = tabs.first(where: { $0.id == targetID }),
              source.isPinned == target.isPinned else { return }

        let sharedGroup = source.splitGroupID == target.splitGroupID ? source.splitGroupID : nil
        // A drag within one split changes pane order. Between splits, move the whole group.
        let movesTab: (TabState) -> Bool = { tab in
            tab.id == sourceID || (sharedGroup == nil && source.splitGroupID != nil && tab.splitGroupID == source.splitGroupID)
        }
        let matchesTarget: (TabState) -> Bool = { tab in
            tab.id == targetID || (sharedGroup == nil && target.splitGroupID != nil && tab.splitGroupID == target.splitGroupID)
        }
        var reordered = tabs.filter { !movesTab($0) }
        let destination = after ? reordered.lastIndex(where: matchesTarget) : reordered.firstIndex(where: matchesTarget)
        guard let destination else { return }
        reordered.insert(contentsOf: tabs.filter(movesTab), at: after ? destination + 1 : destination)
        guard reordered.map(\.id) != tabs.map(\.id) else { return }

        if let sharedGroup {
            let widths = splitTabs(in: sharedGroup).map(\.splitWeight)
            let indices = reordered.indices.filter { reordered[$0].splitGroupID == sharedGroup }
            for (index, width) in zip(indices, widths) {
                reordered[index].splitWeight = width
            }
            if activeTab?.splitGroupID == sharedGroup {
                preferredLeadingPaneID = nil
            }
        }

        tabs = reordered
        updateTabOrder()
        if persist {
            persistTabsAndUI()
        }
    }

    func restoreTabOrderSnapshot(_ snapshotTabs: [TabState], activeTabID: UUID?, focusedPaneID: UUID?) {
        let currentByID = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        var restored: [TabState] = []
        restored.reserveCapacity(snapshotTabs.count)
        for snap in snapshotTabs {
            if var live = currentByID[snap.id] {
                live.splitWeight = snap.splitWeight
                restored.append(live)
            }
        }
        for tab in tabs where !restored.contains(where: { $0.id == tab.id }) {
            restored.append(tab)
        }
        tabs = restored
        updateTabOrder()
        if let activeTabID, tabs.contains(where: { $0.id == activeTabID }) {
            uiState.activeTabID = activeTabID
        }
        if let focusedPaneID, tabs.contains(where: { $0.id == focusedPaneID }) {
            uiState.focusedPaneID = focusedPaneID
        }
        preferredLeadingPaneID = nil
        persistTabsAndUI()
    }

    @discardableResult
    func moveTabStep(_ tabID: UUID, direction: Int) -> Bool {
        guard direction != 0, let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        let entries = TabBarEntry.build(from: tabs)

        if let groupID = tab.splitGroupID {
            let members = splitTabs(in: groupID)
            if members.count > 1, let subIdx = members.firstIndex(where: { $0.id == tabID }) {
                let targetSubIdx = subIdx + (direction > 0 ? 1 : -1)
                if members.indices.contains(targetSubIdx) {
                    reorderTab(tabID, relativeTo: members[targetSubIdx].id, after: direction > 0)
                    return true
                }
            }
            guard let entryIdx = entries.firstIndex(where: {
                if case .splitCluster(let gid, _) = $0 { return gid == groupID }
                return false
            }) else { return false }
            let targetEntryIdx = entryIdx + (direction > 0 ? 1 : -1)
            guard entries.indices.contains(targetEntryIdx),
                  entries[targetEntryIdx].isPinned == tab.isPinned else { return false }
            reorderTab(tabID, relativeTo: entries[targetEntryIdx].primaryTabID, after: direction > 0)
            return true
        }

        guard let entryIdx = entries.firstIndex(where: { $0.primaryTabID == tabID }) else { return false }
        let targetEntryIdx = entryIdx + (direction > 0 ? 1 : -1)
        guard entries.indices.contains(targetEntryIdx),
              entries[targetEntryIdx].isPinned == tab.isPinned else { return false }
        reorderTab(tabID, relativeTo: entries[targetEntryIdx].primaryTabID, after: direction > 0)
        return true
    }

    func canMoveTabStep(_ tabID: UUID, direction: Int) -> Bool {
        guard direction != 0, let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        let entries = TabBarEntry.build(from: tabs)
        if let groupID = tab.splitGroupID {
            let members = splitTabs(in: groupID)
            if members.count > 1, let subIdx = members.firstIndex(where: { $0.id == tabID }),
               members.indices.contains(subIdx + (direction > 0 ? 1 : -1)) {
                return true
            }
            guard let entryIdx = entries.firstIndex(where: {
                if case .splitCluster(let gid, _) = $0 { return gid == groupID }
                return false
            }) else { return false }
            let targetIdx = entryIdx + (direction > 0 ? 1 : -1)
            return entries.indices.contains(targetIdx) && entries[targetIdx].isPinned == tab.isPinned
        }
        guard let entryIdx = entries.firstIndex(where: { $0.primaryTabID == tabID }) else { return false }
        let targetIdx = entryIdx + (direction > 0 ? 1 : -1)
        return entries.indices.contains(targetIdx) && entries[targetIdx].isPinned == tab.isPinned
    }

    public var activeTabIndex: Int? {
        guard let activeID = uiState.activeTabID else { return nil }
        return tabs.firstIndex(where: { $0.id == activeID })
    }

    public var activeTab: TabState? {
        guard let idx = activeTabIndex else { return nil }
        return tabs[idx]
    }

    public var dockWindowTitle: String {
        guard let tab = activeTab else {
            if let activeGroup {
                return activeGroup.workspaceID == nil
                    ? activeGroup.name
                    : "\(workspace.name) - \(activeGroup.name)"
            }
            return workspace.name
        }

        let filename = tab.kind.isFile ? tab.fileURL.lastPathComponent : tab.title
        if tab.splitGroupID != nil { return filename }
        if let activeGroup {
            return activeGroup.workspaceID == nil
                ? "\(activeGroup.name) - \(filename)"
                : "\(workspace.name) - \(filename)"
        }
        return isTemporaryWindow ? filename : "\(workspace.name) - \(filename)"
    }

    public func selectTab(_ tabID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        activateTab(tabID)
        saveUIState()
    }

    public func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectTab(tabs[index].id)
    }

    /// Selects the tab beside the active one, as the tab bar orders them, wrapping at either end.
    public func selectAdjacentTab(by delta: Int) {
        let order = TabBarEntry.build(from: tabs).flatMap(\.tabIDs)
        guard order.count > 1, let activeID = uiState.activeTabID,
              let index = order.firstIndex(of: activeID) else { return }
        selectTab(order[((index + delta) % order.count + order.count) % order.count])
    }

    public func requestCloseTab(_ tabID: UUID) {
        closeTab(tabID)
    }

    public func closeTab(_ tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        commitPendingEdits(for: tabID)
        if isDocumentDirty(tabID), !saveDocument(tabID) { return }
        let closingTab = tabs[index]
        coordinator.recordClosedTab(
            closingTab,
            epubChapterIndex: epubChapterIndices[tabID],
            in: self,
            atIndex: index
        )
        let splitPartnerID = nearbySplitPartner(ofTabAt: index)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // (1) Hide the closing document view immediately in the same runloop turn.
        hideDocumentViewsImmediately(for: tabID)

        let wasActive = (uiState.activeTabID == tabID)
        let neighborID: UUID? = if wasActive {
            splitPartnerID ?? {
                let remaining = tabs.filter { $0.id != tabID }
                guard !remaining.isEmpty else { return nil }
                return remaining[min(index, remaining.count - 1)].id
            }()
        } else {
            nil
        }

        // (2) Select the next tab & remove the closing tab (tab bar animates removal while document view is already hidden).
        tabs.remove(at: index)
        if let groupID = closingTab.splitGroupID { clearSingleMemberSplit(groupID) }
        updateTabOrder()
        if wasActive {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                activateTab(neighborID)
            }
        }
        // (3) Release cached documents, models, and view controllers only after hiding & switching.
        unloadCachedResources(for: tabID)
        forgetMarkdownView(for: tabID)
        registerPDFView(nil, for: tabID)
        persistTabsAndUI()

        if tabs.isEmpty, let group = activeGroup {
            coordinator.deleteGroup(id: group.id)
        }
        if tabs.isEmpty, isTemporaryWindow {
            coordinator.closeWindow(for: self)
        }
    }

    public func restoreClosedTab(
        _ snapshot: ClosedTabSnapshot,
        groupSnapshot: WorkspaceGroup? = nil,
        resolvedOriginalURL: URL? = nil,
        openedFromCacheURL: URL? = nil
    ) {
        leaveWorkspaceAutoOpen()

        let targetOriginalURL = (resolvedOriginalURL ?? snapshot.requiredFileURL).standardizedFileURL
        let fromCache = openedFromCacheURL != nil
        if fromCache {
            guard let openedFromCacheURL, FileManager.default.fileExists(atPath: openedFromCacheURL.path) else {
                showStatus("“\(snapshot.title)” no longer exists on disk")
                return
            }
        } else {
            guard FileManager.default.fileExists(atPath: targetOriginalURL.path) else {
                showStatus("“\(snapshot.title)” no longer exists on disk")
                return
            }
        }
        let tabPath = snapshot.tabPath(for: targetOriginalURL)

        if let groupSnapshot, activeGroup == nil {
            if let existingGroup = coordinator.groups.first(where: { $0.id == groupSnapshot.id }) {
                switchToGroup(existingGroup, isTemporary: isTemporaryWindow)
            } else {
                let recreated = coordinator.createGroup(
                    name: groupSnapshot.name,
                    workspaceID: groupSnapshot.workspaceID,
                    color: groupSnapshot.color,
                    filePaths: groupSnapshot.filePaths
                )
                switchToGroup(recreated, isTemporary: isTemporaryWindow)
            }
        }

        if activeGroup != nil, snapshot.kind.isFile {
            addFileToActiveGroup(targetOriginalURL)
        }

        if let existing = tabs.first(where: { $0.filePath == tabPath }) {
            selectTab(existing.id)
            showStatus("Reopened “\(existing.title)”")
            return
        }

        var insertAt = min(max(0, snapshot.orderIndex), tabs.count)
        if insertAt > 0, insertAt < tabs.count,
           let groupID = tabs[insertAt - 1].splitGroupID, tabs[insertAt].splitGroupID == groupID,
           let lastIndex = tabs.lastIndex(where: { $0.splitGroupID == groupID }) {
            insertAt = lastIndex + 1
        }
        let pinnedCount = tabs.prefix(while: \.isPinned).count
        insertAt = snapshot.isPinned ? min(insertAt, pinnedCount) : max(insertAt, pinnedCount)
        let restored = TabState(
            workspaceID: workspace.id,
            filePath: tabPath,
            title: snapshot.title,
            kind: snapshot.kind,
            pdfPageIndex: snapshot.pdfPageIndex,
            scrollOffsetY: snapshot.scrollOffsetY,
            zoomScale: snapshot.zoomScale,
            zoomMode: snapshot.zoomMode ?? .fitWidth,
            pdfLayout: snapshot.pdfLayout,
            markdownLayout: snapshot.markdownLayout,
            pdfDarkPages: snapshot.pdfDarkPages,
            isPinned: snapshot.isPinned,
            orderIndex: insertAt,
            isForeignFile: snapshot.isForeignFile,
            isOpenedFromMissingOriginalCache: fromCache,
            foreignCacheEntry: snapshot.foreignCacheEntry
        )
        tabs.insert(restored, at: insertAt)
        updateTabOrder()
        if let chapter = snapshot.epubChapterIndex, snapshot.kind == .epub {
            epubChapterIndices[restored.id] = chapter
        }
        activateTab(restored.id)
        persistTabsAndUI()
        if fromCache {
            showStatus("Reopened “\(restored.title)” — original file not found, opened from session cache")
        } else {
            showStatus("Reopened “\(restored.title)”")
        }
    }

    public func restoreMissingClosedTabs(_ snapshots: [ClosedTabSnapshot], activeIndex: Int?) {
        guard !snapshots.isEmpty else { return }
        var restoredTabsBySnapshotIndex: [Int: UUID] = [:]
        for (idx, snapshot) in snapshots.enumerated() {
            let file = snapshot.requiredFileURL.standardizedFileURL
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            let tabPath = snapshot.tabPath(for: file)
            if let existing = tabs.first(where: { $0.filePath == tabPath }) {
                restoredTabsBySnapshotIndex[idx] = existing.id
                continue
            }
            let tab = TabState(
                workspaceID: workspace.id,
                filePath: tabPath,
                title: snapshot.title,
                kind: snapshot.kind,
                pdfPageIndex: snapshot.pdfPageIndex,
                scrollOffsetY: snapshot.scrollOffsetY,
                zoomScale: snapshot.zoomScale,
                zoomMode: snapshot.zoomMode ?? .fitWidth,
                pdfLayout: snapshot.pdfLayout,
                markdownLayout: snapshot.markdownLayout,
                pdfDarkPages: snapshot.pdfDarkPages,
                isPinned: snapshot.isPinned,
                orderIndex: tabs.count
            )
            tabs.append(tab)
            if let chapter = snapshot.epubChapterIndex, snapshot.kind == .epub {
                epubChapterIndices[tab.id] = chapter
            }
            restoredTabsBySnapshotIndex[idx] = tab.id
        }
        movePinnedTabsFirst()
        if let activeIndex, let targetID = restoredTabsBySnapshotIndex[activeIndex] {
            activateTab(targetID)
        } else if uiState.activeTabID == nil, let first = tabs.first {
            activateTab(first.id)
        }
        persistTabsAndUI()
    }

    public func restoreClosedSessionTabs(_ snapshots: [ClosedTabSnapshot], activeIndex: Int?) {
        tabs.removeAll()
        epubChapterIndices.removeAll()
        markdownControllers.removeAll()
        var restoredActiveID: UUID?
        for (index, snapshot) in snapshots.enumerated() {
            let file = snapshot.requiredFileURL.standardizedFileURL
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            let tabPath = snapshot.tabPath(for: file)
            let tab = TabState(
                workspaceID: workspace.id,
                filePath: tabPath,
                title: snapshot.title,
                kind: snapshot.kind,
                pdfPageIndex: snapshot.pdfPageIndex,
                scrollOffsetY: snapshot.scrollOffsetY,
                zoomScale: snapshot.zoomScale,
                zoomMode: snapshot.zoomMode ?? .fitWidth,
                pdfLayout: snapshot.pdfLayout,
                markdownLayout: snapshot.markdownLayout,
                pdfDarkPages: snapshot.pdfDarkPages,
                isPinned: snapshot.isPinned,
                orderIndex: tabs.count,
                splitGroupID: snapshot.splitGroupID,
                splitWeight: snapshot.splitWeight
            )
            tabs.append(tab)
            if index == activeIndex { restoredActiveID = tab.id }
            if let chapter = snapshot.epubChapterIndex, snapshot.kind == .epub {
                epubChapterIndices[tab.id] = chapter
            }
        }
        restoreTabSelection()
        activateTab(restoredActiveID ?? uiState.activeTabID)
    }

    func restoreTabSelection() {
        lastActiveSplitGroupID = nil
        var groupCounts: [UUID: Int] = [:]
        for tab in tabs {
            if let id = tab.splitGroupID { groupCounts[id, default: 0] += 1 }
        }
        for index in tabs.indices {
            if let id = tabs[index].splitGroupID, groupCounts[id] == 1 {
                clearSplitMembership(at: index)
            }
        }
        let selected = tabs.first(where: { $0.id == uiState.activeTabID }) ?? tabs.first
        setActiveTab(selected?.id)
    }

    func updateTabOrder() {
        for index in tabs.indices {
            tabs[index].orderIndex = index
        }
    }

    public func recordRecentTab(_ tabID: UUID?) {
        var remaining = Set(tabs.map(\.id))
        var ordered: [UUID] = []
        ordered.reserveCapacity(tabs.count)
        if let tabID, remaining.remove(tabID) != nil { ordered.append(tabID) }
        for id in recentTabIDs where remaining.remove(id) != nil { ordered.append(id) }
        for tab in tabs where remaining.contains(tab.id) { ordered.append(tab.id) }
        if recentTabIDs != ordered { recentTabIDs = ordered }
    }

    public var orderedTabsForSwitcher: [TabState] {
        let byID = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        var ordered: [TabState] = []
        var seen: Set<UUID> = []
        for id in recentTabIDs {
            if let tab = byID[id], seen.insert(id).inserted {
                ordered.append(tab)
            }
        }
        for tab in tabs where seen.insert(tab.id).inserted {
            ordered.append(tab)
        }
        return ordered
    }

    public func stepTabSwitcher(backward: Bool) {
        let ordered = orderedTabsForSwitcher
        guard ordered.count >= 2 else { return }
        if !isTabSwitcherPresented {
            isTabSwitcherPresented = true
            let initialIdx = backward ? (ordered.count - 1) : 1
            tabSwitcherSelectedID = ordered[initialIdx].id
        } else {
            let currentIdx = ordered.firstIndex(where: { $0.id == tabSwitcherSelectedID }) ?? 0
            let nextIdx = (currentIdx + (backward ? -1 : 1) + ordered.count) % ordered.count
            tabSwitcherSelectedID = ordered[nextIdx].id
        }
    }

    public func commitTabSwitcherSelection() {
        guard isTabSwitcherPresented else { return }
        let targetID = tabSwitcherSelectedID
        isTabSwitcherPresented = false
        tabSwitcherSelectedID = nil
        if let targetID {
            selectTab(targetID)
        }
    }

    public func cancelTabSwitcher() {
        isTabSwitcherPresented = false
        tabSwitcherSelectedID = nil
    }

    /// W closes the highlighted tab and S opens it beside the current one, while ⌃ is still held.
    func handleTabSwitcherKey(_ event: NSEvent) -> Bool {
        guard isTabSwitcherPresented, !event.modifierFlags.contains(.command),
              let key = event.charactersIgnoringModifiers?.lowercased(), ["w", "s"].contains(key) else { return false }
        // Holding the key down must not close one tab after another.
        if !event.isARepeat { key == "w" ? closeTabSwitcherSelection() : splitTabSwitcherSelection() }
        return true
    }

    func closeTabSwitcherSelection() {
        let ordered = orderedTabsForSwitcher
        guard isTabSwitcherPresented, let selected = tabSwitcherSelectedID ?? ordered.first?.id,
              let index = ordered.firstIndex(where: { $0.id == selected }) else { return }
        requestCloseTab(selected)
        // A tab that could not be saved stays open and highlighted.
        guard !tabs.contains(where: { $0.id == selected }) else { return }
        let remaining = ordered.filter { $0.id != selected }
        if remaining.isEmpty { cancelTabSwitcher() } else { tabSwitcherSelectedID = remaining[min(index, remaining.count - 1)].id }
    }

    func splitTabSwitcherSelection() {
        guard isTabSwitcherPresented, let activeTab else { return }
        // On the tab that is already open, the one used before it joins in.
        let selected = tabSwitcherSelectedID.flatMap { $0 == activeTab.id ? nil : $0 }
            ?? orderedTabsForSwitcher.first { $0.id != activeTab.id }?.id
        cancelTabSwitcher()
        if let selected { splitTab(selected, beside: activeTab.id, after: true) }
    }

    private func setActiveTab(_ tabID: UUID?) {
        uiState.activeTabID = tabID
        uiState.focusedPaneID = tabID ?? workspace.id
        preferredLeadingPaneID = nil
        if let groupID = activeTab?.splitGroupID {
            lastActiveSplitGroupID = groupID
        }
        recordRecentTab(tabID)
        if let tabID,
           let tab = tabs.first(where: { $0.id == tabID }),
           isTemporaryWindow,
           activeGroup == nil,
           !tab.isUntitled {
            coordinator.recordRecentIndependentFile(at: tab.fileURL, kind: tab.kind)
        }
        if let tabID {
            ensureHistoryInitialized(for: tabID)
        }
    }

    func activateTab(_ tabID: UUID?) {
        if let previousID = activeTab?.id, previousID != tabID {
            flushPendingEPUBStateSaves(for: previousID)
            if activeFreeTextSession?.tabID == previousID { finishFreeTextEditing() }
            if isDocumentDirty(previousID) { saveAfterSwitchingAway(from: previousID) }
        }
        if activeTab?.id != tabID { findMatchIndex = 0 }
        setActiveTab(tabID)
        activePDFSelection = nil
        loadDocumentsForPanes()
        if let tabID { checkForExternalDocumentChange(tabID) }
    }

    // MARK: - Tab Pinning, Multi-Tab Close & Split Helpers

    func togglePinTab(_ tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let nextPinned = !tabs[idx].isPinned
        if nextPinned, let groupID = tabs[idx].splitGroupID {
            clearSplitMembership(at: idx)
            clearSingleMemberSplitIfNeeded(groupID)
        }
        tabs[idx].isPinned = nextPinned

        movePinnedTabsFirst()
        persistTabsAndUI()
    }

    /// Keeps the order within the pinned tabs and within the others.
    func movePinnedTabsFirst() {
        tabs = tabs.filter(\.isPinned) + tabs.filter { !$0.isPinned }
        updateTabOrder()
    }

    func canCloseOtherTabs(keeping tabID: UUID) -> Bool {
        tabs.contains { $0.id != tabID && !$0.isPinned }
    }

    func canCloseTabsToRight(of tabID: UUID) -> Bool {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return false }
        return tabs.dropFirst(idx + 1).contains { !$0.isPinned }
    }

    func closeOtherTabs(keeping tabID: UUID) {
        let targets = tabs.filter { $0.id != tabID && !$0.isPinned }.map(\.id)
        closeTabs(targets)
    }

    func closeTabsToRight(of tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let targets = tabs.dropFirst(idx + 1).filter { !$0.isPinned }.map(\.id)
        closeTabs(targets)
    }

    func closeAllTabs() {
        let targets = tabs.map(\.id)
        closeTabs(targets)
    }

    func closeAllTabsInSplitGroup(_ groupID: UUID) {
        let targets = splitTabs(in: groupID).map(\.id)
        closeTabs(targets)
    }

    func closeTabs(_ targetIDs: [UUID]) {
        guard !targetIDs.isEmpty else { return }
        let targetSet = Set(targetIDs)
        let targetTabs = tabs.filter { targetSet.contains($0.id) }
        let dirty = targetTabs.filter { pdfDirtyTabs.contains($0.id) || markdownDirtyTabs.contains($0.id) }
        if dirty.count == 1, targetTabs.count == 1, let single = dirty.first {
            requestCloseTab(single.id)
            return
        }
        if !dirty.isEmpty && !dirty.allSatisfy({ saveDocument($0.id) }) {
            return
        }
        // The tab on screen goes last. Closed earlier, it would open its neighbor only for that to close too.
        let activeID = uiState.activeTabID
        for id in targetIDs.filter({ $0 != activeID }) + targetIDs.filter({ $0 == activeID }) {
            pdfDirtyTabs.remove(id)
            markdownDirtyTabs.remove(id)
            closeTab(id)
        }
    }

    private func clearSingleMemberSplitIfNeeded(_ groupID: UUID) {
        let members = tabs.indices.filter { tabs[$0].splitGroupID == groupID }
        if members.count == 1 {
            clearSplitMembership(at: members[0])
        }
    }
}
