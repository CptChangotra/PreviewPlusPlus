import Foundation
import PreviewCore

extension WorkspaceSessionController {
    func canDragWindow(at point: CGPoint) -> Bool {
        guard !isWorkspaceSwitcherPresented, !isQuickOpenPresented, !isTabSwitcherPresented,
              !(isWorkspaceAutoOpenActive && tabs.isEmpty) else { return false }
        return TitleBarHitRegion.isEmptySpace(at: point, regions: titleBarHitRegions)
    }

    private func persistedUIState() -> WorkspaceUIState {
        var state = uiState
        state.focusedPaneID = state.activeTabID
        return state
    }

    func persistTabsAndUI() {
        guard !isTemporaryWindow else { return }
        var persistedTabs = tabs
        let groups = Dictionary(grouping: persistedTabs.compactMap(\.splitGroupID)) { $0 }
        for index in persistedTabs.indices {
            if let groupID = persistedTabs[index].splitGroupID, groups[groupID]?.count == 1 {
                persistedTabs[index].splitGroupID = nil
                persistedTabs[index].splitWeight = nil
            }
        }
        let state = persistedUIState()
        do {
            if let group = activeGroup {
                guard coordinator.groups.contains(where: { $0.id == group.id }) else { return }
                try coordinator.store.saveGroupTabs(persistedTabs, for: group.id, uiState: state)
            } else {
                guard coordinator.isPersistedWorkspace(workspace.id) else { return }
                try coordinator.store.saveTabs(persistedTabs, for: workspace.id, uiState: state)
            }
        } catch {
            showStatus("Couldn’t save open tabs: \(error.localizedDescription)")
        }
    }

    func saveUIState() {
        guard !isTemporaryWindow else { return }
        let state = persistedUIState()
        if let group = activeGroup {
            guard coordinator.groups.contains(where: { $0.id == group.id }) else { return }
            try? coordinator.store.saveGroupUIState(state, for: group.id)
        } else {
            guard coordinator.isPersistedWorkspace(workspace.id) else { return }
            try? coordinator.store.saveUIState(state)
        }
    }

    public var headerTitle: String {
        if let group = activeGroup {
            return group.headerTitle(parentWorkspaceName: workspace.name)
        }
        return workspace.name
    }

    public var headerColor: WorkspaceColor {
        activeGroup?.color ?? workspace.color
    }
}
