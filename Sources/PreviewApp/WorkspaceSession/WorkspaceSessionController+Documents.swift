import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewMarkdown
import PreviewPDF
import UniformTypeIdentifiers

extension WorkspaceSessionController {
    public func openFile(_ url: URL, inNewTab: Bool = false, allowOutsideWorkspacePrompt: Bool = true) {
        if isWorkspaceAutoOpenActive {
            becomeIndependentWindow()
        }
        var standardized = url.standardizedFileURL
        if FileManager.default.fileExists(atPath: standardized.path),
           !coordinator.fileSystem.checkFileReadAccess(at: standardized) {
            guard let granted = LocationPermissionPrompter.shared.requestAccessIfNeeded(
                for: standardized,
                isDirectory: false,
                reason: "Opening “\(standardized.lastPathComponent)”",
                forcePrompt: true
            ) else {
                showStatus("Permission denied for \(standardized.lastPathComponent)")
                return
            }
            standardized = granted
        }
        let kind = DocumentKind.detect(for: standardized)
        guard kind != .unsupported, kind != .graph else {
            showStatus("Unsupported file type: \(standardized.lastPathComponent)")
            return
        }

        // If inside a persistent folder workspace (not a group or temporary window),
        // opening a file outside that folder prompts whether to leave or add persistently.
        if allowOutsideWorkspacePrompt,
           activeGroup == nil,
           !isTemporaryWindow,
           let rootURL = workspace.rootURL,
           !isURLInsideWorkspaceFolder(standardized, rootURL: rootURL),
           !externalFilePaths.contains(standardized.path) {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "“\(standardized.lastPathComponent)” is outside “\(workspace.name)”"
            alert.informativeText = """
            This file is outside the current workspace folder:
            \(standardized.path)

            Would you like to leave this workspace and open it independently, or add it persistently to “\(workspace.name)”?
            """
            alert.addButton(withTitle: "Leave workspace and open this independently")
            alert.addButton(withTitle: "Add this persistently to workspace")
            alert.addButton(withTitle: "Cancel")

            switch alert.runModal() {
            case .alertFirstButtonReturn:
                coordinator.openFileIndependently(standardized)
                return
            case .alertSecondButtonReturn:
                try? coordinator.store.addExternalFilePath(standardized.path, to: workspace.id)
                if !externalFilePaths.contains(standardized.path) {
                    externalFilePaths.append(standardized.path)
                }
                LocationPermissionPrompter.shared.saveBookmark(for: standardized)
                refreshFileTree()
            default:
                return
            }
        }

        if activeGroup != nil {
            addFileToActiveGroup(standardized)
        }

        if let existing = tabs.first(where: { $0.filePath == standardized.path }) {
            selectTab(existing.id)
            return
        }

        // A regular open can reuse a clean standalone tab. Split members stay paired.
        if !inNewTab,
           let activeIdx = activeTabIndex, tabs[activeIdx].splitGroupID == nil {
            let oldTab = tabs[activeIdx]
            let isDirty = pdfDirtyTabs.contains(oldTab.id) || markdownDirtyTabs.contains(oldTab.id)
                || !(pdfRedactions[oldTab.id] ?? []).isEmpty
            if !isDirty {
                unloadCachedResources(for: oldTab.id)
                forgetMarkdownView(for: oldTab.id)
                let replacement = TabState(
                    workspaceID: workspace.id,
                    filePath: standardized.path,
                    title: standardized.lastPathComponent,
                    kind: kind,
                    orderIndex: oldTab.orderIndex
                )
                tabs[activeIdx] = replacement
                if kind == .pdf { newPDFTabIDs.insert(replacement.id) }
                activateTab(replacement.id)
                persistTabsAndUI()
                return
            }
        }

        let tab = TabState(
            workspaceID: workspace.id,
            filePath: standardized.path,
            title: standardized.lastPathComponent,
            kind: kind,
            orderIndex: tabs.count
        )
        tabs.append(tab)
        if kind == .pdf { newPDFTabIDs.insert(tab.id) }
        activateTab(tab.id)
        persistTabsAndUI()
    }

