import AppKit
import PreviewCore

extension WorkspaceSessionController {
    public var resolvedSplitLayout: SplitPaneLayoutResult {
        resolveSplitLayout(availableWidth: availableCanvasWidth)
    }

    func resolveSplitLayout(availableWidth: CGFloat) -> SplitPaneLayoutResult {
        layoutCalculator.resolveLayout(
            panes: panes,
            focusedPaneID: uiState.focusedPaneID,
            availableWidth: max(0, availableWidth),
            minimumPaneWidth: minimumPaneWidth,
            preferredLeadingPaneID: preferredLeadingPaneID
        )
    }

    public var maxVisiblePaneCount: Int {
        layoutCalculator.maxVisiblePanes(
            for: availableCanvasWidth,
            minimumPaneWidth: minimumPaneWidth
        )
    }

    public var canSplitFocusedPane: Bool {
        panes.count < maxVisiblePaneCount && nextStandaloneTab != nil
    }

    private var nextStandaloneTab: TabState? {
        guard let activeTabIndex else { return nil }
        return tabs.dropFirst(activeTabIndex + 1).first(where: { $0.splitGroupID == nil })
            ?? tabs.prefix(activeTabIndex).last(where: { $0.splitGroupID == nil })
    }

    public var targetSplitGroupID: UUID? {
        if let groupID = activeTab?.splitGroupID { return groupID }
        if let groupID = lastActiveSplitGroupID, tabs.contains(where: { $0.splitGroupID == groupID }) {
            return groupID
        }
        return tabs.compactMap(\.splitGroupID).first
    }

    public func splitTabs(in groupID: UUID) -> [TabState] {
        tabs.filter { $0.splitGroupID == groupID }
    }

    public func focusPane(_ paneID: UUID) {
        isSidebarInteractionActive = false
        if isSidebarFocused { isSidebarFocused = false }
        guard uiState.focusedPaneID != paneID, panes.contains(where: { $0.tabID == paneID }) else { return }
        let visiblePanes = resolvedSplitLayout.visiblePanes
        activateTab(paneID)
        if visiblePanes.contains(where: { $0.id == paneID }) {
            preferredLeadingPaneID = visiblePanes.first?.id
        }
        saveUIState()
    }

    public func splitFocusedPane(withTabID targetTabID: UUID? = nil) {
        guard let targetID = targetTabID ?? nextStandaloneTab?.id,
              let target = tabs.first(where: { $0.id == targetID }),
              let activeTab, target.id != activeTab.id else { return }

        if target.splitGroupID != nil {
            selectTab(target.id)
        } else if let groupID = activeTab.splitGroupID {
            addTabToSplitGroup(target.id, groupID: groupID)
        } else {
            guard maxVisiblePaneCount >= 2 else {
                showSplitCapacityStatus()
                return
            }
            guard let activeTabIndex else { return }
            let groupID = UUID()
            tabs[activeTabIndex].splitGroupID = groupID
            addTabToSplitGroup(target.id, groupID: groupID)
        }
    }

