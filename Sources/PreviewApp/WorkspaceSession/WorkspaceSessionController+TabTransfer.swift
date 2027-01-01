import AppKit
import PreviewCore
import QuartzCore
import SwiftUI

/// The session a tab's undo steps act on. They reach it through this, so they follow a moved tab.
@MainActor
final class TabUndoOwner {
    weak var session: WorkspaceSessionController?

    init(session: WorkspaceSessionController) {
        self.session = session
    }
}

/// A PDF or EPUB tab's history, together with its owner.
final class TabUndoManager: UndoManager {
    let owner: TabUndoOwner

    @MainActor
    init(session: WorkspaceSessionController) {
        owner = TabUndoOwner(session: session)
        super.init()
    }
}

/// One tab on its way to another window: the tab and everything the session holds for it.
struct TabTransfer {
    var tab: TabState
    fileprivate let state: [@MainActor (WorkspaceSessionController) -> Void]
}

extension WorkspaceSessionController {
    /// Finishes a text box or image edit and records the reading place, before the tab is saved or moved.
    func commitPendingEdits(for tabID: UUID) {
        flushPendingEPUBStateSaves(for: tabID)
        if activeFreeTextSession?.tabID == tabID { finishFreeTextEditing() }
        if imageObjectController.activeSession?.tabID == tabID { commitImageObjectEditing(for: tabID) }
    }

    /// Removes a tab without closing it. Nothing is saved, discarded or added to the reopen history.
    func detachTab(_ tabID: UUID) -> TabTransfer? {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return nil }
        commitPendingEdits(for: tabID)
        let tab = tabs[index]
        let splitPartnerID = nearbySplitPartner(ofTabAt: index)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        hideDocumentViewsImmediately(for: tabID)
        // Its editor's views call back into this window. The history stays with the controller.
        markdownControllers[tabID]?.releaseViews()
        // Taken out before the unload below, which would delete an untitled note's pasted images.
        let state = takeTabState(tabID)

        let wasActive = uiState.activeTabID == tabID
        let neighborID: UUID? = wasActive ? splitPartnerID ?? {
            let remaining = tabs.filter { $0.id != tabID }
            return remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
        }() : nil
        tabs.remove(at: index)
        if let groupID = tab.splitGroupID { clearSingleMemberSplit(groupID) }
        updateTabOrder()
        if wasActive {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { activateTab(neighborID) }
        }
        unloadCachedResources(for: tabID)
        registerPDFView(nil, for: tabID)
        persistTabsAndUI()
        return TabTransfer(tab: tab, state: state)
    }

    /// Takes in a detached tab as the active one. It arrives unpinned and outside any split.
    func attachTab(_ transfer: TabTransfer, at requestedIndex: Int? = nil) {
        leaveWorkspaceAutoOpen()
        let old = transfer.tab
        let tab = TabState(
            id: old.id, workspaceID: workspace.id, filePath: old.filePath, title: old.title, kind: old.kind,
            pdfPageIndex: old.pdfPageIndex, scrollOffsetY: old.scrollOffsetY, zoomScale: old.zoomScale,
            zoomMode: old.zoomMode, pdfLayout: old.pdfLayout, markdownLayout: old.markdownLayout,
            pdfDarkPages: old.pdfDarkPages, isForeignFile: old.isForeignFile,
            isOpenedFromMissingOriginalCache: old.isOpenedFromMissingOriginalCache,
            foreignCacheEntry: old.foreignCacheEntry
        )
        for restore in transfer.state { restore(self) }
        pdfUndoManagers[tab.id]?.owner.session = self
        if let controller = markdownControllers[tab.id] { wireMarkdownController(controller, for: tab.id) }

        tabs.insert(tab, at: tabInsertionIndex(for: requestedIndex))
        updateTabOrder()
        if tab.fileURL.isFileURL { addFileToActiveGroup(tab.fileURL) }
        activateTab(tab.id)

        // Background work was cancelled with the old window. Start again what is still needed.
        if isDocumentDirty(tab.id) {
            scheduleAutosave(tab.id)
        } else if pdfDocuments[tab.id] != nil, cleanPDFSnapshots[tab.id] == nil {
            scheduleCleanPDFSnapshot(for: tab.id)
        }
        if let version = documentVersions[tab.id] {
            scheduleDigestIfNeeded(for: tab.id, url: tab.fileURL, version: version)
        }
        persistTabsAndUI()
        notifyUndoStateChanged()
    }

    /// After any pinned tabs, and never between two panes of a split.
    func tabInsertionIndex(for requested: Int?) -> Int {
        var index = min(max(requested ?? tabs.count, tabs.prefix(while: \.isPinned).count), tabs.count)
        while index > 0, index < tabs.count, let group = tabs[index].splitGroupID, tabs[index - 1].splitGroupID == group {
            index += 1
        }
        return index
    }

    private func takeTabState(_ tabID: UUID) -> [@MainActor (WorkspaceSessionController) -> Void] {
        [
            take(\.documentVersions, tabID), take(\.documentLoadErrors, tabID), take(\.documentSaveErrors, tabID),
            take(\.documentConflicts, tabID), take(\.tabHistories, tabID),
            take(\.pdfDirtyTabs, tabID), take(\.markdownDirtyTabs, tabID),
            take(\.pdfDocuments, tabID), take(\.pdfUndoManagers, tabID), take(\.cleanPDFSnapshots, tabID),
            take(\.pdfRedactions, tabID), take(\.newPDFTabIDs, tabID), take(\.pdfRevisions, tabID),
            take(\.pdfAnnotationRevisions, tabID), take(\.pdfZoomRevisions, tabID), take(\.pdfFitRevisions, tabID),
            take(\.pdfFitWidthRevisions, tabID), take(\.pdfFitHeightRevisions, tabID), take(\.pdfOCRRevisions, tabID),
            take(\.pdfFitMetricsByTab, tabID), take(\.selectedGalleryPageIDs, tabID), take(\.lastGalleryAnchorPageID, tabID),
            take(\.epubDocuments, tabID), take(\.epubChapterIndices, tabID), take(\.epubBookStates, tabID),
            take(\.epubLiveCFIs, tabID), take(\.epubLiveScrollOffsets, tabID), take(\.epubLiveScrollRatios, tabID),
            take(\.epubAnnotationsByTab, tabID), take(\.epubTabsOutsideChapters, tabID),
            take(\.markdownTexts, tabID), take(\.rtfDocuments, tabID), take(\.markdownControllers, tabID),
            take(\.remoteContentApprovedTabs, tabID), take(\.untitledMarkdownContentWidths, tabID),
            take(\.untitledAssetFolders, tabID), take(\.untitledPastedImages, tabID), take(\.imageRotations, tabID),
            take(\.imageRevisions, tabID)
        ]
    }

    /// Takes one tab's entry out of a per-tab collection and returns how to put it into another session.
    private func take<Value>(
        _ collection: ReferenceWritableKeyPath<WorkspaceSessionController, [UUID: Value]>, _ tabID: UUID
    ) -> @MainActor (WorkspaceSessionController) -> Void {
        guard let value = self[keyPath: collection].removeValue(forKey: tabID) else { return { _ in } }
        return { $0[keyPath: collection][tabID] = value }
    }

    private func take(
        _ collection: ReferenceWritableKeyPath<WorkspaceSessionController, Set<UUID>>, _ tabID: UUID
    ) -> @MainActor (WorkspaceSessionController) -> Void {
        guard self[keyPath: collection].remove(tabID) != nil else { return { _ in } }
        return { $0[keyPath: collection].insert(tabID) }
    }
}
