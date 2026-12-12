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

    func isDocumentDirty(_ tabID: UUID) -> Bool {
        pdfDirtyTabs.contains(tabID) || markdownDirtyTabs.contains(tabID)
    }

    func scheduleAutosave(_ tabID: UUID) {
        autosaveTasks[tabID]?.cancel()
        autosaveTasks[tabID] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
            guard let self else { return }
            self.autosaveTasks.removeValue(forKey: tabID)
            if self.isDocumentDirty(tabID) { self.saveDocument(tabID) }
        }
    }

    func checkForExternalDocumentChange(_ tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind != .graph,
              let version = documentVersions[tabID] else { return }
        do {
            let current = try DocumentFileVersion.read(at: tab.fileURL)
            if current == version {
                documentConflicts.remove(tabID)
                documentSaveErrors.removeValue(forKey: tabID)
                return
            }
            let isDirty = markdownDirtyTabs.contains(tabID) || pdfDirtyTabs.contains(tabID)
            if let current, !isDirty {
                switch tab.kind {
                case .pdf:
                    let (document, verified) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                        try coordinator.pdfEngine.openDocument(at: tab.fileURL)
                    }
                    cancelFreeTextEditing(for: tabID)
                    pdfDocuments[tabID] = document
                    documentVersions[tabID] = verified
                    pdfRevisions[tabID, default: 0] += 1
                    documentConflicts.remove(tabID)
                    documentSaveErrors.removeValue(forKey: tabID)
                    showStatus("Reloaded “\(tab.title)” from disk")
                    return
                case .markdown:
                    let (content, verified) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                        try coordinator.fileSystem.readMarkdown(at: tab.fileURL)
                    }
                    markdownTexts[tabID] = content
                    documentVersions[tabID] = verified
                    markdownController(for: tabID).resetUndoHistory()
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
        if activeFreeTextSession?.tabID == tabID { finishFreeTextEditing() }
        _ = saveDocument(tabID)
    }

    @discardableResult
    func saveDocument(_ tabID: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return false }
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
        case .markdown:
            guard let content = markdownTexts[tab.id] else { throw CocoaError(.fileWriteUnknown) }
            try content.write(to: url, atomically: true, encoding: .utf8)
        default:
            throw CocoaError(.fileWriteUnsupportedScheme)
        }
    }

    private func finishSave(_ tabID: UUID, version: DocumentFileVersion) {
        documentVersions[tabID] = version
        if pdfDirtyTabs.contains(tabID) { pdfOCRRevisions[tabID, default: 0] += 1 }
        pdfDirtyTabs.remove(tabID)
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
        let panel = NSSavePanel()
        panel.directoryURL = tab.fileURL.deletingLastPathComponent()
        switch tab.kind {
        case .pdf:
            guard pdfDocuments[tab.id]?.isLocked == false else { return false }
            panel.allowedContentTypes = [.pdf]
        case .markdown:
            guard markdownTexts[tab.id] != nil else { return false }
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        default:
            return false
        }
        panel.nameFieldStringValue = tab.title
        guard panel.runModal() == .OK, let destination = panel.url?.resolvingSymlinksInPath() else { return false }
        let source = tab.fileURL.resolvingSymlinksInPath()
        if destination.path == source.path {
            return saveDocument(tab.id)
        }
        guard !tabs.contains(where: {
            $0.id != tab.id && $0.fileURL.resolvingSymlinksInPath().path == destination.path
        }) else {
            showStatus("That file is already open in another tab.", duration: 6)
            return false
        }

        do {
            try writeDocument(tab, to: destination)
            guard let version = try DocumentFileVersion.read(at: destination),
                  let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return false }
            tabs[index].filePath = destination.path
            tabs[index].title = destination.lastPathComponent
            finishSave(tab.id, version: version)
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
}
