import AppKit
import PDFKit
import PreviewCore
import PreviewMarkdown
import UniformTypeIdentifiers

extension WorkspaceSessionController {
    var hasDirtyDocuments: Bool {
        !markdownDirtyTabs.isEmpty || !pdfDirtyTabs.isEmpty
    }

    func flushAutosaves() -> Bool {
        var succeeded = true
        for tab in tabs where isDocumentDirty(tab.id) {
            if !saveDocument(tab.id) { succeeded = false }
        }
        return succeeded
    }

    /// Before the window closes or the app quits. Text still being typed in a text box counts too.
    func finishEditingAndSave() -> Bool {
        if let tabID = activeFreeTextSession?.tabID { commitPendingEdits(for: tabID) }
        if let tabID = imageObjectController.activeSession?.tabID { commitPendingEdits(for: tabID) }
        return flushAutosaves()
    }

    func isDocumentDirty(_ tabID: UUID) -> Bool {
        pdfDirtyTabs.contains(tabID) || markdownDirtyTabs.contains(tabID)
    }

    /// Saves a document that just left the screen, once the next tab has drawn.
    func saveAfterSwitchingAway(from tabID: UUID) {
        guard !requiresSaveAs(for: tabID) else {
            saveDocument(tabID)
            return
        }
        scheduleAutosave(tabID, after: .milliseconds(150))
    }

    func scheduleAutosave(_ tabID: UUID, after delay: Duration = .seconds(1)) {
        if tabs.first(where: { $0.id == tabID })?.isUntitled == true { return }
        autosaveTasks[tabID]?.cancel()
        autosaveTasks[tabID] = Task { [weak self] in
            do { try await Task.sleep(for: delay) }
            catch { return }
            guard let self else { return }
            self.autosaveTasks.removeValue(forKey: tabID)
            if self.isDocumentDirty(tabID) { self.saveDocument(tabID, isAutosave: true) }
        }
    }

