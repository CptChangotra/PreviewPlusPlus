import AppKit
import PreviewCore

extension WorkspaceSessionController {
    public func switchWorkspace(to newWorkspace: Workspace) {
        guard flushAutosaves() else { return }
        flushPendingEPUBStateSaves()
        cancelWorkspaceAutoOpen()
        persistTabsAndUI()
        self.isTemporaryWindow = false
        self.activeGroup = nil
        self.sidebarSpace = coordinator.appSettings.defaultWorkspaceSidebarSpace
        self.workspace = newWorkspace
        coordinator.markActiveContext(workspaceID: newWorkspace.id, groupID: nil)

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
        }
        self.activeGroup = group
        if !isTemporary {
            coordinator.markActiveContext(workspaceID: group.workspaceID, groupID: group.id)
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
            guard coordinator.updateGroup(updated) else { return }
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
        podFiles = []
        restoreTabSelection()

        // Save/flush happens before switching. Drop old tab resources that can otherwise
        // outlive their workspace, including OCR, EPUB data, and editor undo stacks.
        for task in digestTasks.values { task.cancel() }
        digestTasks.removeAll()
        for task in pdfSnapshotTasks.values { task.cancel() }
        pdfSnapshotTasks.removeAll()
        for task in epubLoadTasks.values { task.cancel() }
        epubLoadTasks.removeAll()
        for translation in translations.values { translation.stop() }
        translations.removeAll()
        for translation in documentTranslations.values { translation.stop() }
        documentTranslations.removeAll()
        cleanPDFSnapshots.removeAll()
        pdfSearchResult = nil
        epubFindResult = nil
        pdfOCRRevisions.removeAll()
        pdfRevisions.removeAll()
        pdfAnnotationRevisions.removeAll()
        pdfZoomRevisions.removeAll()
        pdfDarkPagesRevisions.removeAll()
        pdfFitRevisions.removeAll()
        pdfFitWidthRevisions.removeAll()
        pdfFitHeightRevisions.removeAll()
        pdfFitMetricsByTab.removeAll()
        selectedGalleryPageIDs.removeAll()
        lastGalleryAnchorPageID.removeAll()
        markdownControllers.removeAll()
        epubDocuments.removeAll()
        epubBookStates.removeAll()
        epubChapterIndices.removeAll()
        epubAnnotationsByTab.removeAll()
        epubSelectionStates.removeAll()
        epubSelectedTexts.removeAll()
        epubSelectionReaders.removeAll()
        epubLiveCFIs.removeAll()
        epubLiveScrollOffsets.removeAll()
        epubLiveScrollRatios.removeAll()
        epubSearchReveals.removeAll()
        imageRotations.removeAll()
        imageRevisions.removeAll()
        croppingImageTabID = nil
        pdfDocuments.removeAll()
        tabHistories.removeAll()
        newPDFTabIDs.removeAll()
        pdfRedactions.removeAll()
        pdfDirtyTabs.removeAll()
        pdfUndoManagers.removeAll()
        for task in rtfLoadTasks.values { task.cancel() }
        rtfLoadTasks.removeAll()
        rtfDocuments.removeAll()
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

        // The asynchronous refresh must never draw the previous workspace's rows.
        if !fileTree.isEmpty { fileTree = [] }
        refreshFileTree()
        loadDocumentsForPanes()
        updateFileWatcher()
        coordinator.persistOpenWorkspaceWindows()
    }

    /// False when the workspace kept its folder because the new one overlaps a Pod.
    @discardableResult
    public func setWorkspaceFolder(_ url: URL) -> Bool {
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
            return true
        }
        var updated = workspace
        updated.rootPath = granted.path
        if updated.name == "Study Space" || updated.name == "Workspace" || NamePolicy.reservedNames.contains(updated.name) {
            updated.name = granted.lastPathComponent
        }
        return coordinator.updateWorkspace(updated)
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

        let group = activeGroup
        let groupHasMarkdownTab = group != nil && tabs.contains { $0.kind == .markdown }
        let root = workspace.rootURL
        let externalPaths = externalFilePaths
        let pods = self.pods
        let tagMap = tagsByPath
        let filterTag = uiState.activeTagFilter
        let fileSystem = coordinator.fileSystem

