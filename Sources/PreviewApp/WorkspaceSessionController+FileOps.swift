import AppKit
import PDFKit
import PreviewCore
import PreviewMarkdown
import SwiftUI

extension WorkspaceSessionController {
    // MARK: - Live File Watcher

    func setupFileWatcher() {
        fileWatcher = WorkspaceFileWatcher { [weak self] in
            guard let self else { return }
            self.refreshFileTree()
            self.activeLinkIndex?.scheduleRebuild()
            MarkdownImageCache.shared.invalidateAll()
            self.markdownAssetRevision += 1
        }
        updateFileWatcher()
    }

    func updateFileWatcher() {
        if activeGroup != nil {
            fileWatcher?.watch(directoryURL: nil)
        } else {
            fileWatcher?.watch(directoryURL: workspace.rootURL)
        }
    }

    private func suppressWatcherDuring(_ work: () throws -> Void) rethrows {
        fileWatcher?.suppressNotifications(for: 0.65)
        try work()
    }

    // MARK: - Path & Permission Helpers

    func relativePath(for url: URL) -> String {
        fileOps.relativePath(of: url, relativeTo: workspace.rootURL)
    }

    func isReadOnly(at url: URL) -> Bool {
        fileOps.isReadOnly(at: url)
    }

    var canPresentAlerts: Bool {
        NSApp != nil && NSRunningApplication.current.activationPolicy != .prohibited
    }

    func presentFileOperationError(_ error: Error, title: String) {
        if canPresentAlerts {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = title
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            alert.runModal()
        } else {
            showStatus("\(title): \(error.localizedDescription)", duration: 5)
        }
    }

    // MARK: - Creation, Rename, Duplicate, Paste, Trash

    @discardableResult
    func createSidebarFile(
        named rawName: String,
        in directory: URL,
        openAfterCreate: Bool = true
    ) -> Result<URL, Error> {
        fileWatcher?.suppressNotifications(for: 0.65)
        do {
            let components = try fileOps.validatePathComponents(rawName, allowNested: true)
            let leaf = components.last ?? "Untitled.md"
            let leafExt = URL(fileURLWithPath: leaf).pathExtension.lowercased()

            let createdURL: URL
            if leafExt == "pdf" {
                let parent = directory.standardizedFileURL
                if fileOps.isReadOnly(at: parent) {
                    throw FileOperationError.readOnlyVolume
                }
                var folder = parent
                for part in components.dropLast() {
                    folder = folder.appendingPathComponent(part, isDirectory: true)
                }
                if folder != parent {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                }
                let target = folder.appendingPathComponent(leaf).standardizedFileURL
                if FileManager.default.fileExists(atPath: target.path) {
                    throw FileOperationError.alreadyExists(target.lastPathComponent)
                }
                let doc = PDFDocument()
                try coordinator.pdfEngine.addPage(style: .blank, in: doc)
                try coordinator.pdfEngine.save(doc, to: target)
                createdURL = target
            } else {
                createdURL = try fileOps.createMarkdownFile(
                    named: rawName,
                    in: directory,
                    defaultExtension: "md",
                    autoSuffixOnCollision: false
                ).get()
            }

            expandAncestors(of: createdURL)
            refreshFileTree()
            activeLinkIndex?.updateFile(at: createdURL)
            selectSidebarPaths([createdURL.path])
            if openAfterCreate {
                openFile(createdURL, inNewTab: true, allowOutsideWorkspacePrompt: false)
            }
            return .success(createdURL)
        } catch {
            return .failure(error)
        }
    }

    @discardableResult
    func createSidebarFolder(named rawName: String, in directory: URL) -> Result<URL, Error> {
        fileWatcher?.suppressNotifications(for: 0.65)
        let result = fileOps.createFolder(named: rawName, in: directory)
        if case .success(let createdFolder) = result {
            expandAncestors(of: createdFolder)
            setFolderExpanded(true, at: createdFolder)
            refreshFileTree()
            selectSidebarPaths([createdFolder.path])
        }
        return result
    }

    @discardableResult
    func createUntitledMarkdownFile(in directory: URL) -> Result<URL, Error> {
        fileWatcher?.suppressNotifications(for: 0.65)
        let result = fileOps.createMarkdownFile(
            named: "Untitled",
            in: directory,
            defaultExtension: "md",
            autoSuffixOnCollision: true
        )
        switch result {
        case .success(let createdURL):
            expandAncestors(of: createdURL)
            refreshFileTree()
            activeLinkIndex?.updateFile(at: createdURL)
            selectSidebarPaths([createdURL.path])
            openFile(createdURL, inNewTab: true, allowOutsideWorkspacePrompt: false)
            renamingSidebarPath = createdURL.path
        case .failure(let error):
            presentFileOperationError(error, title: "Could Not Create Markdown File")
        }
        return result
    }