    public func receiveDroppedPDF(_ url: URL) {
        if isWorkspaceAutoOpenActive {
            becomeIndependentWindow()
        }
        let file = url.standardizedFileURL
        guard file.isFileURL, DocumentKind.detect(for: file) == .pdf else { return }

        if activeGroup?.isIndependent != true,
           let root = workspace.rootURL,
           isURLInsideWorkspaceFolder(file, rootURL: root) {
            openFile(file, inNewTab: true, allowOutsideWorkspacePrompt: false)
            return
        }

        if activeGroup != nil {
            addFileToActiveGroup(file)
        }

        if let existing = tabs.first(where: { $0.filePath == file.path }) {
            selectTab(existing.id)
            return
        }

        let sessionID = coordinator.windowKey(for: self)
        let cacheResult = coordinator.foreignFileCache.cacheFile(file, forSession: sessionID)
        var cacheEntry: ForeignFileCacheEntry?
        switch cacheResult {
        case .cached(let entry):
            cacheEntry = entry
        case .capExceeded:
            showStatus("Foreign file cache limit reached (500 MB); opened “\(file.lastPathComponent)” without restore snapshot.")
        case .failed:
            break
        }

        let tab = TabState(
            workspaceID: workspace.id,
            filePath: file.path,
            title: file.lastPathComponent,
            kind: .pdf,
            orderIndex: tabs.count,
            isForeignFile: true,
            isOpenedFromMissingOriginalCache: false,
            foreignCacheEntry: cacheEntry
        )
        tabs.append(tab)
        newPDFTabIDs.insert(tab.id)
        activateTab(tab.id)
        persistTabsAndUI()
    }

    func isURLInsideWorkspaceFolder(_ fileURL: URL, rootURL: URL) -> Bool {
        WorkspaceScopeGate.isInsideWorkspace(fileURL: fileURL, workspaceRootURL: rootURL)
    }

    func unloadCachedResources(for tabID: UUID) {
        cancelFreeTextEditing(for: tabID)
        cancelImageObjectEditing(for: tabID)
        cleanPDFSnapshots.removeValue(forKey: tabID)
        textBoxController.select(nil, in: tabID)
        pdfRecognizedPages.removeValue(forKey: tabID)
        pdfOCRRevisions.removeValue(forKey: tabID)
        epubSearchReveals.removeValue(forKey: tabID)
        pdfDocuments.removeValue(forKey: tabID)
        newPDFTabIDs.remove(tabID)
        pdfRedactions.removeValue(forKey: tabID)
        epubDocuments.removeValue(forKey: tabID)
        epubChapterIndices.removeValue(forKey: tabID)
        tabHistories.removeValue(forKey: tabID)
        pdfRevisions.removeValue(forKey: tabID)
        pdfAnnotationRevisions.removeValue(forKey: tabID)
        pdfZoomRevisions.removeValue(forKey: tabID)
        pdfFitRevisions.removeValue(forKey: tabID)
        pdfFitWidthRevisions.removeValue(forKey: tabID)
        pdfFitHeightRevisions.removeValue(forKey: tabID)
        pdfFitMetricsByTab.removeValue(forKey: tabID)
        recentTabIDs.removeAll { $0 == tabID }
        pdfUndoManagers.removeValue(forKey: tabID)
        markdownTexts.removeValue(forKey: tabID)
        pdfDirtyTabs.remove(tabID)
        markdownDirtyTabs.remove(tabID)
        autosaveTasks.removeValue(forKey: tabID)?.cancel()
        if let tab = tabs.first(where: { $0.id == tabID }),
           tab.kind == .markdown,
           isTabInsideWorkspace(tab) {
            activeLinkIndex?.updateFile(at: tab.fileURL, overrideMarkdownText: markdownTexts[tabID])
            markdownAssetRevision += 1
        }
        documentVersions.removeValue(forKey: tabID)
        documentLoadErrors.removeValue(forKey: tabID)
        documentSaveErrors.removeValue(forKey: tabID)
        documentConflicts.remove(tabID)
        imageRotations.removeValue(forKey: tabID)
        if let tempFolder = untitledAssetFolders.removeValue(forKey: tabID) {
            try? FileManager.default.removeItem(at: tempFolder)
        }
        untitledPastedImages.removeValue(forKey: tabID)
    }

    @discardableResult
    public func openUntitledMarkdownTab(title: String = "Untitled.md", initialText: String = "") -> TabState {
        if isWorkspaceAutoOpenActive { becomeIndependentWindow() }
        let tabID = UUID()
        let tab = TabState(
            id: tabID,
            workspaceID: workspace.id,
            filePath: "previewpp://untitled/\(tabID.uuidString).md",
            title: title,
            kind: .markdown,
            orderIndex: tabs.count
        )
        markdownTexts[tabID] = initialText
        tabs.append(tab)
        activateTab(tabID)
        persistTabsAndUI()
        return tab
    }

