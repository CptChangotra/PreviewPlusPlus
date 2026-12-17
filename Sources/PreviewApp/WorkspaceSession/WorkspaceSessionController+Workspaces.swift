import AppKit
import PreviewCore

extension WorkspaceSessionController {
    public var workspaceFileNames: [String] {
        guard let root = workspace.rootURL else { return [] }
        return coordinator.fileSystem.listSupportedFiles(at: root).map { $0.lastPathComponent }
    }

    public func switchWorkspace(to newWorkspace: Workspace) {
        guard flushAutosaves() else { return }
        flushPendingEPUBStateSaves()
        cancelWorkspaceAutoOpen()
        persistTabsAndUI()
        self.isTemporaryWindow = false
        self.activeGroup = nil
        self.sidebarSpace = coordinator.appSettings.defaultWorkspaceSidebarSpace
        self.workspace = newWorkspace
        coordinator.markWorkspaceActive(newWorkspace.id)
        coordinator.markGroupActive(nil)

        reloadStateFromCurrentContext()
    }

    public func switchToGroup(_ group: WorkspaceGroup, isTemporary: Bool = false) {
        guard flushAutosaves() else { return }
        flushPendingEPUBStateSaves()
        cancelWorkspaceAutoOpen()
        persistTabsAndUI()
        self.isTemporaryWindow = isTemporary
        self.sidebarSpace = isTemporary
            ? coordinator.appSettings.defaultIndependentSidebarSpace
            : coordinator.appSettings.defaultWorkspaceSidebarSpace
        if let parentID = group.workspaceID,
           let parentWS = coordinator.workspaces.first(where: { $0.id == parentID }) {
            self.workspace = parentWS
            if !isTemporary {
                coordinator.markWorkspaceActive(parentWS.id)
            }
        }
        self.activeGroup = group
        if !isTemporary {
            coordinator.markGroupActive(group.id)
        }
        reloadStateFromCurrentContext()
    }

    func didAssignActiveGroup(_ group: WorkspaceGroup, to workspace: Workspace) {
        self.activeGroup = group
        self.workspace = workspace
        expandedFolderPaths = (try? coordinator.store.fetchExpandedFolders(for: workspace.id)) ?? []
        externalFilePaths = (try? coordinator.store.fetchExternalFilePaths(for: workspace.id)) ?? []
        scopedSearchFolderURL = nil
        refreshFileTree()
        updateFileWatcher()
        if !isTemporaryWindow, coordinator.activeSession === self {
            coordinator.markWorkspaceActive(workspace.id)
        }
    }

    public func exitGroup() {
        guard activeGroup != nil, flushAutosaves() else { return }
        persistTabsAndUI()
        self.activeGroup = nil
        coordinator.markGroupActive(nil)
        reloadStateFromCurrentContext()
    }

    public func addFileToActiveGroup(_ url: URL) {
        guard var group = activeGroup else { return }
        let path = url.standardizedFileURL.path
        guard !group.filePaths.contains(path) else { return }
        group.filePaths.append(path)
        coordinator.updateGroup(group)
        self.activeGroup = group
        refreshFileTree()
    }

    public func removeFileFromActiveGroup(_ url: URL) {
        guard var group = activeGroup else { return }
        let path = url.standardizedFileURL.path
        group.filePaths.removeAll { $0 == path }
        coordinator.updateGroup(group)
        self.activeGroup = group
        refreshFileTree()
    }

    public func addFile(_ url: URL, toGroup group: WorkspaceGroup) {
        var updated = group
        let path = url.standardizedFileURL.path
        if !updated.filePaths.contains(path) {
            updated.filePaths.append(path)
            coordinator.updateGroup(updated)
            showStatus("Added \(url.lastPathComponent) to \(group.name)")
        }
    }