    @discardableResult
    func renameSidebarItem(at sourceURL: URL, to newName: String) -> Result<URL, Error> {
        fileWatcher?.suppressNotifications(for: 0.65)
        do {
            let destination = try coordinator.renameWorkspaceItem(sourceURL, to: newName)
            renamingSidebarPath = nil
            activeLinkIndex?.renameFile(from: sourceURL, to: destination)
            return .success(destination)
        } catch {
            return .failure(error)
        }
    }

    @discardableResult
    func duplicateSidebarItems(_ urls: [URL]) -> [URL] {
        guard !urls.isEmpty else { return [] }
        fileWatcher?.suppressNotifications(for: 0.65)
        var created: [URL] = []
        for url in urls {
            switch fileOps.duplicateItem(at: url, forceCopySuffix: true) {
            case .success(let dest):
                created.append(dest)
            case .failure(let error):
                presentFileOperationError(error, title: "Could Not Duplicate “\(url.lastPathComponent)”")
            }
        }
        if !created.isEmpty {
            refreshFileTree()
            selectSidebarPaths(created.map(\.path))
            if created.count == 1, let single = created.first {
                renamingSidebarPath = single.path
            }
        }
        return created
    }

    func pasteSidebarItems(into directory: URL) {
        let pasteURLs = FilePasteboardHelper.pasteboardFileURLs()
        guard !pasteURLs.isEmpty else { return }
        fileWatcher?.suppressNotifications(for: 0.65)
        var pasted: [URL] = []
        for source in pasteURLs {
            switch fileOps.duplicateItem(at: source, into: directory, forceCopySuffix: false) {
            case .success(let dest):
                pasted.append(dest)
            case .failure(let error):
                presentFileOperationError(error, title: "Could Not Paste “\(source.lastPathComponent)”")
            }
        }
        if !pasted.isEmpty {
            expandAncestors(of: pasted[0])
            setFolderExpanded(true, at: directory)
            refreshFileTree()
            selectSidebarPaths(pasted.map(\.path))
        }
    }

