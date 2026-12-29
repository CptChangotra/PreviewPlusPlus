import AppKit
import PreviewCore
import PreviewEPUB
import PreviewMarkdown

extension DocumentKind {
    /// Kinds with a find bar for searching inside the open document.
    var supportsDocumentFind: Bool {
        self == .pdf || self == .image || self == .epub || isEditableText
    }
}

/// What an EPUB find searched. A new query, options or book starts a fresh search.
struct EPUBFindScan: Equatable {
    let tabID: UUID
    let url: URL
    let query: String
    let options: DocumentFindOptions
}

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
            indexedFiles: podFiles,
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
        openFind(usingSelection: true)
    }

    private func openFind(usingSelection: Bool) {
        guard let tab = activeTab, tab.kind.supportsDocumentFind else { return }
        if usingSelection, tab.kind.isEditableText { searchForSelection(in: tab) }
        isFindPresented = true
        findFocusRequest += 1
    }

    // MARK: - Replace

    var canReplaceInActiveDocument: Bool {
        guard let tab = activeTab else { return false }
        return switch tab.kind {
        case .markdown: canEditActiveMarkdown
        case .rtf: canEditActiveRTF
        case .text, .json: true
        default: false
        }
    }

    func openReplace() {
        guard canReplaceInActiveDocument else { return }
        isReplacePresented = true
        openFind()
    }

    /// Replaces the match being shown and goes on to the next one, or replaces them all.
    func replaceMatches(all: Bool) {
        guard isFindPresented, canReplaceInActiveDocument, let controller = activeMarkdownController,
              let pattern = try? DocumentSearchPattern(findQuery, options: findOptions) else { return }
        guard controller.canReplaceText, let text = controller.textView?.string else {
            showStatus("Click Raw to change the file as it is written.")
            return
        }
        let edits = pattern.replacements(in: text, with: replacementText)
        guard !edits.isEmpty else { return }
        vimSearch = nil
        if all {
            guard controller.replaceText(edits) else { return }
            findMatchIndex = 0
            showStatus(edits.count == 1 ? "Replaced 1 match" : "Replaced \(edits.count) matches")
            return
        }
        let edit = edits[min(findMatchIndex, edits.count - 1)]
        guard controller.replaceText([edit]) else { return }
        // The new text can itself match, as when "a" becomes "aa". The search goes on after it.
        let place = edit.range.location + edit.text.utf16.count
        let remaining = pattern.ranges(in: controller.textView?.string ?? "")
        guard !remaining.isEmpty else { return }
        findMatchIndex = remaining.firstIndex { $0.location >= place } ?? 0
        controller.revealTextMatch(remaining[findMatchIndex])
    }

    /// Searches for what is selected in the text, so it need not be typed again. The selected place becomes the
    /// current match, so nothing scrolls.
    private func searchForSelection(in tab: TabState) {
        guard let (text, range) = markdownController(for: tab.id).selectionForFind else { return }
        func matches() -> [NSRange] {
            (try? DocumentSearchPattern(findQuery, options: findOptions))?.ranges(in: text) ?? []
        }
        // A query that already finds the selection, such as a regex, is left as typed.
        if !matches().contains(range) {
            let selected = (text as NSString).substring(with: range)
            findQuery = findOptions.regularExpression ? NSRegularExpression.escapedPattern(for: selected) : selected
        }
        if let index = matches().firstIndex(of: range) { findMatchIndex = index }
    }

    /// Esc in the find bar or its close button. A search begun with Vim's `/` puts the cursor back, as Vim does.
    func closeFind() {
        let cancelsVimSearch = vimSearch != nil
        isFindPresented = false
        guard let controller = activeMarkdownController else { return }
        if cancelsVimSearch { controller.cancelVimSearch() }
        if let view = controller.textView ?? controller.vimTextView { view.window?.makeFirstResponder(view) }
    }

    /// Enter in the find bar. After Vim's `/` it lands on the match and hands the keys back to the text, keeping
    /// the matches marked so `n` and `N` go on from there.
    func submitFind() {
        guard let search = vimSearch, let tab = activeTab, tab.kind.isEditableText else { findNext(); return }
        vimSearch = nil
        let controller = markdownController(for: tab.id)
        controller.finishVimSearch()
        revealVimMatch(search, with: controller)
        if let view = controller.vimTextView { view.window?.makeFirstResponder(view) }
    }

    func openVimSearch(_ search: VimSearch) {
        // Vim's `/` searches for what is typed next, not for a visual selection.
        openFind(usingSelection: false)
        if isFindPresented { vimSearch = search }
    }

    /// Vim's `n` and `N` go to the next match from the cursor, wherever it has moved since.
    func stepVimSearch(_ search: VimSearch, in tabID: UUID) {
        guard !findQuery.isEmpty else { openVimSearch(search); return }
        // The last search still counts after the bar was closed.
        if !isFindPresented { isFindPresented = true }
        revealVimMatch(search, with: markdownController(for: tabID))
    }

    private func revealVimMatch(_ search: VimSearch, with controller: MarkdownEditorController) {
        guard let text = controller.readingText ?? controller.textView?.string else { return }
        let matches = markdownFindMatches(in: text)
        guard let index = search.matchIndex(in: matches) else { return }
        findMatchIndex = index
        controller.revealTextMatch(matches[index])
    }

    public func findNext() { stepFind(by: 1) }

    public func findPrevious() { stepFind(by: -1) }

    private func stepFind(by delta: Int) {
        guard findMatchCount > 0 else { openFind(usingSelection: false); return }
        findMatchIndex = (findMatchIndex + delta + findMatchCount) % findMatchCount
    }

    func markdownFindMatches(in text: String) -> [NSRange] {
        guard isFindPresented, let pattern = try? DocumentSearchPattern(findQuery, options: findOptions) else { return [] }
        return pattern.ranges(in: text)
    }

    // MARK: - EPUB find

    func epubFindScan(for tab: TabState, focused: Bool) -> EPUBFindScan? {
        guard focused, isFindPresented, tab.kind == .epub, epubDocuments[tab.id] != nil,
              !findQuery.isEmpty, !findExpressionInvalid else { return nil }
        return EPUBFindScan(tabID: tab.id, url: tab.fileURL, query: findQuery, options: findOptions)
    }

    /// Searches every chapter off the main thread, then shows the first match from the chapter being read on.
    func findInEPUB(_ scan: EPUBFindScan) async {
        guard epubFindResult?.scan != scan else { return }
        findMatchCount = 0
        // Typing a word shouldn't read the whole book once per letter.
        if coordinator.usesPersistentAppServices {
            do { try await Task.sleep(for: .milliseconds(150)) }
            catch { return }
        }
        guard let chapterURLs = epubDocuments[scan.tabID]?.chapters.map(\.fileURL),
              let pattern = try? DocumentSearchPattern(scan.query, options: scan.options) else { return }
        let worker = Task.detached(priority: .userInitiated) {
            EPUBChapterText.matches(of: pattern, inChapters: chapterURLs)
        }
        let matches = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard !Task.isCancelled, let tab = activeTab, epubFindScan(for: tab, focused: true) == scan else { return }
        epubFindResult = (scan, matches)
        findMatchCount = matches.count
        let chapter = epubChapterIndices[tab.id, default: 0]
        findMatchIndex = matches.firstIndex { $0.chapter >= chapter } ?? 0
        revealEPUBFindMatch(in: tab.id)
    }

    /// Opens the chapter of the current match and selects it there.
    /// A result for an older query is ignored: typing resets the index before the new search is done.
    func revealEPUBFindMatch(in tabID: UUID) {
        guard let result = epubFindResult, let tab = tabs.first(where: { $0.id == tabID }),
              epubFindScan(for: tab, focused: true) == result.scan,
              result.matches.indices.contains(findMatchIndex) else { return }
        let match = result.matches[findMatchIndex]
        setEPUBChapter(match.chapter, for: tabID)
        epubSearchReveals[tabID] = match.request
    }
}