    private func reloadStateFromCurrentContext() {
        let settings = coordinator.appSettings
        if let group = activeGroup {
            self.uiState = (try? coordinator.store.fetchGroupUIState(
                for: group.id,
                defaultLeftSidebarVisible: settings.defaultShowLeftSidebar,
                defaultRightInspectorVisible: settings.defaultShowRightInspector
            )) ?? WorkspaceUIState(
                workspaceID: group.id,
                isLeftSidebarVisible: settings.defaultShowLeftSidebar,
                isRightInspectorVisible: settings.defaultShowRightInspector
            )
            self.tabs = (try? coordinator.store.fetchGroupTabs(for: group.id)) ?? []
            self.tagsByPath = (try? coordinator.store.fetchGroupTags(for: group.id)) ?? [:]
        } else {
            self.uiState = (try? coordinator.store.fetchUIState(
                for: workspace.id,
                defaultLeftSidebarVisible: settings.defaultShowLeftSidebar,
                defaultRightInspectorVisible: settings.defaultShowRightInspector
            )) ?? WorkspaceUIState(
                workspaceID: workspace.id,
                isLeftSidebarVisible: settings.defaultShowLeftSidebar,
                isRightInspectorVisible: settings.defaultShowRightInspector
            )
            self.tabs = (try? coordinator.store.fetchTabs(for: workspace.id)) ?? []
            self.tagsByPath = (try? coordinator.store.fetchTags(for: workspace.id)) ?? [:]
        }
        self.expandedFolderPaths = (try? coordinator.store.fetchExpandedFolders(for: workspace.id)) ?? []
        self.externalFilePaths = (try? coordinator.store.fetchExternalFilePaths(for: workspace.id)) ?? []
        restoreTabSelection()

        pdfDocuments.removeAll()
        tabHistories.removeAll()
        newPDFTabIDs.removeAll()
        pdfRedactions.removeAll()
        pdfDirtyTabs.removeAll()
        pdfUndoManagers.removeAll()
        markdownTexts.removeAll()
        markdownDirtyTabs.removeAll()
        autosaveTasks.values.forEach { $0.cancel() }
        autosaveTasks.removeAll()
        documentVersions.removeAll()
        documentLoadErrors.removeAll()
        documentSaveErrors.removeAll()
        documentConflicts.removeAll()
        activePDFSelection = nil
        textBoxController.cancelEditing()
        pdfInteractionMode = .browse

        refreshFileTree()
        loadDocumentsForPanes()
        updateFileWatcher()
        coordinator.persistOpenWorkspaceWindows()
    }

    public func setWorkspaceFolder(_ url: URL) {
        let granted = LocationPermissionPrompter.shared.requestAccessIfNeeded(
            for: url,
            isDirectory: true,
            reason: "Linking workspace folder.",
            forcePrompt: true
        ) ?? url.standardizedFileURL
        LocationPermissionPrompter.shared.saveBookmark(for: granted)
        if !coordinator.isPersistedWorkspace(workspace.id) || isTemporaryWindow {
            if let existing = coordinator.workspaces.first(where: { $0.rootURL?.standardizedFileURL.path == granted.path }) {
                switchWorkspace(to: existing)
            } else {
                let created = coordinator.createWorkspace(name: granted.lastPathComponent, color: .sage, rootURL: granted)
                switchWorkspace(to: created)
            }
            return
        }
        var updated = workspace
        updated.rootPath = granted.path
        if updated.name == "Study Space" || updated.name == "Workspace" || updated.name == "Independent" {
            updated.name = granted.lastPathComponent
        }
        coordinator.updateWorkspace(updated)
    }

    public func promptAccessForDeniedWorkspaceFolder() {
        guard let root = permissionDeniedFolderURL ?? workspace.rootURL else { return }
        if let granted = LocationPermissionPrompter.shared.promptWithOpenPanel(for: root, isDirectory: true) {
            permissionDeniedFolderURL = nil
            if granted.path != root.standardizedFileURL.path {
                setWorkspaceFolder(granted)
            } else {
                refreshFileTree()
            }
        }
    }