    public func addTabToSplitGroup(_ tabID: UUID, groupID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID && $0.splitGroupID == nil }) else { return }
        let members = splitTabs(in: groupID)
        guard !members.isEmpty else { return }
        guard members.count < maxVisiblePaneCount else {
            showSplitCapacityStatus()
            return
        }

        var tab = tabs.remove(at: index)
        tab.splitGroupID = groupID
        tab.splitWeight = members.reduce(0) { $0 + ($1.splitWeight ?? 1) } / Double(members.count)
        if let lastIndex = tabs.lastIndex(where: { $0.splitGroupID == groupID }) {
            tabs.insert(tab, at: lastIndex + 1)
        }
        unpinSplit(groupID)
        activateTab(tab.id)
        persistTabsAndUI()
    }

    /// A split is never pinned. Pinned tabs keep to the front of the strip.
    private func unpinSplit(_ groupID: UUID) {
        for index in tabs.indices where tabs[index].splitGroupID == groupID { tabs[index].isPinned = false }
        movePinnedTabsFirst()
    }

    /// Puts a tab in its own pane to the left or right of another one, starting a split if there is none.
    @discardableResult
    func splitTab(_ tabID: UUID, beside paneID: UUID, after: Bool) -> Bool {
        guard tabID != paneID,
              let source = tabs.first(where: { $0.id == tabID }),
              let pane = tabs.first(where: { $0.id == paneID }) else { return false }
        if let groupID = pane.splitGroupID, source.splitGroupID == groupID {
            reorderTab(tabID, relativeTo: paneID, after: after, persist: false)
        } else {
            let paneCount = pane.splitGroupID.map { splitTabs(in: $0).count } ?? 1
            guard paneCount < maxVisiblePaneCount else {
                showSplitCapacityStatus()
                return false
            }
            let groupID = pane.splitGroupID ?? UUID()
            let weight = splitTabs(in: groupID).reduce(0) { $0 + ($1.splitWeight ?? 1) } / Double(max(1, splitTabs(in: groupID).count))
            guard let sourceIndex = tabs.firstIndex(where: { $0.id == tabID }) else { return false }
            let formerGroupID = source.splitGroupID
            var moved = tabs.remove(at: sourceIndex)
            if let formerGroupID { clearSingleMemberSplit(formerGroupID) }
            moved.splitGroupID = groupID
            moved.splitWeight = pane.splitGroupID == nil ? nil : weight
            guard let paneIndex = tabs.firstIndex(where: { $0.id == paneID }) else { return false }
            tabs[paneIndex].splitGroupID = groupID
            tabs.insert(moved, at: after ? paneIndex + 1 : paneIndex)
            unpinSplit(groupID)
        }
        activateTab(tabID)
        persistTabsAndUI()
        return true
    }

    public func swapSplitPaneTab(atPaneIndex index: Int, withTabID newTabID: UUID) {
        guard let groupID = targetSplitGroupID,
              let newIndex = tabs.firstIndex(where: { $0.id == newTabID && $0.splitGroupID == nil }) else { return }
        let memberIndices = tabs.indices.filter { tabs[$0].splitGroupID == groupID }
        guard memberIndices.indices.contains(index) else { return }
        let oldIndex = memberIndices[index]
        tabs[newIndex].splitGroupID = groupID
        tabs[newIndex].splitWeight = tabs[oldIndex].splitWeight
        clearSplitMembership(at: oldIndex)
        tabs.swapAt(oldIndex, newIndex)
        unpinSplit(groupID)
        activateTab(newTabID)
        persistTabsAndUI()
    }

    public func swapOuterSplitPanes(in groupID: UUID) {
        guard let left = tabs.firstIndex(where: { $0.splitGroupID == groupID }),
              let right = tabs.lastIndex(where: { $0.splitGroupID == groupID }),
              left != right else { return }
        let leftWeight = tabs[left].splitWeight
        let rightWeight = tabs[right].splitWeight
        tabs.swapAt(left, right)
        tabs[left].splitWeight = leftWeight
        tabs[right].splitWeight = rightWeight
        updateTabOrder()
        persistTabsAndUI()
    }

    public func breakSplitGroup(_ groupID: UUID) {
        for index in tabs.indices where tabs[index].splitGroupID == groupID {
            clearSplitMembership(at: index)
        }
        persistTabsAndUI()
    }

    public func closeSplitPane(_ paneID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == paneID }),
              let groupID = tabs[index].splitGroupID else { return }
        let nextTabID = nearbySplitPartner(ofTabAt: index)
        var detachedTab = tabs.remove(at: index)
        detachedTab.splitGroupID = nil
        detachedTab.splitWeight = nil
        if let lastIndex = tabs.lastIndex(where: { $0.splitGroupID == groupID }) {
            tabs.insert(detachedTab, at: lastIndex + 1)
        } else {
            tabs.insert(detachedTab, at: index)
        }
        clearSingleMemberSplit(groupID)
        updateTabOrder()
        if uiState.activeTabID == paneID { activateTab(nextTabID ?? paneID) }
        persistTabsAndUI()
    }

    func nearbySplitPartner(ofTabAt index: Int) -> UUID? {
        guard let groupID = tabs[index].splitGroupID else { return nil }
        return tabs.dropFirst(index + 1).first(where: { $0.splitGroupID == groupID })?.id
            ?? tabs.prefix(index).last(where: { $0.splitGroupID == groupID })?.id
    }

    func clearSplitMembership(at index: Int) {
        tabs[index].splitGroupID = nil
        tabs[index].splitWeight = nil
    }

    func clearSingleMemberSplit(_ groupID: UUID) {
        let members = tabs.indices.filter { tabs[$0].splitGroupID == groupID }
        if members.count == 1 { clearSplitMembership(at: members[0]) }
    }

    private func showSplitCapacityStatus() {
        showStatus("No room for another pane. Widen the window or hide a side pane.")
    }

    public func openFileInSplitPane(_ url: URL) {
        let standardized = url.standardizedFileURL
        let kind = DocumentKind.detect(for: standardized)
        guard kind != .unsupported, kind != .graph else {
            showStatus("Unsupported file type: \(standardized.lastPathComponent)")
            return
        }

        if activeGroup != nil {
            addFileToActiveGroup(standardized)
        }

        let tab: TabState
        if let existing = tabs.first(where: { $0.filePath == standardized.path }) {
            tab = existing
        } else {
            let created = TabState(
                workspaceID: workspace.id,
                filePath: standardized.path,
                title: standardized.lastPathComponent,
                kind: kind,
                orderIndex: tabs.count
            )
            tabs.append(created)
            if created.kind == .pdf { newPDFTabIDs.insert(created.id) }
            tab = created
        }

        if tab.splitGroupID != nil || activeTab == nil || activeTab?.id == tab.id {
            activateTab(tab.id)
            persistTabsAndUI()
        } else if panes.count < maxVisiblePaneCount {
            splitFocusedPane(withTabID: tab.id)
        } else {
            activateTab(tab.id)
            persistTabsAndUI()
            showSplitCapacityStatus()
        }
    }

    /// `start` is the layout before the drag when `deltaX` is the whole distance, so a divider that has
    /// reached a pane's smallest width still follows the pointer back.
    public func updatePaneWeightsAfterDrag(
        leftIndex: Int, deltaX: CGFloat, from start: [ResolvedSplitPane]? = nil, commit: Bool = true
    ) {
        let visiblePanes = start ?? resolvedSplitLayout.visiblePanes
        let updated = layoutCalculator.updatedWeightsAfterDrag(
            visiblePanes: visiblePanes,
            leftIndex: leftIndex,
            deltaX: deltaX,
            minimumPaneWidth: minimumPaneWidth
        )
        guard !updated.isEmpty else { return }
        let visibleWeight = visiblePanes.reduce(0) { $0 + $1.pane.weight }
        for index in tabs.indices {
            if let weight = updated[tabs[index].id] {
                tabs[index].splitWeight = weight * visibleWeight
            }
        }
        if commit {
            persistTabsAndUI()
        }
    }

    public func commitSplitPaneDrag() {
        persistTabsAndUI()
    }

    public var panes: [SplitPaneState] {
        let selectedTabs: [TabState]
        if let groupID = activeTab?.splitGroupID {
            selectedTabs = splitTabs(in: groupID)
        } else if let activeTab {
            selectedTabs = [activeTab]
        } else {
            return [SplitPaneState(id: workspace.id, workspaceID: workspace.id)]
        }
        return selectedTabs.enumerated().map { index, tab in
            SplitPaneState(
                id: tab.id, workspaceID: workspace.id, tabID: tab.id,
                weight: tab.splitWeight ?? 1, orderIndex: index
            )
        }
    }

    func equalizeSplitPaneSizes(in groupID: UUID) {
        var changed = false
        for index in tabs.indices where tabs[index].splitGroupID == groupID {
            if tabs[index].splitWeight != 1.0 {
                tabs[index].splitWeight = 1.0
                changed = true
            }
        }
        if changed {
            persistTabsAndUI()
        }
    }
}
