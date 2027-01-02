import AppKit
import PDFKit
import PreviewCore
import PreviewMarkdown
import UniformTypeIdentifiers

extension WorkspaceSessionController {
    // MARK: - Workspace File Changes

    @discardableResult
    func receiveDirectoryDrop(_ url: URL, into folder: URL?) async -> URL? {
        let file = url.standardizedFileURL
        guard file.isFileURL else {
            showStatus("Drop a local file to add it to the workspace.")
            return nil
        }
        guard activeGroup == nil, let root = workspace.rootURL else {
            addDroppedFileReference(file)
            return nil
        }
        if let folder, let pod = pod(containing: folder) {
            showStatus("Preview++ doesn’t move files into Pods. Use Finder to add files to “\(pod.name)”.", duration: 6)
            return nil
        }

        let target = folder ?? root
        let isWorkspaceFile = isURLInsideWorkspaceFolder(file, rootURL: root)
        let workspaceID = workspace.id
        do {
            let destination: URL
            if isWorkspaceFile {
                destination = try coordinator.moveWorkspaceFile(file, into: target, root: root)
            } else {
                destination = try await copyIntoWorkspace(file, folder: target, root: root)
            }
            guard workspace.id == workspaceID, workspace.rootURL == root, activeGroup == nil else { return nil }
            expandAncestors(of: destination)
            refreshFileTree()
            if destination != file {
                let action = isWorkspaceFile ? "Moved" : "Copied"
                showStatus("\(action) \(file.lastPathComponent) to \(target.lastPathComponent)")
            }
            return destination
        } catch {
            guard workspace.id == workspaceID, workspace.rootURL == root, activeGroup == nil else { return nil }
            showStatus("Could not add \(file.lastPathComponent). \(error.localizedDescription)", duration: 6)
            return nil
        }
    }

    /// The original stays where it is. Edits to it that are not saved yet are part of the copy.
    private func copyIntoWorkspace(_ file: URL, folder: URL, root: URL) async throws -> URL {
        for session in coordinator.sessions.values {
            for tab in session.tabs where tab.filePath == file.path && session.isDocumentDirty(tab.id) { session.saveDocument(tab.id) }
        }
        let fileSystem = coordinator.fileSystem
        let destination = try await Task.detached(priority: .userInitiated) {
            let destination = try fileSystem.workspaceMoveDestination(for: file, into: folder, root: root, allowExternalSource: true)
            try FileManager.default.copyItem(at: file, to: destination)
            return destination
        }.value
        coordinator.rememberWorkspaceFile(destination)
        return destination
    }