    public func refreshFileTree() {
        permissionDeniedFolderURL = nil
        fileTreeRefreshGeneration += 1
        let generation = fileTreeRefreshGeneration
        fileTreeRefreshTask?.cancel()
        fileTreeRefreshTask = nil

        if let group = activeGroup {
            let fm = FileManager.default
            let nodes: [FileTreeNode] = group.filePaths.compactMap { path in
                let url = URL(fileURLWithPath: path).standardizedFileURL
                guard fm.fileExists(atPath: url.path) else { return nil }
                let kind = DocumentKind.detect(for: url)
                guard kind != .unsupported else { return nil }
                if let filter = uiState.activeTagFilter, filter != .none {
                    guard tagsByPath[url.path] == filter else { return nil }
                }
                return FileTreeNode(url: url, isDirectory: false, kind: kind)
            }
            fileTree = nodes.sorted(by: FileTreeNode.orderedByName)
            return
        }

        let root = workspace.rootURL
        let externalPaths = externalFilePaths
        let tagMap = tagsByPath
        let filterTag = uiState.activeTagFilter
        let fileSystem = coordinator.fileSystem

        if !coordinator.usesPersistentAppServices {
            var tree: [FileTreeNode] = []
            if let root {
                guard fileSystem.checkDirectoryAccess(at: root) else {
                    permissionDeniedFolderURL = root
                    fileTree = []
                    if let granted = LocationPermissionPrompter.shared.requestAccessIfNeeded(
                        for: root, isDirectory: true,
                        reason: "Preview++ needs access to display files in this workspace folder."
                    ) {
                        permissionDeniedFolderURL = nil
                        fileTree = fileSystem.buildTree(at: granted, tagMap: tagMap, filterTag: filterTag)
                    }
                    return
                }
                tree = fileSystem.buildTree(at: root, tagMap: tagMap, filterTag: filterTag)
            }
            fileTree = Self.appendExternalNodes(
                to: tree,
                externalFilePaths: externalPaths,
                tagMap: tagMap,
                filterTag: filterTag
            )
            return
        }

        fileTreeRefreshTask = Task { @MainActor [weak self] in
            let scanResult = await Task.detached(priority: .userInitiated) { () -> (deniedRoot: URL?, nodes: [FileTreeNode]) in
                var tree: [FileTreeNode] = []
                if let root {
                    guard fileSystem.checkDirectoryAccess(at: root) else {
                        return (root, [])
                    }
                    tree = fileSystem.buildTree(at: root, tagMap: tagMap, filterTag: filterTag)
                }
                let combined = Self.appendExternalNodes(
                    to: tree,
                    externalFilePaths: externalPaths,
                    tagMap: tagMap,
                    filterTag: filterTag
                )
                return (nil, combined)
            }.value

            guard !Task.isCancelled, let self, self.fileTreeRefreshGeneration == generation else { return }
            if let deniedRoot = scanResult.deniedRoot {
                self.permissionDeniedFolderURL = deniedRoot
                self.fileTree = []
                if LocationPermissionPrompter.shared.requestAccessIfNeeded(
                    for: deniedRoot, isDirectory: true,
                    reason: "Preview++ needs access to display files in this workspace folder."
                ) != nil {
                    self.permissionDeniedFolderURL = nil
                    self.refreshFileTree()
                }
            } else {
                self.fileTree = scanResult.nodes
            }
        }
    }

    nonisolated private static func appendExternalNodes(
        to tree: [FileTreeNode],
        externalFilePaths: [String],
        tagMap: [String: DocumentTag],
        filterTag: DocumentTag?
    ) -> [FileTreeNode] {
        var combined = tree
        let fm = FileManager.default
        var existingFilePaths = Set(
            combined.compactMap { !$0.isDirectory ? $0.url.path : nil }
        )
        for extPath in externalFilePaths {
            let extURL = URL(fileURLWithPath: extPath).standardizedFileURL
            guard fm.fileExists(atPath: extURL.path) else { continue }
            let kind = DocumentKind.detect(for: extURL)
            guard kind != .unsupported else { continue }
            if let filter = filterTag, filter != .none {
                guard tagMap[extURL.path] == filter else { continue }
            }
            if existingFilePaths.insert(extURL.path).inserted {
                combined.append(FileTreeNode(url: extURL, isDirectory: false, kind: kind))
            }
        }
        return combined.sorted(by: FileTreeNode.orderedByName)
    }

    /// Reconciles sidebar files, link index cache, and EPUB extraction caches after cache clears or external changes.
    public func reconcileFilesystemAndCachesOnActivate() {
        refreshFileTree()
        let cacheCleared = activeLinkIndex?.detectCacheClearedAndReindexIfNeeded() ?? false
        if cacheCleared {
            showStatus("Cache cleared — reindexing workspace…", duration: 3.5)
        }

        let fm = FileManager.default
        var evictedTabIDs: [UUID] = []
        for (tabID, doc) in epubDocuments where !fm.fileExists(atPath: doc.rootDirectoryURL.path) {
            evictedTabIDs.append(tabID)
        }
        for tabID in evictedTabIDs {
            epubDocuments.removeValue(forKey: tabID)
        }
        for pane in panes {
            if let tabID = pane.tabID,
               let tab = tabs.first(where: { $0.id == tabID }),
               tab.kind == .epub,
               epubDocuments[tabID] == nil {
                loadDocumentIfNeeded(for: tabID)
            }
        }
    }

    public func requestNewGroup() {
        guard !tabs.isEmpty else {
            showStatus("Tabs require atleast 1 tab", duration: 3.0)
            return
        }
        isNewGroupSheetPresented = true
    }

    func closeWorkspaceInWindow() {
        guard flushAutosaves() else { return }
        becomeIndependentWindow()
    }
}
