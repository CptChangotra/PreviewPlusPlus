import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

extension AppCoordinator {
    public var canRestoreClosedEntry: Bool {
        !closedRestoreHistory.isEmpty
    }

    public var restoreClosedMenuTitle: String {
        switch closedRestoreHistory.last {
        case .session:
            return "Reopen Closed Window"
        case .tab, .none:
            return "Reopen Closed Tab"
        }
    }

    public func recordClosedTab(
        _ tab: TabState,
        epubChapterIndex: Int?,
        in session: WorkspaceSessionController,
        atIndex index: Int
    ) {
        let sessionKey = windowKey(for: session)
        let snapshot = ClosedTabSnapshot(
            filePath: tab.filePath,
            title: tab.title,
            kind: tab.kind,
            pdfPageIndex: tab.pdfPageIndex,
            scrollOffsetY: tab.scrollOffsetY,
            zoomScale: tab.zoomScale,
            zoomMode: tab.zoomMode,
            pdfLayout: tab.pdfLayout,
            markdownLayout: tab.markdownLayout,
            pdfDarkPages: tab.pdfDarkPages,
            epubChapterIndex: epubChapterIndex,
            orderIndex: index,
            isPinned: tab.isPinned,
            isForeignFile: tab.isForeignFile,
            foreignCacheEntry: tab.foreignCacheEntry
        )
        pushClosedRestoreEntry(
            .tab(
                sessionID: sessionKey,
                workspaceID: session.workspace.id,
                isTemporaryWindow: session.isTemporaryWindow,
                group: session.activeGroup,
                tab: snapshot
            )
        )
    }

    public func recordOpenTemporarySessionsBeforeQuit() {
        var orderedKeys: [UUID] = []
        for window in NSApp.orderedWindows.reversed() {
            if let pair = openWindowsBySessionID.first(where: { $0.value.window === window }) {
                orderedKeys.append(pair.key)
            }
        }
        for key in openWindowsBySessionID.keys where !orderedKeys.contains(key) {
            orderedKeys.append(key)
        }

        for sessionID in orderedKeys {
            guard let session = sessions[sessionID],
                  session.isTemporaryWindow,
                  let snapshot = makeClosedSessionSnapshot(for: session, sessionID: sessionID) else {
                continue
            }
            pushClosedRestoreEntry(.session(snapshot))
        }
    }

    @discardableResult
    public func restoreLastClosed(preferringSession preferredSession: WorkspaceSessionController? = nil) -> Bool {
        while let entry = popClosedRestoreEntry() {
            switch entry {
            case .tab(let sessionID, let workspaceID, let isTemporaryWindow, let group, let tabSnapshot):
                var resolvedURL = tabSnapshot.requiredFileURL
                var openedFromCacheURL: URL? = nil
                if tabSnapshot.isForeignFile {
                    switch foreignFileCache.resolveForRestore(entry: tabSnapshot.foreignCacheEntry, fallbackPath: tabSnapshot.filePath) {
                    case .original(let url):
                        resolvedURL = url
                    case .cache(let cacheURL, _):
                        openedFromCacheURL = cacheURL
                    case .unavailable:
                        continue
                    }
                } else {
                    guard FileManager.default.fileExists(atPath: tabSnapshot.requiredFileURL.path) else {
                        continue
                    }
                }
                let targetSession: WorkspaceSessionController
                let targetKey: UUID
                if let openTarget = sessions[sessionID],
                   (openWindowsBySessionID[sessionID]?.window != nil || preferredSession == nil) {
                    targetSession = openTarget
                    targetKey = sessionID
                } else if let preferredSession {
                    targetSession = preferredSession
                    targetKey = windowKey(for: preferredSession)
                } else if !isTemporaryWindow, resolveWorkspace(id: workspaceID) != nil {
                    let winID = createStartupWindowID(startWorkspaceCountdown: false)
                    let wsSession = session(for: winID)
                    if let ws = resolveWorkspace(id: workspaceID) {
                        wsSession.switchWorkspace(to: ws)
                    }
                    targetSession = wsSession
                    targetKey = winID
                    requestOpenWindow(winID)
                } else {
                    let tempID = createTemporaryWindowID()
                    targetSession = session(for: tempID)
                    targetKey = tempID
                    requestOpenWindow(tempID)
                }

                targetSession.restoreClosedTab(
                    tabSnapshot,
                    groupSnapshot: group,
                    resolvedOriginalURL: openedFromCacheURL == nil ? resolvedURL : nil,
                    openedFromCacheURL: openedFromCacheURL
                )
                focusedSession = targetSession
                bringWindowToFront(targetKey)
                return true

            case .session(let snapshot):
                let existingFiles = snapshot.tabs.filter { FileManager.default.fileExists(atPath: $0.requiredFileURL.path) }
                let hasFolder = snapshot.workspace.rootURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                let isSavedWorkspace = !snapshot.isTemporaryWindow && resolveWorkspace(id: snapshot.workspace.id) != nil
                guard !existingFiles.isEmpty || hasFolder || isSavedWorkspace else {
                    continue
                }

                if isSavedWorkspace, let savedWS = resolveWorkspace(id: snapshot.workspace.id) {
                    if let existingPair = sessions.first(where: { key, candidate in
                        !candidate.isTemporaryWindow
                            && candidate.workspace.id == savedWS.id
                            && openWindowsBySessionID[key]?.window != nil
                    }) {
                        if let activeGroup = snapshot.activeGroup {
                            existingPair.value.switchToGroup(activeGroup)
                        } else if existingPair.value.activeGroup != nil {
                            existingPair.value.exitGroup()
                        }
                        existingPair.value.restoreMissingClosedTabs(existingFiles, activeIndex: snapshot.activeTabIndex)
                        focusedSession = existingPair.value
                        bringWindowToFront(existingPair.key)
                        existingPair.value.showStatus("Restored “\(savedWS.name)”")
                        return true
                    }

                    let winID = createStartupWindowID(startWorkspaceCountdown: false)
                    let restoredSession = session(for: winID)
                    if let activeGroup = snapshot.activeGroup {
                        restoredSession.switchToGroup(activeGroup)
                    } else {
                        restoredSession.switchWorkspace(to: savedWS)
                    }
                    restoredSession.restoreMissingClosedTabs(existingFiles, activeIndex: snapshot.activeTabIndex)
                    focusedSession = restoredSession
                    pendingFrontWindowID = winID
                    requestOpenWindow(winID)
                    restoredSession.showStatus("Restored “\(savedWS.name)”")
                    return true
                }

                let restoredID = UUID()
                let restoredSession = WorkspaceSessionController(
                    workspace: Workspace(
                        id: restoredID,
                        name: snapshot.workspace.name,
                        rootPath: snapshot.workspace.rootPath,
                        color: snapshot.workspace.color,
                        sortOrder: workspaces.count
                    ),
                    coordinator: self,
                    isTemporaryWindow: true
                )
                restoredSession.externalFilePaths = snapshot.externalFilePaths.filter {
                    FileManager.default.fileExists(atPath: $0)
                }
                if let activeGroup = snapshot.activeGroup {
                    restoredSession.switchToGroup(activeGroup, isTemporary: true)
                }
                restoredSession.uiState.isLeftSidebarVisible = snapshot.isLeftSidebarVisible
                restoredSession.uiState.isRightInspectorVisible = snapshot.isRightInspectorVisible
                restoredSession.restoreClosedSessionTabs(snapshot.tabs, activeIndex: snapshot.activeTabIndex)
                sessions[restoredID] = restoredSession
                focusedSession = restoredSession
                pendingFrontWindowID = restoredID
                requestOpenWindow(restoredID)
                restoredSession.showStatus("Restored window “\(restoredSession.headerTitle)”")
                return true
            }
        }
        preferredSession?.showStatus("No recently closed tabs or windows to restore")
        return false
    }