    public func loadDocumentIfNeeded(for tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              documentLoadErrors[tabID] == nil else { return }
        if tab.isUntitled {
            if markdownTexts[tabID] == nil { markdownTexts[tabID] = "" }
            return
        }
        do {
            switch tab.kind {
            case .pdf:
                guard pdfDocuments[tabID] == nil else { return }
                if tab.isOpenedFromMissingOriginalCache {
                    guard let cacheURL = coordinator.foreignFileCache.cacheFileURL(for: tab.foreignCacheEntry) else {
                        throw DocumentFileError.missing
                    }
                    let document = try coordinator.pdfEngine.openDocument(at: cacheURL)
                    pdfDocuments[tabID] = document
                    pdfRevisions[tabID] = 0
                    documentVersions.removeValue(forKey: tabID)
                    captureCleanPDFSnapshot(for: tabID)
                    showStatus("Opened “\(tab.title)” — original file not found, opened from session cache")
                } else {
                    let (document, version) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                        try coordinator.pdfEngine.openDocument(at: tab.fileURL)
                    }
                    pdfDocuments[tabID] = document
                    pdfRevisions[tabID] = 0
                    documentVersions[tabID] = version
                    captureCleanPDFSnapshot(for: tabID)
                }
            case .markdown:
                guard markdownTexts[tabID] == nil else { return }
                let (content, version) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                    try coordinator.fileSystem.readMarkdown(at: tab.fileURL)
                }
                markdownTexts[tabID] = content
                documentVersions[tabID] = version
            case .epub:
                guard epubDocuments[tabID] == nil else { return }
                epubDocuments[tabID] = try coordinator.epubEngine.openEPUB(at: tab.fileURL)
            case .image, .graph, .unsupported:
                break
            }
        } catch {
            documentLoadErrors[tabID] = error.localizedDescription
            showStatus("Could not open \(tab.title). \(error.localizedDescription)")
        }
    }

    public func reloadDocument(_ tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        if markdownDirtyTabs.contains(tabID) || pdfDirtyTabs.contains(tabID) {
            let alert = NSAlert()
            alert.messageText = "Reload “\(tab.title)” from disk?"
            alert.informativeText = "This discards the unsaved changes in this tab."
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: "Reload")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        // Verify the replacement can be read before releasing the open document.
        do {
            switch tab.kind {
            case .pdf:
                let (document, version) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                    try coordinator.pdfEngine.openDocument(at: tab.fileURL)
                }
                unloadCachedResources(for: tabID)
                pdfDocuments[tabID] = document
                documentVersions[tabID] = version
                captureCleanPDFSnapshot(for: tabID)
            case .markdown:
                let (content, version) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                    try coordinator.fileSystem.readMarkdown(at: tab.fileURL)
                }
                unloadCachedResources(for: tabID)
                markdownTexts[tabID] = content
                documentVersions[tabID] = version
                markdownController(for: tabID).resetUndoHistory()
            default:
                unloadCachedResources(for: tabID)
                loadDocumentIfNeeded(for: tabID)
            }
        } catch {
            showStatus("Could not reload \(tab.title). \(error.localizedDescription)", duration: 6)
        }
    }

    public func createUntitledMarkdownNote() {
        if isWorkspaceAutoOpenActive { becomeIndependentWindow() }
        createNewMarkdownNote()
    }

    public func presentNewDocumentPopup() {
        if isWorkspaceAutoOpenActive {
            becomeIndependentWindow()
        }
        preferredNewDocumentType = .markdown
        pendingNewDocumentDirectory = nil
        pendingNewDocumentName = ""
        isNewDocumentSheetPresented = true
    }

    public func createNewMarkdownNote(named title: String = "Untitled") {
        let overrideDir = pendingNewDocumentDirectory
        pendingNewDocumentDirectory = nil
        guard let targetDir = overrideDir ?? selectedNoteFolder ?? resolveOrPromptSaveDirectory(message: "Choose a folder to save your new Markdown note") else {
            return
        }
        do {
            let noteURL = try coordinator.fileSystem.createMarkdownNote(named: title, in: targetDir)
            refreshFileTree()
            openFile(noteURL, inNewTab: true, allowOutsideWorkspacePrompt: workspace.rootURL != nil)
        } catch {
            if FileSystemService.isPermissionDenied(error),
               let grantedDir = LocationPermissionPrompter.shared.requestAccessIfNeeded(
                for: targetDir,
                isDirectory: true,
                reason: "Saving new Markdown note in “\(targetDir.lastPathComponent)”",
                forcePrompt: true
               ),
               let noteURL = try? coordinator.fileSystem.createMarkdownNote(named: title, in: grantedDir) {
                refreshFileTree()
                openFile(noteURL, inNewTab: true, allowOutsideWorkspacePrompt: workspace.rootURL != nil)
                return
            }
            showStatus("Failed to create note: \(error.localizedDescription)")
        }
    }

    public func createNewPDFDocument(named title: String = "Untitled", style: PDFBlankPageStyle = .blank) {
        let overrideDir = pendingNewDocumentDirectory
        pendingNewDocumentDirectory = nil
        guard let targetDir = overrideDir ?? resolveOrPromptSaveDirectory(message: "Choose a folder to save your new PDF") else {
            return
        }
        do {
            let pdfURL = coordinator.fileSystem.uniqueDocumentURL(named: title, extension: "pdf", in: targetDir)
            let doc = PDFDocument()
            try coordinator.pdfEngine.addPage(style: style, in: doc)
            try coordinator.pdfEngine.save(doc, to: pdfURL)
            refreshFileTree()
            openFile(pdfURL, inNewTab: true, allowOutsideWorkspacePrompt: workspace.rootURL != nil)
        } catch {
            if FileSystemService.isPermissionDenied(error),
               let grantedDir = LocationPermissionPrompter.shared.requestAccessIfNeeded(
                for: targetDir,
                isDirectory: true,
                reason: "Saving new PDF in “\(targetDir.lastPathComponent)”",
                forcePrompt: true
               ) {
                let pdfURL = coordinator.fileSystem.uniqueDocumentURL(named: title, extension: "pdf", in: grantedDir)
                let doc = PDFDocument()
                if (try? coordinator.pdfEngine.addPage(style: style, in: doc)) != nil,
                   (try? coordinator.pdfEngine.save(doc, to: pdfURL)) != nil {
                    refreshFileTree()
                    openFile(pdfURL, inNewTab: true, allowOutsideWorkspacePrompt: workspace.rootURL != nil)
                    return
                }
            }
            showStatus("Failed to create PDF: \(error.localizedDescription)")
        }
    }

    var selectedNoteFolder: URL? {
        visibleSidebarNodePaths().lazy
            .filter { self.selectedSidebarPaths.contains($0) }
            .compactMap { path -> URL? in
                let url = URL(fileURLWithPath: path)
                return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? url : nil
            }
            .first
    }

    private func resolveOrPromptSaveDirectory(message: String) -> URL? {
        if let root = workspace.rootURL {
            return root
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Folder"
        panel.message = message
        guard panel.runModal() == .OK, let chosen = panel.url else { return nil }
        return chosen
    }

    public func openFilePanel() {
        if isWorkspaceAutoOpenActive {
            becomeIndependentWindow()
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Open"
        panel.message = "Open PDF, Markdown, or image files"
        var types: [UTType] = [.pdf, .image, .plainText]
        if let mdType = UTType(filenameExtension: "md") {
            types.append(mdType)
        }
        if let markdownType = UTType(filenameExtension: "markdown") {
            types.append(markdownType)
        }
        if let epubType = UTType(filenameExtension: "epub") {
            types.append(epubType)
        }
        panel.allowedContentTypes = types
        if let root = workspace.rootURL {
            panel.directoryURL = root
        }
        if panel.runModal() == .OK {
            if coordinator.openFilesWithWorkspaceChoice(panel.urls, from: self) { return }
            for (idx, url) in panel.urls.enumerated() {
                openFile(url, inNewTab: idx > 0)
            }
        }
    }

    public func openFolderPanel() {
        cancelWorkspaceAutoOpen()
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Open Workspace"
        panel.message = (!coordinator.isPersistedWorkspace(workspace.id) || isTemporaryWindow)
            ? "Choose a folder to open as an optional workspace"
            : "Choose the folder for workspace “\(workspace.name)”"
        if let root = workspace.rootURL {
            panel.directoryURL = root
        }
        if panel.runModal() == .OK, let url = panel.url {
            setWorkspaceFolder(url)
            showStatus("Workspace folder set to \(url.lastPathComponent)")
        }
    }

    func loadDocumentsForPanes() {
        for pane in panes {
            if let tabID = pane.tabID {
                loadDocumentIfNeeded(for: tabID)
            }
        }
    }
}