    func checkForExternalDocumentChange(_ tabID: UUID) {
        // Reads the original's own file only when it has no tab here.
        if translations[tabID] != nil || documentTranslations[tabID] != nil { return refreshTranslation(tabID) }
        guard let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind.isFile,
              !tab.isUntitled,
              let version = documentVersions[tabID] else { return }
        do {
            // This runs on every tab switch. Hash the file only when its metadata has moved on:
            // reading a large PDF from end to end just to open its tab stalls the window.
            var current = try DocumentFileVersion.read(at: tab.fileURL, includeDigest: false)
            if current != version { current = current?.withComputedDigest(at: tab.fileURL) }
            if current == version {
                documentConflicts.remove(tabID)
                documentSaveErrors.removeValue(forKey: tabID)
                return
            }
            // Text still being typed in a text box is a change too. Loading the file again would throw it away.
            commitPendingEdits(for: tabID)
            let isDirty = markdownDirtyTabs.contains(tabID) || pdfDirtyTabs.contains(tabID)
            if let current, !isDirty {
                switch tab.kind {
                case .pdf:
                    let (document, verified) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                        try coordinator.pdfEngine.openDocument(at: tab.fileURL)
                    }
                    cancelFreeTextEditing(for: tabID)
                    cancelImageObjectEditing(for: tabID)
                    if let previous = pdfDocuments[tabID] {
                        recordPDFReload(for: tabID, replacing: previous)
                    }
                    pdfDocuments[tabID] = document
                    documentVersions[tabID] = verified
                    captureCleanPDFSnapshot(for: tabID)
                    pdfRevisions[tabID, default: 0] += 1
                    documentConflicts.remove(tabID)
                    documentSaveErrors.removeValue(forKey: tabID)
                    showStatus("Reloaded “\(tab.title)” from disk")
                    return
                case .rtf:
                    loadRTF(tab, replacing: true)
                    return
                case .markdown, .text, .json:
                    let (content, verified) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                        try coordinator.fileSystem.readMarkdown(at: tab.fileURL)
                    }
                    if let old = markdownTexts[tabID] {
                        markdownControllers[tabID]?.recordDetachedEdit(from: old, to: content)
                    }
                    markdownTexts[tabID] = content
                    documentVersions[tabID] = verified
                    documentConflicts.remove(tabID)
                    documentSaveErrors.removeValue(forKey: tabID)
                    showStatus("Reloaded “\(tab.title)” from disk")
                    return
                default:
                    documentVersions[tabID] = current
                    documentConflicts.remove(tabID)
                    documentSaveErrors.removeValue(forKey: tabID)
                    return
                }
            }
            guard !documentConflicts.contains(tabID) else { return }
            documentConflicts.insert(tabID)
            let problem = current == nil ? DocumentFileError.missing : DocumentFileError.changed
            documentSaveErrors[tabID] = problem.localizedDescription
        } catch {
            // A transient read error will be reported if a save fails.
        }
    }

    public func saveActiveDocument() {
        guard let tabID = activeTab?.id else { return }
        if activeTab?.kind == .image { return saveImageRotation() }
        if activeFreeTextSession?.tabID == tabID { finishFreeTextEditing() }
        // Autosave has usually been here first. Writing the same file again would only give it a new date.
        guard isDocumentDirty(tabID) || requiresSaveAs(for: tabID) || documentConflicts.contains(tabID) else {
            showStatus("Saved")
            return
        }
        let namesItself = requiresSaveAs(for: tabID)
        if saveDocument(tabID), !namesItself { showStatus("Saved") }
    }

    var canSaveActiveDocument: Bool {
        guard let tab = activeTab else { return false }
        return switch tab.kind {
        case .pdf: pdfDocuments[tab.id]?.isLocked == false
        case .rtf: canEditActiveRTF
        case .markdown, .text, .json: true
        case .image: canEditActiveImage && isImageTurned(tab.id)
        case .epub, .graph, .translation, .unsupported: false
        }
    }

    public func requiresSaveAs(for tabID: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        return tab.isUntitled || tab.isOpenedFromMissingOriginalCache
    }

    @discardableResult
    func saveDocument(_ tabID: UUID, isAutosave: Bool = false) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        if tab.isUntitled || tab.isOpenedFromMissingOriginalCache {
            return saveDocumentAs(tab)
        }
        guard let version = documentVersions[tabID] else { return false }

        do {
            let (_, saved) = try version.replacing(at: tab.fileURL) { url in
                try writeDocument(tab, to: url, replacing: version)
            }
            finishSave(tabID, version: saved)
            return true
        } catch {
            if let fileError = error as? DocumentFileError, fileError == .changed || fileError == .missing {
                documentConflicts.insert(tabID)
            }
            if isAutosave, case DocumentFileError.saveInProgress = error {
                // Updating links after a rename saves many notes in a row, each in milliseconds.
                scheduleAutosave(tabID, after: .milliseconds(100))
                return false
            }
            let message = "Could not save \(tab.title). \(error.localizedDescription)"
            documentSaveErrors[tabID] = message
            showStatus(message, duration: 6)
            return false
        }
    }

    @discardableResult
    public func forceSaveDocument(_ tabID: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        if activeFreeTextSession?.tabID == tabID { finishFreeTextEditing() }

        do {
            let (_, saved) = try DocumentFileVersion.overwrite(at: tab.fileURL) { url in
                try writeDocument(tab, to: url, replacing: nil)
            }
            finishSave(tabID, version: saved)
            showStatus("Saved \(tab.title) (overwrote disk changes)")
            return true
        } catch {
            let message = "Could not save \(tab.title). \(error.localizedDescription)"
            documentSaveErrors[tabID] = message
            showStatus(message, duration: 6)
            return false
        }
    }

    private func writeDocument(_ tab: TabState, to url: URL, replacing version: DocumentFileVersion? = nil) throws {
        switch tab.kind {
        case .pdf:
            guard let doc = pdfDocuments[tab.id], !doc.isLocked else { throw CocoaError(.fileWriteUnknown) }
            try coordinator.pdfEngine.save(doc, to: url) {
                if let version, try DocumentFileVersion.read(at: url) != version {
                    throw DocumentFileError.changed
                }
            }
        case .rtf:
            guard let document = rtfDocuments[tab.id] else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.replaceContents(of: url, with: document.data())
        case .markdown, .text, .json:
            guard let content = markdownTexts[tab.id] else { throw CocoaError(.fileWriteUnknown) }
            try AppCoordinator.replaceText(ofNoteAt: url, with: content)
        default:
            throw CocoaError(.fileWriteUnsupportedScheme)
        }
    }

    private func finishSave(_ tabID: UUID, version: DocumentFileVersion) {
        documentVersions[tabID] = version
        if pdfDirtyTabs.contains(tabID) { pdfOCRRevisions[tabID, default: 0] += 1 }
        pdfDirtyTabs.remove(tabID)
        captureCleanPDFSnapshot(for: tabID)
        markdownDirtyTabs.remove(tabID)
        documentSaveErrors.removeValue(forKey: tabID)
        documentConflicts.remove(tabID)
        autosaveTasks.removeValue(forKey: tabID)?.cancel()
        if let tab = tabs.first(where: { $0.id == tabID }),
           tab.kind == .markdown,
           isTabInsideWorkspace(tab) {
            activeLinkIndex?.updateFile(at: tab.fileURL, overrideMarkdownText: markdownTexts[tabID])
        }
    }

    public func saveActiveDocumentAs() {
        guard let tab = activeTab else { return }
        _ = saveDocumentAs(tab)
    }

    public func saveDocumentAs(tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        _ = saveDocumentAs(tab)
    }

    private func saveDocumentAs(_ tab: TabState) -> Bool {
        if activeFreeTextSession?.tabID == tab.id { finishFreeTextEditing() }
        if let onRequestSaveAsURL {
            guard let destination = onRequestSaveAsURL(tab)?.resolvingSymlinksInPath() else { return false }
            return saveDocumentAs(tab, to: destination)
        }
        let panel = NSSavePanel()
        if !tab.isUntitled {
            panel.directoryURL = tab.fileURL.deletingLastPathComponent()
        }
        switch tab.kind {
        case .pdf:
            guard pdfDocuments[tab.id]?.isLocked == false else { return false }
            panel.allowedContentTypes = [.pdf]
        case .rtf:
            guard rtfDocuments[tab.id] != nil else { return false }
            panel.allowedContentTypes = [.rtf]
        case .markdown, .text, .json:
            guard markdownTexts[tab.id] != nil else { return false }
            let ext = tab.kind == .json ? "json" : (tab.kind == .text ? tab.fileURL.pathExtension : "md")
            panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]
        default:
            return false
        }
        panel.nameFieldStringValue = tab.title
        guard panel.runModal() == .OK, let destination = panel.url?.resolvingSymlinksInPath() else { return false }
        return saveDocumentAs(tab, to: destination)
    }

    @discardableResult
    public func saveUntitledMarkdownTab(_ tabID: UUID, to destination: URL) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        return saveDocumentAs(tab, to: destination.resolvingSymlinksInPath())
    }

    private func saveDocumentAs(_ tab: TabState, to destination: URL) -> Bool {
        let source = tab.fileURL.resolvingSymlinksInPath()
        if !tab.isUntitled && !tab.isOpenedFromMissingOriginalCache && destination.path == source.path {
            return saveDocument(tab.id)
        }
        guard !tabs.contains(where: {
            $0.id != tab.id && !$0.isUntitled && $0.fileURL.resolvingSymlinksInPath().path == destination.path
        }) else {
            showStatus("That file is already open in another tab.", duration: 6)
            return false
        }

        do {
            if tab.kind == .markdown, tab.isUntitled {
                try migrateUntitledAttachmentsAndWriteMarkdown(tabID: tab.id, to: destination)
            } else {
                try writeDocument(tab, to: destination)
            }
            guard let version = try DocumentFileVersion.read(at: destination),
                  let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return false }
            tabs[index].filePath = destination.path
            tabs[index].title = destination.lastPathComponent
            tabs[index].isOpenedFromMissingOriginalCache = false
            if let untitledWidth = untitledMarkdownContentWidths.removeValue(forKey: tab.id) {
                setMarkdownContentWidth(untitledWidth, for: tab.id)
            }
            finishSave(tab.id, version: version)
            markdownAssetRevision += 1
            refreshFileTree()
            persistTabsAndUI()
            showStatus("Saved as \(destination.lastPathComponent)")
            return true
        } catch {
            let message = "Save As failed. \(error.localizedDescription)"
            documentSaveErrors[tab.id] = message
            showStatus(message, duration: 6)
            return false
        }
    }

    private func migrateUntitledAttachmentsAndWriteMarkdown(tabID: UUID, to destination: URL) throws {
        var content = markdownTexts[tabID] ?? ""
        let pending = untitledPastedImages[tabID] ?? []
        if !pending.isEmpty {
            let settings = coordinator.appSettings
            let destFolder = coordinator.fileSystem.markdownImagePasteFolderURL(
                for: destination,
                mode: settings.imagePasteFolderMode,
                customFolderName: settings.customAttachmentFolderName,
                workspaceRootURL: workspace.rootURL
            )
            try FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)

            var movedPairs: [(from: URL, to: URL)] = []
            do {
                for item in pending {
                    guard FileManager.default.fileExists(atPath: item.tempURL.path) else { continue }
                    let stem = item.tempURL.deletingPathExtension().lastPathComponent
                    let ext = item.tempURL.pathExtension
                    let target = coordinator.fileSystem.uniqueImagePasteURL(stem: stem, extension: ext, in: destFolder)
                    try FileManager.default.moveItem(at: item.tempURL, to: target)
                    movedPairs.append((from: item.tempURL, to: target))

                    let newLink = coordinator.fileSystem.formatStandardMarkdownImageLink(to: target, from: destination)
                    let oldLink = "![image](\(item.linkTarget))"
                    content = content.replacingOccurrences(of: oldLink, with: newLink)
                }
                try content.write(to: destination, atomically: true, encoding: .utf8)
            } catch {
                for pair in movedPairs.reversed() {
                    try? FileManager.default.moveItem(at: pair.to, to: pair.from)
                }
                throw error
            }
        } else {
            try content.write(to: destination, atomically: true, encoding: .utf8)
        }

        if let old = markdownTexts[tabID] {
            markdownControllers[tabID]?.recordDetachedEdit(from: old, to: content)
        }
        markdownTexts[tabID] = content
        untitledPastedImages.removeValue(forKey: tabID)
        if let tempFolder = untitledAssetFolders.removeValue(forKey: tabID) {
            try? FileManager.default.removeItem(at: tempFolder)
        }
    }
}
