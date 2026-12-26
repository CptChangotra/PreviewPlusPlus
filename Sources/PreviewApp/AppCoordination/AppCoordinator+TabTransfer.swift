import AppKit
import PreviewCore

enum TabMoveDestination {
    /// `index` is the position in the destination's tabs. Nil means last.
    case window(WorkspaceSessionController, index: Int? = nil)
    /// A new Solo window, under this screen point if there is one.
    case newWindow(at: NSPoint? = nil)
}

extension AppCoordinator {
    /// The only way a tab changes windows. Everything that can fail is checked before the tab leaves.
    @discardableResult
    func moveTab(_ tabID: UUID, from source: WorkspaceSessionController, to destination: TabMoveDestination) -> Bool {
        guard let tab = source.tabs.first(where: { $0.id == tabID }), tab.kind != .graph else { return false }
        switch destination {
        case .window(let target, let index):
            guard target !== source, window(forSession: target)?.attachedSheet == nil else { return false }
            if let existing = target.tabs.first(where: { isSameFile($0, tab) }) {
                guard handOver(tab, from: source, to: existing, in: target) else { return false }
            } else {
                guard transfer(tab, from: source, to: target, at: index) else { return false }
            }
            bringWindowToFront(windowKey(for: target))
        case .newWindow(let point):
            // A Solo window's only tab is already in a window of its own.
            guard !(source.isTemporaryWindow && source.tabs.count == 1) else { return false }
            let previousFocus = focusedSession
            let id = createTemporaryWindowID()
            guard transfer(tab, from: source, to: session(for: id), at: nil) else {
                sessions.removeValue(forKey: id)
                focusedSession = previousFocus
                return false
            }
            if let point { pendingWindowFrames[id] = frame(forNewWindowAt: point, like: window(forSession: source)) }
            requestOpenWindow(id)
        }
        // A Solo window still listing a file it couldn't open isn't empty. Closing it would also
        // add a reopen entry, and a move is not a close.
        if source.tabs.isEmpty, source.isTemporaryWindow, source.externalFilePaths.isEmpty { closeWindow(for: source) }
        return true
    }

    /// The other open windows, oldest first, for the Move to Window menu.
    func otherWindowSessions(than session: WorkspaceSessionController) -> [WorkspaceSessionController] {
        sessions.values
            .filter { $0 !== session && window(forSession: $0) != nil }
            .sorted { $0.createdAt < $1.createdAt }
    }

    private func isSameFile(_ first: TabState, _ second: TabState) -> Bool {
        !first.isUntitled && !second.isUntitled && second.kind != .graph
            && first.fileURL.standardizedFileURL.path == second.fileURL.standardizedFileURL.path
    }

    /// The file is already open there: save this copy, drop it, and show the other one.
    private func handOver(
        _ tab: TabState, from source: WorkspaceSessionController,
        to existing: TabState, in target: WorkspaceSessionController
    ) -> Bool {
        source.commitPendingEdits(for: tab.id)
        target.commitPendingEdits(for: existing.id)
        guard !target.isDocumentDirty(existing.id) else {
            source.showStatus("“\(existing.title)” has unsaved changes in the other window.")
            return false
        }
        if source.isDocumentDirty(tab.id), !source.saveDocument(tab.id) { return false }
        guard source.detachTab(tab.id) != nil else { return false }
        target.selectTab(existing.id)
        target.checkForExternalDocumentChange(existing.id)
        return true
    }

    private func transfer(
        _ tab: TabState, from source: WorkspaceSessionController,
        to target: WorkspaceSessionController, at index: Int?
    ) -> Bool {
        // A foreign PDF's backup belongs to the window that made it, which may be about to close.
        // Copied, not moved: the source's reopen history can still point at its own.
        var cacheEntry = tab.foreignCacheEntry
        if let entry = tab.foreignCacheEntry {
            let copy = foreignFileCache.copy(
                entry, toSession: windowKey(for: target), ignoringCap: tab.isOpenedFromMissingOriginalCache
            )
            if copy == nil, tab.isOpenedFromMissingOriginalCache {
                source.showStatus("“\(tab.title)” could not be moved: its only copy could not be duplicated.")
                return false
            }
            cacheEntry = copy
        }
        // The source saves first: a tab's row can only exist once in the database.
        guard var moving = source.detachTab(tab.id) else { return false }
        moving.tab.foreignCacheEntry = cacheEntry
        target.attachTab(moving, at: index)
        return true
    }

    private func frame(forNewWindowAt point: NSPoint, like window: NSWindow?) -> CGRect {
        let size = window?.frame.size ?? WindowPlacementCalculator.defaultPreferredSize
        // The new strip's first tab lands under the pointer.
        let candidate = CGRect(x: point.x - 140, y: point.y + 22 - size.height, width: size.width, height: size.height)
        let screens = NSScreen.screens
        let ordered = screens.filter { $0.frame.contains(point) } + screens.filter { !$0.frame.contains(point) }
        return WindowPlacementCalculator.clampedFrame(candidate, visibleScreens: ordered.map(\.visibleFrame))
    }
}
