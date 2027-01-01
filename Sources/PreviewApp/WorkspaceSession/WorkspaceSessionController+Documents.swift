import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewMarkdown
import PreviewPDF
import UniformTypeIdentifiers

extension WorkspaceSessionController {
    public func openFile(
        _ url: URL,
        inNewTab: Bool = false,
        allowOutsideWorkspacePrompt: Bool = true,
        targetPaneID: UUID? = nil
    ) {
        leaveWorkspaceAutoOpen()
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
        defer {
            if tabs.contains(where: { $0.filePath == standardized.path }) { coordinator.noteRecentDocument(standardized) }
        }

        // If inside a persistent folder workspace (not a group or temporary window),
        // opening a file outside that folder prompts whether to leave or add persistently.
        if allowOutsideWorkspacePrompt,
           activeGroup == nil,
           !isTemporaryWindow,
           let rootURL = workspace.rootURL,
           !isURLInsideWorkspaceFolder(standardized, rootURL: rootURL),
           !externalFilePaths.contains(standardized.path),
           pod(listing: standardized) == nil {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "“\(standardized.lastPathComponent)” is outside “\(workspace.name)”"
            alert.informativeText = """
            This file is outside the current workspace folder:
            \(standardized.path)

            Would you like to leave this workspace and open it in a Solo window, or add it persistently to “\(workspace.name)”?
            """
            alert.addButton(withTitle: "Leave workspace and open this Solo")
            alert.addButton(withTitle: "Add this persistently to workspace")
            alert.addButton(withTitle: "Cancel")

            switch alert.runModal() {
            case .alertFirstButtonReturn:
                coordinator.openFileIndependently(standardized)
                return
            case .alertSecondButtonReturn:
                coordinator.saveOrWarn("Could not add \(standardized.lastPathComponent) to “\(workspace.name)”.", in: self) {
                    try coordinator.store.addExternalFilePath(standardized.path, to: workspace.id)
                }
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

        let visibleSplitPanes = panes
        if visibleSplitPanes.count > 1 {
            openFileInSplitLayout(
                standardized,
                kind: kind,
                inNewTab: inNewTab,
                targetPaneID: targetPaneID,
                visibleSplitPanes: visibleSplitPanes
            )
            return
        }

        if let existing = tabs.first(where: { $0.filePath == standardized.path }) {
            selectTab(existing.id)
            return
        }

        // A regular open can reuse a clean standalone tab. Split members stay paired, and a pinned tab keeps its file.
        if !inNewTab,
           let activeIdx = activeTabIndex, tabs[activeIdx].splitGroupID == nil, !tabs[activeIdx].isPinned {
            let oldTab = tabs[activeIdx]
            commitPendingEdits(for: oldTab.id)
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

    private func openFileInSplitLayout(
        _ standardized: URL,
        kind: DocumentKind,
        inNewTab: Bool,
        targetPaneID: UUID?,
        visibleSplitPanes: [SplitPaneState]
    ) {
        let activeGroupID = activeTab?.splitGroupID
        let visibleSplitTabs = visibleSplitPanes.compactMap { pane in
            tabs.first(where: { $0.id == pane.tabID })
        }
        let targetTab = targetPaneID.flatMap { id in visibleSplitTabs.first(where: { $0.id == id }) }
            ?? visibleSplitTabs.first(where: { $0.id == uiState.focusedPaneID })
            ?? visibleSplitTabs.first(where: { $0.id == activeTab?.id })
            ?? visibleSplitTabs.first

        if inNewTab {
            let groupLastIndex = activeGroupID.flatMap { gid in
                tabs.lastIndex(where: { $0.splitGroupID == gid })
            }
            let insertIndex = (groupLastIndex ?? (tabs.count - 1)) + 1
            let tab = TabState(
                workspaceID: workspace.id,
                filePath: standardized.path,
                title: standardized.lastPathComponent,
                kind: kind,
                orderIndex: insertIndex
            )
            tabs.insert(tab, at: insertIndex)
            for idx in tabs.indices {
                tabs[idx].orderIndex = idx
            }
            if kind == .pdf { newPDFTabIDs.insert(tab.id) }
            activateTab(tab.id)
            persistTabsAndUI()
            return
        }

        let targetCanonical = WorkspaceScopeGate.resolveCanonicalURL(standardized).path
        if let targetTab,
           WorkspaceScopeGate.resolveCanonicalURL(targetTab.fileURL).path == targetCanonical {
            focusPane(targetTab.id)
            return
        }

        if let otherTab = visibleSplitTabs.first(where: {
            $0.id != targetTab?.id && WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == targetCanonical
        }) {
            focusPane(otherTab.id)
            return
        }

        guard let targetTab else { return }
        replaceSplitPaneTab(targetTab.id, with: standardized, kind: kind)
    }

    func replaceSplitPaneTab(
        _ targetTabID: UUID,
        with url: URL,
        kind: DocumentKind,
        isForeignFile: Bool = false,
        foreignCacheEntry: ForeignFileCacheEntry? = nil
    ) {
        autosaveBeforeReplacingTab(targetTabID)
        guard let targetIdx = tabs.firstIndex(where: { $0.id == targetTabID }) else { return }

        ensureHistoryInitialized(for: targetTabID)
        updateEPUBHistorySpot(for: targetTabID)
        var history = tabHistories[targetTabID] ?? NavigationHistoryStack()
        if let outgoing = initialNavigationLocation(for: targetTabID) {
            history.visit(outgoing)
        }

        let oldTab = tabs[targetIdx]
        flushPendingEPUBStateSaves(for: oldTab.id)
        unloadCachedResources(for: oldTab.id)
        forgetMarkdownView(for: oldTab.id)
        tabHistories.removeValue(forKey: oldTab.id)

        let replacement = TabState(
            workspaceID: workspace.id,
            filePath: url.path,
            title: url.lastPathComponent,
            kind: kind,
            isPinned: oldTab.isPinned,
            orderIndex: oldTab.orderIndex,
            splitGroupID: oldTab.splitGroupID,
            splitWeight: oldTab.splitWeight,
            isForeignFile: isForeignFile,
            isOpenedFromMissingOriginalCache: false,
            foreignCacheEntry: foreignCacheEntry
        )
        tabs[targetIdx] = replacement
        if preferredLeadingPaneID == oldTab.id {
            preferredLeadingPaneID = replacement.id
        }

        let incoming = NavigationLocation(
            filePath: url.path,
            pageIndex: kind == .pdf ? 0 : nil,
            chapterIndex: kind == .epub ? 0 : nil,
            cursorLocation: kind.isEditableText ? 0 : nil
        )
        history.visit(incoming)
        tabHistories[replacement.id] = history

        if kind == .pdf { newPDFTabIDs.insert(replacement.id) }
        uiState.focusedPaneID = replacement.id
        activateTab(replacement.id)
        uiState.focusedPaneID = replacement.id
        persistTabsAndUI()
    }

    func autosaveBeforeReplacingTab(_ tabID: UUID) {
        if activeFreeTextSession?.tabID == tabID {
            finishFreeTextEditing()
        }
        commitImageObjectEditing(for: tabID)

        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        if tab.isUntitled && tab.kind == .markdown {
            let folder = workspace.rootURL
                ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let destination = fileOps.uniqueURL(forProposedName: "Untitled", extension: "md", in: folder)
            if saveUntitledMarkdownTab(tabID, to: destination),
               let root = workspace.rootURL,
               isURLInsideWorkspaceFolder(destination, rootURL: root) {
                expandAncestors(of: destination)
                refreshFileTree()
                activeLinkIndex?.updateFile(at: destination)
            }
            return
        }

        if isDocumentDirty(tabID)
            || pdfDirtyTabs.contains(tabID)
            || markdownDirtyTabs.contains(tabID)
            || !(pdfRedactions[tabID] ?? []).isEmpty {
            _ = saveDocument(tabID)
        }
    }

    private func cacheForeignPDF(_ file: URL) -> ForeignFileCacheEntry? {
        let sessionID = coordinator.windowKey(for: self)
        switch coordinator.foreignFileCache.cacheFile(file, forSession: sessionID) {
        case .cached(let entry):
            return entry
        case .capExceeded:
            showStatus("Foreign file cache limit reached (500 MB); opened “\(file.lastPathComponent)” without restore snapshot.")
            return nil
        case .failed:
            return nil
        }
    }

    public func receiveDroppedPDF(_ url: URL, targetPaneID: UUID? = nil) {
        leaveWorkspaceAutoOpen()
        let file = url.standardizedFileURL
        guard file.isFileURL, DocumentKind.detect(for: file) == .pdf else { return }

        if activeGroup?.isIndependent != true,
           let root = workspace.rootURL,
           isURLInsideWorkspaceFolder(file, rootURL: root) || pod(listing: file) != nil {
            openFile(
                file,
                inNewTab: targetPaneID == nil,
                allowOutsideWorkspacePrompt: false,
                targetPaneID: targetPaneID
            )
            return
        }

        if activeGroup != nil {
            addFileToActiveGroup(file)
        }

        let visibleSplitPanes = panes
        if let targetPaneID,
           visibleSplitPanes.count > 1,
           visibleSplitPanes.contains(where: { $0.tabID == targetPaneID }) {
            let canonical = WorkspaceScopeGate.resolveCanonicalURL(file).path
            if let existingPaneTab = visibleSplitPanes.compactMap({ pane in
                tabs.first(where: { $0.id == pane.tabID })
            }).first(where: {
                WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical
            }) {
                focusPane(existingPaneTab.id)
                return
            }
            let cacheEntry = cacheForeignPDF(file)
            replaceSplitPaneTab(
                targetPaneID,
                with: file,
                kind: .pdf,
                isForeignFile: true,
                foreignCacheEntry: cacheEntry
            )
            return
        }

        if let existing = tabs.first(where: { $0.filePath == file.path }) {
            selectTab(existing.id)
            return
        }

        let cacheEntry = cacheForeignPDF(file)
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

    func unloadCachedResources(for tabID: UUID, preserveHistory: Bool = false) {
        cancelFreeTextEditing(for: tabID)
        cancelImageObjectEditing(for: tabID)
        pdfSnapshotTasks.removeValue(forKey: tabID)?.cancel()
        digestTasks.removeValue(forKey: tabID)?.cancel()
        cleanPDFSnapshots.removeValue(forKey: tabID)
        textBoxController.select(nil, in: tabID)
        if pdfSearchResult?.request.tabID == tabID { pdfSearchResult = nil }
        if epubFindResult?.scan.tabID == tabID { epubFindResult = nil }
        pdfOCRRevisions.removeValue(forKey: tabID)
        epubSearchReveals.removeValue(forKey: tabID)
        epubSpotRequests.removeValue(forKey: tabID)
        epubTabsOutsideChapters.remove(tabID)
        pdfDocuments.removeValue(forKey: tabID)
        newPDFTabIDs.remove(tabID)
        pdfRedactions.removeValue(forKey: tabID)
        translations.removeValue(forKey: tabID)?.stop()
        documentTranslations.removeValue(forKey: tabID)?.stop()
        epubLoadTasks.removeValue(forKey: tabID)?.cancel()
        epubDocuments.removeValue(forKey: tabID)
        epubChapterIndices.removeValue(forKey: tabID)
        epubBookStates.removeValue(forKey: tabID)
        epubLiveCFIs.removeValue(forKey: tabID)
        epubLiveScrollOffsets.removeValue(forKey: tabID)
        epubLiveScrollRatios.removeValue(forKey: tabID)
        epubAnnotationsByTab.removeValue(forKey: tabID)
        clearEPUBSelection(for: tabID)
        epubSelectionReaders.removeValue(forKey: tabID)
        if !preserveHistory {
            tabHistories.removeValue(forKey: tabID)
        }
        pdfRevisions.removeValue(forKey: tabID)
        pdfAnnotationRevisions.removeValue(forKey: tabID)
        pdfZoomRevisions.removeValue(forKey: tabID)
        pdfDarkPagesRevisions.removeValue(forKey: tabID)
        pdfFitRevisions.removeValue(forKey: tabID)
        pdfFitWidthRevisions.removeValue(forKey: tabID)
        pdfFitHeightRevisions.removeValue(forKey: tabID)
        pdfFitMetricsByTab.removeValue(forKey: tabID)
        recentTabIDs.removeAll { $0 == tabID }
        pdfUndoManagers.removeValue(forKey: tabID)
        rtfLoadTasks.removeValue(forKey: tabID)?.cancel()
        rtfDocuments.removeValue(forKey: tabID)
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
        imageRevisions.removeValue(forKey: tabID)
        if croppingImageTabID == tabID { croppingImageTabID = nil }
        if let tempFolder = untitledAssetFolders.removeValue(forKey: tabID) {
            try? FileManager.default.removeItem(at: tempFolder)
        }
        untitledPastedImages.removeValue(forKey: tabID)
    }

    @discardableResult
    public func openUntitledMarkdownTab(title: String = "Untitled.md", initialText: String = "") -> TabState {
        leaveWorkspaceAutoOpen()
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
                    scheduleCleanPDFSnapshot(for: tabID)
                    showStatus("Opened “\(tab.title)” — original file not found, opened from session cache")
                } else {
                    let (document, version) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                        try coordinator.pdfEngine.openDocument(at: tab.fileURL)
                    }
                    pdfDocuments[tabID] = document
                    pdfRevisions[tabID] = 0
                    documentVersions[tabID] = version
                    scheduleDigestIfNeeded(for: tabID, url: tab.fileURL, version: version)
                    scheduleCleanPDFSnapshot(for: tabID)
                }
            case .rtf:
                loadRTF(tab)
            case .markdown, .text, .json:
                guard markdownTexts[tabID] == nil else { return }
                let (content, version) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                    try coordinator.fileSystem.readMarkdown(at: tab.fileURL)
                }
                markdownTexts[tabID] = content
                documentVersions[tabID] = version
                scheduleDigestIfNeeded(for: tabID, url: tab.fileURL, version: version)
            case .epub:
                restoreEPUBBookStateIfNeeded(for: tabID)
                if let existing = epubDocuments[tabID] {
                    if FileManager.default.fileExists(atPath: existing.rootDirectoryURL.path) {
                        return
                    }
                    epubDocuments.removeValue(forKey: tabID)
                }
                if !coordinator.usesPersistentAppServices {
                    let doc = try coordinator.epubEngine.openEPUB(at: tab.fileURL)
                    epubDocuments[tabID] = doc
                    restoreEPUBBookStateIfNeeded(for: tabID)
                    recordEPUBBookOpened(doc, for: tabID)
                    return
                }
                guard epubLoadTasks[tabID] == nil else { return }
                let fileURL = tab.fileURL
                let title = tab.title
                let engine = coordinator.epubEngine
                epubLoadTasks[tabID] = Task { @MainActor [weak self] in
                    let result = await Task.detached(priority: .userInitiated) {
                        Result { try engine.openEPUB(at: fileURL) }
                    }.value
                    guard !Task.isCancelled, let self else { return }
                    self.epubLoadTasks.removeValue(forKey: tabID)
                    guard self.tabs.contains(where: { $0.id == tabID }) else { return }
                    switch result {
                    case .success(let doc):
                        self.epubDocuments[tabID] = doc
                        self.recordEPUBBookOpened(doc, for: tabID)
                    case .failure(let error):
                        self.documentLoadErrors[tabID] = error.localizedDescription
                        self.showStatus("Could not open \(title). \(error.localizedDescription)")
                    }
                }
            case .image, .graph, .translation, .unsupported:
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
                let previous = pdfDocuments[tabID]
                let history = pdfUndoManagers[tabID]
                unloadCachedResources(for: tabID)
                pdfDocuments[tabID] = document
                pdfUndoManagers[tabID] = history
                if let previous { recordPDFReload(for: tabID, replacing: previous) }
                documentVersions[tabID] = version
                scheduleDigestIfNeeded(for: tabID, url: tab.fileURL, version: version)
                scheduleCleanPDFSnapshot(for: tabID)
            case .rtf:
                loadRTF(tab, replacing: true)
            case .markdown, .text, .json:
                let (content, version) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                    try coordinator.fileSystem.readMarkdown(at: tab.fileURL)
                }
                if let old = markdownTexts[tabID] {
                    markdownControllers[tabID]?.recordDetachedEdit(from: old, to: content)
                }
                unloadCachedResources(for: tabID)
                markdownTexts[tabID] = content
                documentVersions[tabID] = version
                scheduleDigestIfNeeded(for: tabID, url: tab.fileURL, version: version)
            default:
                unloadCachedResources(for: tabID)
                loadDocumentIfNeeded(for: tabID)
            }
        } catch {
            showStatus("Could not reload \(tab.title). \(error.localizedDescription)", duration: 6)
        }
    }

    func scheduleDigestIfNeeded(for tabID: UUID, url: URL, version: DocumentFileVersion) {
        digestTasks.removeValue(forKey: tabID)?.cancel()
        guard !version.hasContentDigest else { return }
        digestTasks[tabID] = Task { @MainActor [weak self] in
            let hashed = await Task.detached(priority: .utility) {
                version.withComputedDigest(at: url)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.digestTasks.removeValue(forKey: tabID)
            if self.documentVersions[tabID] == version {
                self.documentVersions[tabID] = hashed
            }
        }
    }

    public func createUntitledMarkdownNote() {
        leaveWorkspaceAutoOpen()
        createNewMarkdownNote()
    }

    public func presentNewDocumentPopup() {
        leaveWorkspaceAutoOpen()
        presentNewDocumentPanel()
    }

    func presentNewDocumentPanel(_ type: CLINewDocumentType = .markdown, named name: String = "", in directory: URL? = nil) {
        preferredNewDocumentType = type
        pendingNewDocumentDirectory = directory
        pendingNewDocumentName = name
        isQuickOpenPresented = false
        isWorkspaceContentSearchPresented = false
        isWorkspaceSwitcherPresented = false
        shortcutGuideEntries = nil
        if isTabSwitcherPresented { cancelTabSwitcher() }
        isNewDocumentPanelPresented = true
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

    func createNewRTFDocument(named title: String = "Untitled") {
        let directory = pendingNewDocumentDirectory
        pendingNewDocumentDirectory = nil
        guard let target = directory ?? selectedNoteFolder ?? resolveOrPromptSaveDirectory(
            message: "Choose a folder for your rich text document"
        ) else { return }
        do {
            let url = try coordinator.fileSystem.createRTFDocument(named: title, in: target)
            refreshFileTree()
            openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: workspace.rootURL != nil)
        } catch {
            showStatus("Could not create rich text document. \(error.localizedDescription)")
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
                // Opening a Pod selects it, and a new note belongs in the workspace.
                guard self.pod(containing: url) == nil else { return nil }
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

    static var openableTypes: [UTType] {
        var types: [UTType] = [.pdf, .image, .text, .rtf] + DocumentKind.otherTextTypes
        if let mdType = UTType(filenameExtension: "md") {
            types.append(mdType)
        }
        if let markdownType = UTType(filenameExtension: "markdown") {
            types.append(markdownType)
        }
        if let epubType = UTType(filenameExtension: "epub") {
            types.append(epubType)
        }
        return types
    }

    public func openFilePanel() {
        leaveWorkspaceAutoOpen()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Open"
        panel.message = "Open documents or images"
        panel.allowedContentTypes = Self.openableTypes
        if let root = workspace.rootURL {
            panel.directoryURL = root
        }
        if panel.runModal() == .OK {
            openChosenFiles(panel.urls)
        }
    }

    private func openChosenFiles(_ urls: [URL]) {
        if coordinator.openFilesWithWorkspaceChoice(urls, from: self) { return }
        for (idx, url) in urls.enumerated() {
            openFile(url, inNewTab: idx > 0)
        }
    }

    func openRecentDocument(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            showStatus("“\(url.lastPathComponent)” was moved or deleted.")
            coordinator.forgetRecentDocument(url)
            return
        }
        openChosenFiles([url])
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
            guard setWorkspaceFolder(url) else { return }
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