    func trashSidebarItems(_ urls: [URL]) {
        let uniqueURLs = deduplicatedURLs(urls)
        guard !uniqueURLs.isEmpty else { return }

        // Gather all open tabs affected (exact file match or nested inside a trashed folder).
        let matchingTabs = tabs.filter { tab in
            let tabPath = URL(fileURLWithPath: tab.filePath).standardizedFileURL.path
            return uniqueURLs.contains { url in
                let targetPath = url.standardizedFileURL.path
                let prefix = targetPath.hasSuffix("/") ? targetPath : targetPath + "/"
                return tabPath == targetPath || tabPath.hasPrefix(prefix)
            }
        }

        let dirtyTabs = matchingTabs.filter { pdfDirtyTabs.contains($0.id) || markdownDirtyTabs.contains($0.id) }
        if !dirtyTabs.isEmpty, !confirmLeavingSpecificTabs(dirtyTabs, action: "Move to Trash") {
            return
        }

        let needsTrashConfirmation = uniqueURLs.count > 1 || uniqueURLs.contains { fileOps.isDirectoryNonEmpty($0) }
        if needsTrashConfirmation && canPresentAlerts {
            let alert = NSAlert()
            alert.alertStyle = .warning
            if uniqueURLs.count == 1, let only = uniqueURLs.first {
                alert.messageText = "Move “\(only.lastPathComponent)” and its contents to the Trash?"
            } else {
                alert.messageText = "Move \(uniqueURLs.count) items to the Trash?"
            }
            alert.informativeText = "You can recover them from the Trash or press ⌘Z to undo."
            let trashBtn = alert.addButton(withTitle: "Move to Trash")
            trashBtn.hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        fileWatcher?.suppressNotifications(for: 0.65)
        var trashedRecords: [TrashedFileRecord] = []
        for url in uniqueURLs {
            switch fileOps.trashItem(at: url) {
            case .success(let record):
                trashedRecords.append(record)
            case .failure(let error):
                presentFileOperationError(error, title: "Could Not Move “\(url.lastPathComponent)” to Trash")
            }
        }
        guard !trashedRecords.isEmpty else { return }
        for rec in trashedRecords {
            activeLinkIndex?.removeFile(at: rec.originalURL)
            MarkdownImageCache.shared.invalidate(path: rec.originalURL.path)
        }
        markdownAssetRevision += 1

        // Close open tabs whose disk backing was trashed and capture snapshots for undo.
        var closedSnapshots: [ClosedTabSnapshot] = []
        let trashedTabs = tabs.filter { tab in
            let tabPath = URL(fileURLWithPath: tab.filePath).standardizedFileURL.path
            return trashedRecords.contains { rec in
                let p = rec.originalURL.path
                let prefix = p.hasSuffix("/") ? p : p + "/"
                return tabPath == p || tabPath.hasPrefix(prefix)
            }
        }
        for tab in trashedTabs {
            if let idx = tabs.firstIndex(where: { $0.id == tab.id }) {
                closedSnapshots.append(ClosedTabSnapshot(
                    filePath: tab.filePath,
                    title: tab.title,
                    kind: tab.kind,
                    pdfPageIndex: tab.pdfPageIndex,
                    scrollOffsetY: tab.scrollOffsetY,
                    zoomScale: tab.zoomScale,
                    zoomMode: tab.zoomMode,
                    epubChapterIndex: epubChapterIndices[tab.id],
                    orderIndex: idx,
                    splitGroupID: tab.splitGroupID,
                    splitWeight: tab.splitWeight
                ))
            }
            // Clear dirty flags so closeTab never prompts twice.
            pdfDirtyTabs.remove(tab.id)
            markdownDirtyTabs.remove(tab.id)
            closeTab(tab.id)
        }

        for record in trashedRecords {
            let path = record.originalURL.path
            let prefix = path.hasSuffix("/") ? path : path + "/"
            externalFilePaths.removeAll { $0 == path || $0.hasPrefix(prefix) }
            try? coordinator.store.removeExternalFilePath(path, from: workspace.id)
            selectedSidebarPaths.remove(path)
        }
        if let last = lastSelectedSidebarPath, !selectedSidebarPaths.contains(last) {
            lastSelectedSidebarPath = nil
        }

        trashedUndoStack.append((records: trashedRecords, closedTabs: closedSnapshots))
        undoStateVersion += 1
        refreshFileTree()

        if trashedRecords.count == 1, let only = trashedRecords.first {
            showStatus("Moved “\(only.originalURL.lastPathComponent)” to Trash (⌘Z to Undo)")
        } else {
            showStatus("Moved \(trashedRecords.count) items to Trash (⌘Z to Undo)")
        }
    }

    @discardableResult
    func undoLastFileOperation() -> Bool {
        guard let entry = trashedUndoStack.popLast() else { return false }
        undoStateVersion += 1
        fileWatcher?.suppressNotifications(for: 0.65)

        var restoredAny = false
        for record in entry.records {
            switch fileOps.restoreFromTrash(record) {
            case .success:
                restoredAny = true
            case .failure(let error):
                presentFileOperationError(error, title: "Could Not Restore “\(record.originalURL.lastPathComponent)”")
            }
        }
        guard restoredAny else { return false }

        refreshFileTree()
        for snap in entry.closedTabs.sorted(by: { $0.orderIndex < $1.orderIndex }) {
            if FileManager.default.fileExists(atPath: snap.fileURL.path) {
                restoreClosedTab(snap)
            }
        }
        showStatus("Restored from Trash")
        return true
    }

    // MARK: - Tree Expand / Collapse / Reveal / Selection

    func selectSidebarPaths(_ paths: [String]) {
        selectedSidebarPaths = Set(paths)
        lastSelectedSidebarPath = paths.last
    }

    func visibleSidebarNodePaths() -> [String] {
        var result: [String] = []
        func walk(_ nodes: [FileTreeNode]) {
            for node in nodes where node.isDirectory {
                result.append(node.url.standardizedFileURL.path)
                if isFolderExpanded(node.url) {
                    walk(node.children)
                }
            }
            for node in nodes where !node.isDirectory {
                result.append(node.url.standardizedFileURL.path)
            }
        }
        walk(fileTree)
        return result
    }

    func handleSidebarSelectionClick(for node: FileTreeNode, modifiers: NSEvent.ModifierFlags) {
        let path = node.url.standardizedFileURL.path
        if modifiers.contains(.shift), let anchor = lastSelectedSidebarPath {
            let visible = visibleSidebarNodePaths()
            if let startIdx = visible.firstIndex(of: anchor),
               let endIdx = visible.firstIndex(of: path) {
                let low = min(startIdx, endIdx)
                let high = max(startIdx, endIdx)
                selectedSidebarPaths = Set(visible[low...high])
                return
            }
        }
        if modifiers.contains(.option) {
            if selectedSidebarPaths.contains(path) {
                selectedSidebarPaths.remove(path)
            } else {
                selectedSidebarPaths.insert(path)
                lastSelectedSidebarPath = path
            }
            return
        }
        selectedSidebarPaths = [path]
        lastSelectedSidebarPath = path
    }

    func selectedSidebarURLs(fallbackURL: URL) -> [URL] {
        let fallbackPath = fallbackURL.standardizedFileURL.path
        if selectedSidebarPaths.contains(fallbackPath), selectedSidebarPaths.count > 1 {
            let ordered = visibleSidebarNodePaths().filter { selectedSidebarPaths.contains($0) }
            if !ordered.isEmpty {
                return ordered.map { URL(fileURLWithPath: $0) }
            }
        }
        return [fallbackURL.standardizedFileURL]
    }

    func expandAllChildren(of folderURL: URL) {
        let stdTarget = folderURL.standardizedFileURL.path
        func findAndExpand(_ nodes: [FileTreeNode]) -> Bool {
            for node in nodes where node.isDirectory {
                if node.url.standardizedFileURL.path == stdTarget {
                    expandSubtree(node)
                    return true
                }
                if findAndExpand(node.children) { return true }
            }
            return false
        }
        _ = findAndExpand(fileTree)
    }

    func collapseAllChildren(of folderURL: URL) {
        let stdTarget = folderURL.standardizedFileURL.path
        func findAndCollapse(_ nodes: [FileTreeNode]) -> Bool {
            for node in nodes where node.isDirectory {
                if node.url.standardizedFileURL.path == stdTarget {
                    collapseSubtree(node)
                    return true
                }
                if findAndCollapse(node.children) { return true }
            }
            return false
        }
        _ = findAndCollapse(fileTree)
    }

    func collapseAllFolders() {
        for path in Array(expandedFolderPaths) {
            expandedFolderPaths.remove(path)
            try? coordinator.store.setFolderExpanded(false, folderPath: path, in: workspace.id)
        }
    }

    private func expandSubtree(_ node: FileTreeNode) {
        guard node.isDirectory else { return }
        setFolderExpanded(true, at: node.url)
        for child in node.children where child.isDirectory {
            expandSubtree(child)
        }
    }

    private func collapseSubtree(_ node: FileTreeNode) {
        guard node.isDirectory else { return }
        setFolderExpanded(false, at: node.url)
        for child in node.children where child.isDirectory {
            collapseSubtree(child)
        }
    }

    private func setFolderExpanded(_ expanded: Bool, at url: URL) {
        let path = url.standardizedFileURL.path
        if expanded {
            expandedFolderPaths.insert(path)
        } else {
            expandedFolderPaths.remove(path)
        }
        try? coordinator.store.setFolderExpanded(expanded, folderPath: path, in: workspace.id)
    }

    func expandAncestors(of url: URL) {
        guard let root = workspace.rootURL?.standardizedFileURL else { return }
        var current = url.standardizedFileURL.deletingLastPathComponent()
        while current.path.count > root.path.count && current.path.hasPrefix(root.path + "/") {
            setFolderExpanded(true, at: current)
            current = current.deletingLastPathComponent()
        }
    }

    func revealInSidebar(_ url: URL) {
        let std = url.standardizedFileURL
        if uiState.activeTagFilter != nil,
           tagsByPath[std.path] != uiState.activeTagFilter {
            setTagFilter(nil)
        }
        selectSidebarSpace(.directory)
        expandAncestors(of: std)
        selectSidebarPaths([std.path])
        revealScrollTargetPath = std.path
    }

    func closeWorkspaceInWindow() {
        guard confirmLeavingDocuments(action: "Close Workspace") else { return }
        becomeIndependentWindow()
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

        // Partition pinned tabs first, unpinned tabs second, preserving relative order within each group.
        let pinned = tabs.filter(\.isPinned)
        let unpinned = tabs.filter { !$0.isPinned }
        tabs = pinned + unpinned
        updateTabOrder()
        persistTabsAndUI()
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

    func closeTabs(_ targetIDs: [UUID]) {
        guard !targetIDs.isEmpty else { return }
        let targetSet = Set(targetIDs)
        let targetTabs = tabs.filter { targetSet.contains($0.id) }
        let dirty = targetTabs.filter { pdfDirtyTabs.contains($0.id) || markdownDirtyTabs.contains($0.id) }
        if dirty.count == 1, targetTabs.count == 1, let single = dirty.first {
            requestCloseTab(single.id)
            return
        }
        if !dirty.isEmpty && !confirmLeavingSpecificTabs(dirty, action: "Close") {
            return
        }
        for id in targetIDs {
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

    private func confirmLeavingSpecificTabs(_ dirtyTabs: [TabState], action: String) -> Bool {
        guard !dirtyTabs.isEmpty else { return true }
        guard canPresentAlerts else { return true }
        let alert = NSAlert()
        alert.messageText = "Save your changes before you \(action.lowercased())?"
        alert.informativeText = dirtyTabs.map(\.title).joined(separator: "\n")
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        let discard = alert.addButton(withTitle: "Discard Changes")
        discard.hasDestructiveAction = true

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            for tab in dirtyTabs {
                guard saveDocument(tab.id) else {
                    selectTab(tab.id)
                    return false
                }
            }
            return true
        case .alertThirdButtonReturn:
            return true
        default:
            return false
        }
    }

    private func deduplicatedURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.compactMap { url in
            let std = url.standardizedFileURL
            return seen.insert(std.path).inserted ? std : nil
        }
    }
}
