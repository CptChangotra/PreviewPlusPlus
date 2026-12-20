import Foundation
import PreviewCore

extension WorkspaceSessionController {
    var findExpressionInvalid: Bool {
        do { _ = try DocumentSearchPattern(findQuery, options: findOptions); return false }
        catch { return true }
    }

    public func searchCurrentWorkspaceFiles(query: String) -> [WorkspaceSearchResult] {
        if let scopedFolder = scopedSearchFolderURL {
            return coordinator.fileSystem.searchWorkspaceFiles(
                query: query,
                in: scopedFolder,
                additionalURLs: [],
                kinds: coordinator.appSettings.searchKinds
            )
        }
        if let group = activeGroup {
            let groupURLs = group.filePaths.map { URL(fileURLWithPath: $0) }
            return coordinator.fileSystem.searchWorkspaceFiles(
                query: query,
                in: nil,
                additionalURLs: groupURLs + tabs.map(\.fileURL),
                kinds: coordinator.appSettings.searchKinds
            )
        }
        return coordinator.fileSystem.searchWorkspaceFiles(
            query: query,
            in: workspace.rootURL,
            additionalURLs: tabs.map(\.fileURL) + externalFilePaths.map { URL(fileURLWithPath: $0) },
            kinds: coordinator.appSettings.searchKinds
        )
    }

    func workspaceContentSearchScope() -> (URL?, [URL], [URL: String]) {
        let group = activeGroup
        let root = group == nil ? workspace.rootURL : nil
        let additional = (group?.filePaths ?? externalFilePaths).map { URL(fileURLWithPath: $0) }
        var buffers: [URL: String] = [:]
        for tab in tabs where tab.kind.isEditableText {
            buffers[tab.fileURL] = rtfDocuments[tab.id]?.text ?? markdownTexts[tab.id]
        }
        return (root, tabs.map(\.fileURL) + additional, buffers)
    }

    func openWorkspaceContentMatch(_ match: WorkspaceContentMatch, query: String, inNewTab: Bool? = nil) {
        let shouldOpenInNewTab = inNewTab ?? (panes.count <= 1)
        if match.file.url.isFileURL {
            openFile(match.file.url, inNewTab: shouldOpenInNewTab, allowOutsideWorkspacePrompt: false)
        } else if let existing = tabs.first(where: { $0.isUntitled && $0.fileURL == match.file.url }) {
            selectTab(existing.id)
        }
        guard let tab = activeTab, tab.fileURL == match.file.url else { return }
        switch match.location {
        case .filename:
            break
        case .markdown(let range):
            isFindPresented = false
            markdownController(for: tab.id).revealTextMatch(range)
        case .epub(let chapter, let request):
            isFindPresented = false
            setEPUBChapter(chapter, for: tab.id)
            epubSearchReveals[tab.id] = request
        case .image(let index):
            findQuery = query
            isFindPresented = true
            findMatchIndex = index
        case .pdf(let page, let index, _):
            if activeFreeTextSession?.tabID == tab.id { finishFreeTextEditing() }
            updateTabPDFPosition(tabID: tab.id, pageIndex: page, zoomScale: tab.zoomScale)
            findQuery = query
            isFindPresented = true
            findMatchIndex = index
        }
    }

    public func openSearch(inFolder folderURL: URL? = nil) {
        scopedSearchFolderURL = folderURL?.standardizedFileURL
        focusQuickOpen()
    }

    func focusQuickOpen() {
        shortcutGuideEntries = nil
        isNewDocumentPanelPresented = false
        isWorkspaceContentSearchPresented = false
        isQuickOpenPresented = true
        quickOpenFocusRequest += 1
    }

    func toggleWorkspaceContentSearch() {
        isQuickOpenPresented = false
        isNewDocumentPanelPresented = false
        isWorkspaceSwitcherPresented = false
        shortcutGuideEntries = nil
        isWorkspaceContentSearchPresented.toggle()
    }

    public func openFind() {
        guard let tab = activeTab, [.pdf, .markdown, .text, .rtf, .json, .image].contains(tab.kind) else { return }
        isFindPresented = true
        findFocusRequest += 1
    }

    public func findNext() { stepFind(by: 1) }

    public func findPrevious() { stepFind(by: -1) }

    private func stepFind(by delta: Int) {
        guard findMatchCount > 0 else { openFind(); return }
        findMatchIndex = (findMatchIndex + delta + findMatchCount) % findMatchCount
    }

    func markdownFindMatches(in text: String) -> [NSRange] {
        guard isFindPresented, let pattern = try? DocumentSearchPattern(findQuery, options: findOptions) else { return [] }
        return pattern.ranges(in: text)
    }
}