    func receiveDroppedFile(
        _ url: URL,
        into folder: URL? = nil,
        openInTab: Bool = false,
        targetPaneID: UUID? = nil
    ) {
        let file = url.standardizedFileURL
        let kind = DocumentKind.detect(for: file)
        guard file.isFileURL, kind != .graph else {
            showStatus("This file type cannot be added to the workspace.")
            return
        }
        // A Pod's files stay where they are, whichever workspace the Pod belongs to. Dropping one opens it, adds it to the group, or copies it.
        if kind != .pdf, coordinator.pod(listing: file) != nil {
            if openInTab || targetPaneID != nil {
                openFile(file, inNewTab: targetPaneID == nil, allowOutsideWorkspacePrompt: false, targetPaneID: targetPaneID)
            } else if activeGroup != nil {
                addFileToActiveGroup(file)
            } else {
                Task { await receiveDirectoryDrop(file, into: folder) }
            }
            return
        }
        // Copied, never moved: code dropped here still belongs to its own project.
        if kind == .unsupported || kind == .rtf || DocumentKind.isSourceText(file) {
            let shouldOpen = kind != .unsupported && (openInTab || targetPaneID != nil)
            func openDroppedDocument(_ url: URL) {
                openFile(url, inNewTab: targetPaneID == nil && openInTab,
                         allowOutsideWorkspacePrompt: false, targetPaneID: targetPaneID)
            }
            guard activeGroup == nil, let root = workspace.rootURL else {
                if shouldOpen { openDroppedDocument(file) } else { addDroppedFileReference(file) }
                return
            }
            // A pane drop can add a file, but must never move an existing file out of its folder.
            if folder == nil, isURLInsideWorkspaceFolder(file, rootURL: root) {
                expandAncestors(of: file)
                if shouldOpen { openDroppedDocument(file) }
                return
            }
            let workspaceID = workspace.id
            Task {
                guard workspace.id == workspaceID, workspace.rootURL == root, activeGroup == nil else { return }
                if let destination = await receiveDirectoryDrop(file, into: folder), shouldOpen {
                    openDroppedDocument(destination)
                }
            }
            return
        }
        if kind == .pdf {
            receiveDroppedPDF(file, targetPaneID: targetPaneID)
            return
        }
        let openOnPaneOrTab = openInTab || targetPaneID != nil
        if activeGroup?.isIndependent != true, let root = workspace.rootURL {
            if openOnPaneOrTab, isURLInsideWorkspaceFolder(file, rootURL: root) {
                openFile(
                    file,
                    inNewTab: targetPaneID == nil ? openInTab : false,
                    allowOutsideWorkspacePrompt: false,
                    targetPaneID: targetPaneID
                )
                return
            }
            let target = folder ?? root
            guard isURLInsideWorkspaceFolder(file, rootURL: root) else {
                let workspaceID = workspace.id, groupID = activeGroup?.id
                Task {
                    do {
                        let destination = try await copyIntoWorkspace(file, folder: target, root: root)
                        guard workspace.id == workspaceID, workspace.rootURL == root, activeGroup?.id == groupID else { return }
                        if openOnPaneOrTab {
                            openFile(
                                destination,
                                inNewTab: targetPaneID == nil ? openInTab : false,
                                allowOutsideWorkspacePrompt: false,
                                targetPaneID: targetPaneID
                            )
                        } else if activeGroup != nil {
                            addFileToActiveGroup(destination)
                        } else {
                            expandAncestors(of: destination)
                        }
                        refreshFileTree()
                        activeLinkIndex?.updateFile(at: destination)
                        showStatus("Copied \(file.lastPathComponent) to \(target.lastPathComponent)")
                    } catch {
                        showStatus("Could not copy \(file.lastPathComponent). \(error.localizedDescription)", duration: 6)
                    }
                }
                return
            }
            do {
                let destination = try coordinator.moveWorkspaceFile(file, into: target, root: root, importingInto: workspace.id)
                if activeGroup != nil {
                    addFileToActiveGroup(destination)
                } else {
                    expandAncestors(of: destination)
                }
                refreshFileTree()
                if destination.path != file.path {
                    showStatus("Moved \(file.lastPathComponent) to \(target.lastPathComponent)")
                }
            } catch {
                showStatus("Could not move \(file.lastPathComponent). \(error.localizedDescription)", duration: 6)
            }
            return
        }
        if openOnPaneOrTab {
            openFile(
                file,
                inNewTab: targetPaneID == nil ? openInTab : false,
                allowOutsideWorkspacePrompt: false,
                targetPaneID: targetPaneID
            )
            return
        }
        addDroppedFileReference(file)
    }