        // Collect autocomplete names during the folder scan, before applying sidebar
        // filters or adding external tabs. Never traverse the workspace from a view body.
        let scan: @Sendable () -> TreeScan = {
            if let group {
                var needsCompletions = groupHasMarkdownTab
                let nodes = group.filePaths.compactMap { path -> FileTreeNode? in
                    guard !Task.isCancelled, FileManager.default.fileExists(atPath: path) else { return nil }
                    let url = URL(fileURLWithPath: path).standardizedFileURL
                    let kind = DocumentKind.detect(for: url)
                    if kind == .markdown { needsCompletions = true }
                    if let filterTag, filterTag != .none, tagMap[url.path] != filterTag { return nil }
                    return FileTreeNode(url: url, isDirectory: false, kind: kind)
                }
                var names: [String] = []
                if needsCompletions, let root {
                    names = fileSystem.listSupportedFiles(at: root).map(\.lastPathComponent)
                }
                return TreeScan(nodes: nodes.sorted(by: FileTreeNode.orderedByName), names: names)
            }

            var tree: [FileTreeNode] = []
            var names: [String] = []
            if let root {
                guard fileSystem.checkDirectoryAccess(at: root) else { return TreeScan(deniedRoot: root) }
                let all = fileSystem.buildTree(at: root)
                func collect(_ nodes: [FileTreeNode]) {
                    for node in nodes {
                        if node.isDirectory { collect(node.children) }
                        else if node.canOpen { names.append(node.name) }
                    }
                }
                collect(all)
                if let filterTag {
                    tree = Self.filteredTree(all, by: filterTag, tags: tagMap)
                } else {
                    tree = all
                }
            }
            let (podNodes, unavailable) = Self.podNodes(
                pods, fileSystem: fileSystem, tagMap: tagMap, filterTag: filterTag
            )
            let podFiles = pods.isEmpty ? [] : fileSystem.searchWorkspaceFiles(query: "", in: nil, pods: pods, limit: .max)
            // A file added on its own before its folder became a Pod is listed once, in the Pod.
            let external = externalPaths.filter { path in
                !pods.contains { $0.lists(URL(fileURLWithPath: path)) }
            }
            return TreeScan(nodes: Self.appendExternalNodes(
                to: tree, externalFilePaths: external, tagMap: tagMap, filterTag: filterTag
            ) + podNodes, names: names, unavailablePodPaths: unavailable, podFiles: podFiles)
        }

        guard coordinator.usesPersistentAppServices else {
            applyTreeScan(scan())
            return
        }
        fileTreeRefreshTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated, operation: scan)
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self, self.fileTreeRefreshGeneration == generation else { return }
            self.applyTreeScan(result)
        }
    }

    private struct TreeScan: Sendable {
        var deniedRoot: URL?
        var nodes: [FileTreeNode] = []
        var names: [String] = []
        var unavailablePodPaths: Set<String> = []
        var podFiles: [WorkspaceSearchResult] = []
    }

    private func applyTreeScan(_ result: TreeScan) {
        if let root = result.deniedRoot {
            permissionDeniedFolderURL = root
            fileTree = []
            workspaceFileNames = []
            podFiles = []
            if let granted = LocationPermissionPrompter.shared.requestAccessIfNeeded(
                for: root, isDirectory: true,
                reason: "Preview++ needs access to display files in this workspace folder."
            ) {
                permissionDeniedFolderURL = nil
                if coordinator.usesPersistentAppServices {
                    refreshFileTree()
                } else {
                    fileTree = coordinator.fileSystem.buildTree(at: granted, tagMap: tagsByPath, filterTag: uiState.activeTagFilter)
                }
            }
            return
        }
        if workspaceFileNames != result.names { workspaceFileNames = result.names }
        if unavailablePodPaths != result.unavailablePodPaths { unavailablePodPaths = result.unavailablePodPaths }
        podFiles = result.podFiles
        if fileTree != result.nodes { fileTree = result.nodes }
    }

    nonisolated private static func filteredTree(
        _ nodes: [FileTreeNode], by tag: DocumentTag, tags: [String: DocumentTag]
    ) -> [FileTreeNode] {
        nodes.compactMap { node in
            if !node.isDirectory { return tag == .none || tags[node.id] == tag ? node : nil }
            var folder = node
            folder.children = filteredTree(node.children, by: tag, tags: tags)
            return folder.children.isEmpty ? nil : folder
        }
    }

    nonisolated private static func appendExternalNodes(
        to tree: [FileTreeNode],
        externalFilePaths: [String],
        tagMap: [String: DocumentTag],
        filterTag: DocumentTag?
    ) -> [FileTreeNode] {
        guard !externalFilePaths.isEmpty else { return tree }
        var combined = tree
        let fm = FileManager.default
        var existingFilePaths = Set(
            combined.compactMap { !$0.isDirectory ? $0.url.path : nil }
        )
        for extPath in externalFilePaths {
            let extURL = URL(fileURLWithPath: extPath).standardizedFileURL
            guard fm.fileExists(atPath: extURL.path) else { continue }
            let kind = DocumentKind.detect(for: extURL)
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