    func makeClosedSessionSnapshot(
        for session: WorkspaceSessionController,
        sessionID: UUID
    ) -> ClosedSessionSnapshot? {
        let hasContent = !session.tabs.isEmpty
            || session.workspace.rootPath != nil
            || session.activeGroup != nil
            || !session.externalFilePaths.isEmpty
        guard hasContent else { return nil }

        let tabSnapshots = session.tabs.enumerated().map { idx, tab in
            ClosedTabSnapshot(
                filePath: tab.filePath,
                title: tab.title,
                kind: tab.kind,
                pdfPageIndex: tab.pdfPageIndex,
                scrollOffsetY: tab.scrollOffsetY,
                zoomScale: tab.zoomScale,
                zoomMode: tab.zoomMode,
                pdfLayout: tab.pdfLayout,
                markdownLayout: tab.markdownLayout,
                pdfDarkPages: tab.pdfDarkPages,
                epubChapterIndex: session.epubChapterIndices[tab.id],
                orderIndex: idx,
                isPinned: tab.isPinned,
                splitGroupID: tab.splitGroupID,
                splitWeight: tab.splitWeight
            )
        }
        let activeIdx = session.uiState.activeTabID.flatMap { activeID in
            session.tabs.firstIndex(where: { $0.id == activeID })
        }
        return ClosedSessionSnapshot(
            sessionID: sessionID,
            workspace: session.workspace,
            activeGroup: session.activeGroup,
            isTemporaryWindow: session.isTemporaryWindow,
            tabs: tabSnapshots,
            activeTabIndex: activeIdx,
            externalFilePaths: session.externalFilePaths,
            isLeftSidebarVisible: session.uiState.isLeftSidebarVisible,
            isRightInspectorVisible: session.uiState.isRightInspectorVisible
        )
    }

    func pushClosedRestoreEntry(_ entry: ClosedRestoreEntry) {
        closedRestoreHistory.append(entry)
        if closedRestoreHistory.count > 40 {
            closedRestoreHistory.removeFirst(closedRestoreHistory.count - 40)
        }
        try? store.saveClosedRestoreHistory(closedRestoreHistory)
    }

    private func popClosedRestoreEntry() -> ClosedRestoreEntry? {
        guard !closedRestoreHistory.isEmpty else { return nil }
        let entry = closedRestoreHistory.removeLast()
        try? store.saveClosedRestoreHistory(closedRestoreHistory)
        return entry
    }
}
