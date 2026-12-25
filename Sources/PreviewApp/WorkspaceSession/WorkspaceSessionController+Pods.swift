import AppKit
import PreviewCore

extension WorkspaceSessionController {
    /// The folders outside the workspace that its files may link to and search. A group shows only its own files.
    var pods: [WorkspacePod] {
        guard activeGroup == nil else { return [] }
        return coordinator.pods.filter { $0.workspaceID == workspace.id }
    }

    var canAddPod: Bool {
        activeGroup == nil && !isTemporaryWindow && workspace.rootURL != nil
            && coordinator.isPersistedWorkspace(workspace.id)
    }

    var activeLinkResolver: WorkspaceLinkResolverSnapshot? {
        var resolver = activeLinkIndex?.resolverSnapshot()
        resolver?.pods = pods
        return resolver
    }

    func pod(containing url: URL) -> WorkspacePod? {
        pods.first { $0.contains(url) }
    }

    func pod(listing file: URL) -> WorkspacePod? {
        pods.first { $0.lists(file) }
    }

    /// The Pod that a file outside the workspace may not link out of. This holds in every window that opens the file,
    /// including groups, Solo windows, and other workspaces, where `pods` doesn't list it.
    func podLimitingLinks(from file: URL) -> WorkspacePod? {
        if let root = workspace.rootURL, WorkspaceScopeGate.isInsideWorkspace(fileURL: file, workspaceRootURL: root) {
            return nil
        }
        return coordinator.pods(in: workspace.id).first { $0.contains(file) } ?? coordinator.pod(containing: file)
            ?? coordinator.pod(listing: file)
    }

    /// The folder a tab's links and embeds have to stay in. Nil for a file on its own, which has no such limit.
    func contentRoot(for tab: TabState) -> URL? {
        isTabInsideWorkspace(tab) ? workspace.rootURL : podLimitingLinks(from: tab.fileURL)?.folderURL
    }

    func pod(atFolder url: URL) -> WorkspacePod? {
        let path = url.standardizedFileURL.path
        return pods.first { $0.folderURL.path == path }
    }

    // MARK: - Add, Move, Remove

    /// Asks for a folder, then for trust in it. With `pod`, points that Pod at its folder's new location.
    func choosePodFolder(for pod: WorkspacePod? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Choose"
        panel.message = pod.map { "Choose the folder for the Pod “\($0.name)”" }
            ?? "Choose a folder outside “\(workspace.name)” to add as a Pod"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        if let problem = podProblem(with: folder, replacing: pod) {
            presentFileOperationError(problem, title: "Could Not Use “\(folder.lastPathComponent)”")
            return
        }
        guard trustWarning(for: folder, replacing: pod).runModal() == .alertFirstButtonReturn else { return }
        coordinator.rememberWorkspaceFile(folder)
        setPodFolder(folder, for: pod)
    }