    private func addDroppedFileReference(_ file: URL) {
        let kind = DocumentKind.detect(for: file)
        if kind == .unsupported, (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true {
            showStatus("Drop a regular file to add it to the workspace.")
            return
        }
        if activeGroup != nil {
            addFileToActiveGroup(file)
        } else if coordinator.isPersistedWorkspace(workspace.id) {
            if !externalFilePaths.contains(file.path) {
                do {
                    try coordinator.store.addExternalFilePath(file.path, to: workspace.id)
                    externalFilePaths.append(file.path)
                    coordinator.rememberWorkspaceFile(file)
                } catch {
                    showStatus("Could not add \(file.lastPathComponent). \(error.localizedDescription)")
                    return
                }
            }
        } else if kind == .unsupported {
            // Independent windows have no persistent workspace or destination folder.
            leaveWorkspaceAutoOpen()
            if !externalFilePaths.contains(file.path) { externalFilePaths.append(file.path) }
        } else if kind == .pdf {
            receiveDroppedPDF(file, targetPaneID: nil)
            return
        } else {
            openFile(file, inNewTab: true, allowOutsideWorkspacePrompt: false)
            return
        }
        refreshFileTree()
        showStatus("Added \(file.lastPathComponent) to \(activeGroup?.name ?? workspace.name)")
    }

    func didMoveWorkspaceFile(
        from source: URL, to destination: URL, sourceVersion: DocumentFileVersion?,
        importedIntoCurrentWorkspace: Bool = false
    ) {
        for index in tabs.indices where tabs[index].filePath == source.path {
            let id = tabs[index].id
            tabs[index].filePath = destination.path
            tabs[index].title = destination.lastPathComponent
            if let sourceVersion, documentVersions[id] == sourceVersion {
                documentVersions[id] = try? DocumentFileVersion.read(at: destination)
            }
        }
        for index in tabs.indices where tabs[index].translatedPath == source.path {
            moveTranslationTab(at: index, to: destination.path)
        }
        if let group = activeGroup {
            activeGroup = coordinator.groups.first(where: { $0.id == group.id }) ?? group
        }
        if let tag = tagsByPath.removeValue(forKey: source.path) { tagsByPath[destination.path] = tag }
        if let width = markdownContentWidthOverridesByPath.removeValue(forKey: source.path) {
            markdownContentWidthOverridesByPath[destination.path] = width
        }
        if importedIntoCurrentWorkspace {
            externalFilePaths.removeAll { $0 == source.path || $0 == destination.path }
        } else if externalFilePaths.contains(source.path) {
            externalFilePaths.removeAll { $0 == source.path }
            if !externalFilePaths.contains(destination.path) { externalFilePaths.append(destination.path) }
        }
        if selectedSidebarPaths.remove(source.path) != nil {
            selectedSidebarPaths.insert(destination.path)
        }
        if lastSelectedSidebarPath == source.path {
            lastSelectedSidebarPath = destination.path
        }
        persistTabsAndUI()
        refreshFileTree()
    }

    /// The words are the same, so the translation carries on from the document's new place.
    private func moveTranslationTab(at index: Int, to path: String) {
        tabs[index].filePath = TranslationTab.path(for: path)
        tabs[index].title = TranslationTab.title(for: path)
    }

    func didRenameWorkspaceFolder(from oldFolder: URL, to newFolder: URL) {
        let oldPath = oldFolder.standardizedFileURL.path
        let newPath = newFolder.standardizedFileURL.path
        let oldPrefix = oldPath.hasSuffix("/") ? oldPath : oldPath + "/"
        let newPrefix = newPath.hasSuffix("/") ? newPath : newPath + "/"

        for index in tabs.indices where tabs[index].filePath.hasPrefix(oldPrefix) {
            let suffix = String(tabs[index].filePath.dropFirst(oldPrefix.count))
            tabs[index].filePath = newPrefix + suffix
            tabs[index].title = URL(fileURLWithPath: tabs[index].filePath).lastPathComponent
        }
        for index in tabs.indices {
            guard let path = tabs[index].translatedPath, path.hasPrefix(oldPrefix) else { continue }
            moveTranslationTab(at: index, to: newPrefix + path.dropFirst(oldPrefix.count))
        }

        if let group = activeGroup {
            activeGroup = coordinator.groups.first(where: { $0.id == group.id }) ?? group
        }

        var updatedTags: [String: DocumentTag] = [:]
        for (path, tag) in tagsByPath {
            if path.hasPrefix(oldPrefix) {
                updatedTags[newPrefix + String(path.dropFirst(oldPrefix.count))] = tag
            } else {
                updatedTags[path] = tag
            }
        }
        tagsByPath = updatedTags

        for (path, width) in markdownContentWidthOverridesByPath where path.hasPrefix(oldPrefix) {
            markdownContentWidthOverridesByPath.removeValue(forKey: path)
            markdownContentWidthOverridesByPath[newPrefix + String(path.dropFirst(oldPrefix.count))] = width
        }

        expandedFolderPaths = Set(expandedFolderPaths.map { path in
            if path == oldPath { return newPath }
            if path.hasPrefix(oldPrefix) { return newPrefix + String(path.dropFirst(oldPrefix.count)) }
            return path
        })

        externalFilePaths = externalFilePaths.map { path in
            if path.hasPrefix(oldPrefix) { return newPrefix + String(path.dropFirst(oldPrefix.count)) }
            return path
        }

        selectedSidebarPaths = Set(selectedSidebarPaths.map { path in
            if path == oldPath { return newPath }
            if path.hasPrefix(oldPrefix) { return newPrefix + String(path.dropFirst(oldPrefix.count)) }
            return path
        })
        if let last = lastSelectedSidebarPath {
            if last == oldPath { lastSelectedSidebarPath = newPath }
            else if last.hasPrefix(oldPrefix) { lastSelectedSidebarPath = newPrefix + String(last.dropFirst(oldPrefix.count)) }
        }

        persistTabsAndUI()
        refreshFileTree()
    }

    public func removeExternalFile(_ url: URL) {
        let stdPath = url.standardizedFileURL.path
        externalFilePaths.removeAll { $0 == stdPath }
        coordinator.saveOrWarn("Could not remove \(url.lastPathComponent). It will be back next time.", in: self) {
            try coordinator.store.removeExternalFilePath(stdPath, from: workspace.id)
        }
        refreshFileTree()
    }

    func createWorkspaceFolder(named name: String) throws -> URL {
        guard activeGroup == nil, let root = workspace.rootURL else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "Open a workspace folder first."])
        }
        let folder = try coordinator.fileSystem.createFolder(named: name, in: root)
        if uiState.activeTagFilter != nil {
            setTagFilter(nil)
        } else {
            refreshFileTree()
        }
        return folder
    }

    // MARK: - Live File Watcher

    func setupFileWatcher() {
        fileWatcher = WorkspaceFileWatcher { [weak self] in
            guard let self else { return }
            self.refreshFileTree()
            self.activeLinkIndex?.scheduleRebuild()
            MarkdownImageCache.shared.invalidateAll()
            self.markdownAssetRevision += 1
            self.reloadVisibleDocumentsChangedOnDisk()
        }
        updateFileWatcher()
    }

    /// Shows what another program wrote, such as an agent in the terminal, without leaving the window.
    /// Other tabs are checked when they are selected.
    func reloadVisibleDocumentsChangedOnDisk() {
        for tabID in Set(panes.compactMap(\.tabID)) { checkForExternalDocumentChange(tabID) }
        pictures.forEach { $0.reloadIfChangedOnDisk() }
    }

    func updateFileWatcher() {
        if activeGroup != nil {
            fileWatcher?.watch(directoryURL: nil)
        } else {
            fileWatcher?.watch(directoryURLs: [workspace.rootURL].compactMap { $0 } + pods.map(\.folderURL))
        }
    }

    // MARK: - Path & Permission Helpers

    func relativePath(for url: URL) -> String {
        pods.lazy.compactMap { $0.path(for: url) }.first
            ?? fileOps.relativePath(of: url, relativeTo: workspace.rootURL)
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

    /// The watcher ignores what the app does itself, so new files have to be added here for links to find them.
    private func indexNewItems(_ urls: [URL]) {
        guard let index = activeLinkIndex else { return }
        if urls.contains(where: isFolder) { return index.scheduleRebuild() }
        for url in urls { index.updateFile(at: url) }
    }

    private func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
            && DocumentKind.detect(for: url) != .epub
    }

    /// Typing only a new name keeps the file's extension, without which the app could not open it anymore.
    /// An ending macOS doesn't know, as in “Notes v1.2”, is part of the name.
    private func nameKeepingExtension(_ newName: String, of source: URL) -> String {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = source.pathExtension
        guard !name.isEmpty, !name.hasPrefix("."), !previous.isEmpty, !isFolder(source) else { return newName }
        let typed = (name as NSString).pathExtension
        let isKnown = typed.lowercased() == previous.lowercased() || DocumentKind.hasFileExtension(name)
        return !typed.isEmpty && isKnown ? name : name + "." + previous
    }

    @discardableResult
    func renameSidebarItem(at sourceURL: URL, to newName: String) -> Result<URL, Error> {
        fileWatcher?.suppressNotifications(for: 0.65)
        do {
            let newName = nameKeepingExtension(newName, of: sourceURL)
            let tag = self.tag(for: sourceURL.path)
            let proposed = URL(fileURLWithPath: newName)
            let suffix = " #" + tag.rawValue
            let stem = proposed.deletingPathExtension().lastPathComponent
            let fileExtension = proposed.pathExtension
            let name = tag == .none || stem.hasSuffix(suffix)
                ? newName
                : stem + suffix + (fileExtension.isEmpty ? "" : "." + fileExtension)
            let destination = try coordinator.renameWorkspaceItem(sourceURL, to: name)
            renamingSidebarPath = nil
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
            indexNewItems(created)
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
            indexNewItems(pasted)
            selectSidebarPaths(pasted.map(\.path))
        }
    }

    func trashSidebarItems(_ urls: [URL]) {
        let uniqueURLs = deduplicatedURLs(urls).filter { pod(atFolder: $0) == nil }
        guard !uniqueURLs.isEmpty else { return }
        // Text still in a text box goes into its file before the file goes to the Trash.
        if let tabID = activeFreeTextSession?.tabID { commitPendingEdits(for: tabID) }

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
        if !dirtyTabs.isEmpty, !dirtyTabs.allSatisfy({ saveDocument($0.id) }) {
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
        // A folder takes its files with it.
        if trashedRecords.contains(where: \.wasDirectory) { activeLinkIndex?.scheduleRebuild() }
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
                    pdfLayout: tab.pdfLayout,
                    markdownLayout: tab.markdownLayout,
                    pdfDarkPages: tab.pdfDarkPages,
                    epubChapterIndex: epubChapterIndices[tab.id],
                    orderIndex: idx,
                    isPinned: tab.isPinned,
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

        trashedUndoStack.append((records: trashedRecords, closedTabs: closedSnapshots, editCount: documentEditCount))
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

        var restored: [URL] = []
        for record in entry.records {
            switch fileOps.restoreFromTrash(record) {
            case .success:
                restored.append(record.originalURL)
            case .failure(let error):
                presentFileOperationError(error, title: "Could Not Restore “\(record.originalURL.lastPathComponent)”")
            }
        }
        guard !restored.isEmpty else { return false }

        refreshFileTree()
        indexNewItems(restored)
        // Each was closed with the ones before it already gone, so the last one goes back first.
        for snap in entry.closedTabs.reversed() {
            if FileManager.default.fileExists(atPath: snap.fileURL.path) {
                restoreClosedTab(snap)
            }
        }
        showStatus("Restored from Trash")
        return true
    }

    private func deduplicatedURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.compactMap { url in
            let std = url.standardizedFileURL
            return seen.insert(std.path).inserted ? std : nil
        }
    }
}
