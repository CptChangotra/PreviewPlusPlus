import AppKit
import Foundation
import PreviewCore

extension WorkspaceSessionController {
    func canDragWindow(at point: CGPoint) -> Bool {
        guard !isWorkspaceSwitcherPresented, !isEntryPanelOpen, !isTabSwitcherPresented,
              !(isWorkspaceAutoOpenActive && tabs.isEmpty) else { return false }
        return TitleBarHitRegion.isEmptySpace(at: point, regions: titleBarRegionsBox.allRegions)
    }

    private func persistedUIState() -> WorkspaceUIState {
        var state = uiState
        state.focusedPaneID = state.activeTabID
        state.isFocusMode = isFocusMode
        return state
    }

    func scheduleWindowGeometrySave(for window: NSWindow) {
        guard !window.inLiveResize,
              !window.styleMask.contains(.fullScreen),
              !isFullScreen else { return }
        let frame = window.frame
        guard frame.width > 0, frame.height > 0 else { return }
        windowFrameSaveTask?.cancel()
        windowFrameSaveTask = Task { @MainActor [weak self, weak window] in
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            if let window, window.inLiveResize || window.styleMask.contains(.fullScreen) {
                return
            }
            self.commitWindowFrame(frame)
        }
    }

    func flushWindowGeometrySave(for window: NSWindow) {
        windowFrameSaveTask?.cancel()
        windowFrameSaveTask = nil
        guard !window.styleMask.contains(.fullScreen), !isFullScreen else { return }
        let frame = window.frame
        guard frame.width > 0, frame.height > 0 else { return }
        commitWindowFrame(frame)
    }

    private func commitWindowFrame(_ frame: CGRect) {
        uiState.windowFrame = frame
        try? coordinator.store.saveLastWindowFrame(frame)
        saveUIState()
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