    func trustWarning(for folder: URL, replacing pod: WorkspacePod? = nil) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Make sure you trust the content in this folder"
        alert.informativeText = """
        \(folder.path)

        “\(workspace.name)” will be able to search this folder, open its files, and link to them.
        """
        alert.addButton(withTitle: pod == nil ? "Add Pod" : "Change Folder")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    /// A file has to be in the workspace or in one Pod, so its row, its link, and its search result are never doubled.
    func podProblem(with folder: URL, replacing pod: WorkspacePod? = nil) -> CocoaError? {
        var reason: String?
        if let root = workspace.rootURL, WorkspacePod.overlap(folder, root) {
            reason = WorkspaceScopeGate.isInsideWorkspace(fileURL: folder, workspaceRootURL: root)
                ? "This folder is already in the workspace."
                : "This folder contains the workspace. Choose a folder outside it."
        } else if let other = pods.first(where: { $0.id != pod?.id && WorkspacePod.overlap(folder, $0.folderURL) }) {
            reason = "This folder overlaps the Pod “\(other.name)”."
        }
        return reason.map { CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: $0]) }
    }

    /// The folder must already have passed `podProblem` and the trust warning.
    func setPodFolder(_ folder: URL, for pod: WorkspacePod? = nil) {
        guard pod != nil || canAddPod else { return }
        let rootItems = workspace.rootURL.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
        let name = pod?.name ?? WorkspacePod.availableName(for: folder, taken: pods.map(\.name) + rootItems)
        let updated = WorkspacePod(
            workspaceID: workspace.id, name: name, folderPath: WorkspaceScopeGate.resolveCanonicalURL(folder).path
        )
        guard coordinator.saveOrWarn("Could not save the Pod “\(name)”.", in: self, {
            try coordinator.store.savePod(updated)
        }) else { return }
        coordinator.reloadPods(in: workspace.id)
        revealPod(updated)
        showStatus(pod == nil ? "Added the Pod “\(name)”" : "Changed the folder for “\(name)”")
    }

    /// Removes only the approval. Adding the folder again under the same name makes old links work again.
    func removePod(_ pod: WorkspacePod) {
        guard coordinator.saveOrWarn("Could not remove the Pod “\(pod.name)”.", in: self, {
            try coordinator.store.removePod(pod)
        }) else { return }
        selectedSidebarPaths.remove(pod.folderURL.path)
        coordinator.reloadPods(in: pod.workspaceID)
        showStatus("Removed the Pod “\(pod.name)”. Its files were not deleted.")
    }

    func revealPod(_ pod: WorkspacePod) {
        if workspace.id != pod.workspaceID || activeGroup != nil {
            guard let owner = coordinator.workspaces.first(where: { $0.id == pod.workspaceID }) else { return }
            switchWorkspace(to: owner)
            guard workspace.id == pod.workspaceID else { return }
        }
        setFolderExpanded(true, at: pod.folderURL)
        // A new Pod has no row to scroll to until the tree has loaded.
        let refresh = fileTreeRefreshTask
        Task {
            await refresh?.value
            if self.pod(atFolder: pod.folderURL) != nil { revealInSidebar(pod.folderURL) }
        }
    }

    // MARK: - Sidebar

    /// A missing Pod keeps its row, so its folder can be changed. A tag filter hides Pods without a match.
    nonisolated static func podNodes(
        _ pods: [WorkspacePod], fileSystem: FileSystemService, tagMap: [String: DocumentTag], filterTag: DocumentTag?
    ) -> (nodes: [FileTreeNode], unavailable: Set<String>) {
        var unavailable: Set<String> = []
        let nodes = pods.compactMap { pod -> FileTreeNode? in
            let folder = pod.folderURL
            var isDirectory: ObjCBool = false
            let isAvailable = FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory)
                && isDirectory.boolValue && fileSystem.checkDirectoryAccess(at: folder)
            if !isAvailable { unavailable.insert(folder.path) }
            let children = isAvailable ? fileSystem.buildTree(at: folder, tagMap: tagMap, filterTag: filterTag) : []
            if filterTag != nil, children.isEmpty { return nil }
            return FileTreeNode(url: folder, isDirectory: true, kind: .unsupported, children: children, name: pod.name)
        }
        return (nodes.sorted(by: FileTreeNode.orderedByName), unavailable)
    }
}

extension AppCoordinator {
    func pods(in workspaceID: UUID) -> [WorkspacePod] {
        pods.filter { $0.workspaceID == workspaceID }
    }

    /// Looks in every workspace's Pods.
    func pod(containing file: URL) -> WorkspacePod? {
        pods.first { $0.contains(file) }
    }

    func pod(listing file: URL) -> WorkspacePod? {
        pods.first { $0.lists(file) }
    }

    /// Updates every window that shows the workspace.
    func reloadPods(in workspaceID: UUID) {
        pods = (try? store.fetchPods()) ?? pods
        for session in sessions.values where session.workspace.id == workspaceID {
            session.updateFileWatcher()
            session.refreshFileTree()
            // Redraws links whose target became available or stopped being available.
            session.markdownAssetRevision += 1
        }
    }
}
