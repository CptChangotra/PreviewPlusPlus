import AppKit
import Observation
import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

/// Per-window session controller managing tabs, folder tree, tags, and active document state.
@MainActor
@Observable
public final class WorkspaceSessionController {
    public unowned let coordinator: AppCoordinator
    public var workspace: Workspace

    public var tabs: [TabState] = []
    public var panes: [SplitPaneState] = []
    public var uiState: WorkspaceUIState
    public var fileTree: [FileTreeNode] = []
    public var tagsByPath: [String: DocumentTag] = [:]

    public var availableCanvasWidth: CGFloat = 960
    public let minimumPaneWidth: CGFloat = SplitPaneLayoutCalculator.defaultMinimumPaneWidth
    public let layoutCalculator = SplitPaneLayoutCalculator()

    // Active document runtime state (kept light in memory)
    public var pdfDocuments: [UUID: PDFDocument] = [:]
    public var pdfRevisions: [UUID: Int] = [:]
    public var pdfDirtyTabs: Set<UUID> = []
    public var activePDFSelection: PDFSelection?
    public var pdfInteractionMode: PDFInteractionMode = .browse
    public var pdfHighlightColor: PDFHighlightColor = .yellow
    public var pendingSignatureForPlacement: SavedSignature?
    public var pdfSearchQuery: String = ""

    public var markdownTexts: [UUID: String] = [:]
    public var markdownDirtyTabs: Set<UUID> = []
    public var markdownViewMode: MarkdownViewMode
    public let markdownController = MarkdownEditorController()

    public var imageRotations: [UUID: Double] = [:]

    public var isNewDocumentSheetPresented = false
    public var statusMessage: String?

    public init(workspace: Workspace, coordinator: AppCoordinator) {
        self.workspace = workspace
        self.coordinator = coordinator
        self.uiState = (try? coordinator.store.fetchUIState(for: workspace.id))
            ?? WorkspaceUIState(workspaceID: workspace.id)
        self.markdownViewMode = coordinator.appSettings.defaultMarkdownViewMode
        self.tabs = (try? coordinator.store.fetchTabs(for: workspace.id)) ?? []
        self.panes = (try? coordinator.store.fetchSplitPanes(for: workspace.id)) ?? []
        self.tagsByPath = (try? coordinator.store.fetchTags(for: workspace.id)) ?? [:]

        ensureValidPanesAndSelection()
        refreshFileTree()
        loadDocumentsForPanes()
    }

    public var resolvedSplitLayout: SplitPaneLayoutResult {
        layoutCalculator.resolveLayout(
            panes: panes,
            focusedPaneID: uiState.focusedPaneID,
            availableWidth: availableCanvasWidth,
            minimumPaneWidth: minimumPaneWidth
        )
    }

    public var maxVisiblePaneCount: Int {
        layoutCalculator.maxVisiblePanes(
            for: availableCanvasWidth,
            minimumPaneWidth: minimumPaneWidth
        )
    }

    public var canAddSplitPane: Bool {
        layoutCalculator.canFitAdditionalPane(
            currentPaneCount: panes.count,
            availableWidth: availableCanvasWidth,
            minimumPaneWidth: minimumPaneWidth
        )
    }

    public var activeTabIndex: Int? {
        guard let activeID = uiState.activeTabID else { return nil }
        return tabs.firstIndex(where: { $0.id == activeID })
    }

    public var activeTab: TabState? {
        guard let idx = activeTabIndex else { return nil }
        return tabs[idx]
    }

    public var workspaceFileNames: [String] {
        guard let root = workspace.rootURL else { return [] }
        return coordinator.fileSystem.listSupportedFiles(at: root).map { $0.lastPathComponent }
    }

    // MARK: - Workspace Switching & Folder

    public func switchWorkspace(to newWorkspace: Workspace) {
        persistTabsAndUI()
        self.workspace = newWorkspace
        coordinator.markWorkspaceActive(newWorkspace.id)

        self.uiState = (try? coordinator.store.fetchUIState(for: newWorkspace.id))
            ?? WorkspaceUIState(workspaceID: newWorkspace.id)
        self.tabs = (try? coordinator.store.fetchTabs(for: newWorkspace.id)) ?? []
        self.panes = (try? coordinator.store.fetchSplitPanes(for: newWorkspace.id)) ?? []
        self.tagsByPath = (try? coordinator.store.fetchTags(for: newWorkspace.id)) ?? [:]
        ensureValidPanesAndSelection()

        pdfDocuments.removeAll()
        markdownTexts.removeAll()
        activePDFSelection = nil
        pdfInteractionMode = .browse

        refreshFileTree()
        loadDocumentsForPanes()
    }

    public func setWorkspaceFolder(_ url: URL) {
        var updated = workspace
        updated.rootPath = url.standardizedFileURL.path
        if updated.name == "Study Space" || updated.name == "Workspace" {
            updated.name = url.lastPathComponent
        }
        coordinator.updateWorkspace(updated)
    }

    public func refreshFileTree() {
        guard let root = workspace.rootURL else {
            fileTree = []
            return
        }
        fileTree = coordinator.fileSystem.buildTree(
            at: root,
            tagMap: tagsByPath,
            filterTag: uiState.activeTagFilter
        )
    }

    // MARK: - Sidebars & Layout

    public func toggleLeftSidebar() {
        uiState.isLeftSidebarVisible.toggle()
        saveUIState()
    }

    public func toggleRightInspector() {
        uiState.isRightInspectorVisible.toggle()
        saveUIState()
    }

    public func setTagFilter(_ tag: DocumentTag?) {
        uiState.activeTagFilter = tag == DocumentTag.none ? nil : tag
        saveUIState()
        refreshFileTree()
    }

    // MARK: - Split Panes

    public func focusPane(_ paneID: UUID) {
        guard let pane = panes.first(where: { $0.id == paneID }) else { return }
        uiState.focusedPaneID = paneID
        if let tabID = pane.tabID {
            uiState.activeTabID = tabID
            loadDocumentIfNeeded(for: tabID)
        }
        activePDFSelection = nil
        pdfInteractionMode = .browse
        saveUIState()
    }

    public func splitFocusedPane(withTabID targetTabID: UUID? = nil) {
        let maxCount = maxVisiblePaneCount
        guard panes.count < maxCount else {
            showStatus("Fits up to \(maxCount) pane(s) at \(Int(minimumPaneWidth)) pt minimum width")
            return
        }

        let resolvedTabID = targetTabID ?? uiState.activeTabID ?? tabs.first?.id
        let averageWeight = panes.isEmpty
            ? 1.0
            : panes.reduce(0.0) { $0 + $1.weight } / Double(panes.count)

        let newPane = SplitPaneState(
            workspaceID: workspace.id,
            tabID: resolvedTabID,
            weight: max(0.2, averageWeight),
            orderIndex: panes.count
        )
        panes.append(newPane)
        uiState.focusedPaneID = newPane.id
        if let resolvedTabID {
            uiState.activeTabID = resolvedTabID
            loadDocumentIfNeeded(for: resolvedTabID)
        }
        persistTabsAndUI()
    }

    public func closeSplitPane(_ paneID: UUID) {
        guard panes.count > 1, let idx = panes.firstIndex(where: { $0.id == paneID }) else { return }
        panes.remove(at: idx)
        for i in panes.indices {
            panes[i].orderIndex = i
        }
        if uiState.focusedPaneID == paneID {
            let nextPane = panes[min(idx, panes.count - 1)]
            uiState.focusedPaneID = nextPane.id
            if let tabID = nextPane.tabID {
                uiState.activeTabID = tabID
            }
        }
        persistTabsAndUI()
    }

    public func assignTab(_ tabID: UUID, toPane paneID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }),
              let idx = panes.firstIndex(where: { $0.id == paneID }) else { return }
        panes[idx].tabID = tabID
        uiState.focusedPaneID = paneID
        uiState.activeTabID = tabID
        loadDocumentIfNeeded(for: tabID)
        persistTabsAndUI()
    }

    public func openFileInSplitPane(_ url: URL) {
        let standardized = url.standardizedFileURL
        let kind = DocumentKind.detect(for: standardized)
        guard kind != .unsupported else {
            showStatus("Unsupported file type: \(standardized.lastPathComponent)")
            return
        }

        let tab: TabState
        if let existing = tabs.first(where: { $0.filePath == standardized.path }) {
            tab = existing
        } else {
            let created = TabState(
                workspaceID: workspace.id,
                filePath: standardized.path,
                title: standardized.lastPathComponent,
                kind: kind,
                orderIndex: tabs.count
            )
            tabs.append(created)
            tab = created
        }

        if panes.count < maxVisiblePaneCount {
            splitFocusedPane(withTabID: tab.id)
        } else if let targetPane = panes.first(where: { $0.id != uiState.focusedPaneID }) {
            assignTab(tab.id, toPane: targetPane.id)
        } else if let onlyPane = panes.first {
            assignTab(tab.id, toPane: onlyPane.id)
            showStatus("Widen window to fit another split pane (min \(Int(minimumPaneWidth)) pt)")
        }
    }

    public func updatePaneWeightsAfterDrag(leftIndex: Int, deltaX: CGFloat) {
        let layout = resolvedSplitLayout
        let updated = layoutCalculator.updatedWeightsAfterDrag(
            visiblePanes: layout.visiblePanes,
            leftIndex: leftIndex,
            deltaX: deltaX,
            minimumPaneWidth: minimumPaneWidth
        )
        guard !updated.isEmpty else { return }
        for i in panes.indices {
            if let newWeight = updated[panes[i].id] {
                panes[i].weight = newWeight
            }
        }
        try? coordinator.store.saveSplitPanes(panes, for: workspace.id)
    }

    // MARK: - Tabs & Document Lifecycle

    public func openFile(_ url: URL) {
        let standardized = url.standardizedFileURL
        let kind = DocumentKind.detect(for: standardized)
        guard kind != .unsupported else {
            showStatus("Unsupported file type: \(standardized.lastPathComponent)")
            return
        }

        if let existing = tabs.first(where: { $0.filePath == standardized.path }) {
            selectTab(existing.id)
            return
        }

        let tab = TabState(
            workspaceID: workspace.id,
            filePath: standardized.path,
            title: standardized.lastPathComponent,
            kind: kind,
            orderIndex: tabs.count
        )
        tabs.append(tab)
        assignTabToFocusedPane(tab.id)
        loadDocumentIfNeeded(for: tab.id)
        persistTabsAndUI()
    }

    public func selectTab(_ tabID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        if panes.count > 1,
           let existingPane = resolvedSplitLayout.visiblePanes.first(where: { $0.pane.tabID == tabID }) {
            focusPane(existingPane.id)
            return
        }
        assignTabToFocusedPane(tabID)
        activePDFSelection = nil
        pdfInteractionMode = .browse
        loadDocumentIfNeeded(for: tabID)
        persistTabsAndUI()
    }

    public func closeTab(_ tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs.remove(at: index)
        pdfDocuments.removeValue(forKey: tabID)
        pdfRevisions.removeValue(forKey: tabID)
        pdfDirtyTabs.remove(tabID)
        markdownTexts.removeValue(forKey: tabID)
        markdownDirtyTabs.remove(tabID)
        imageRotations.removeValue(forKey: tabID)

        let fallbackTabID: UUID? = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        for i in panes.indices where panes[i].tabID == tabID {
            panes[i].tabID = fallbackTabID
        }

        if uiState.activeTabID == tabID {
            uiState.activeTabID = fallbackTabID
            if let fallbackTabID {
                loadDocumentIfNeeded(for: fallbackTabID)
            }
        }
        persistTabsAndUI()
    }

    public func loadDocumentIfNeeded(for tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        switch tab.kind {
        case .pdf:
            if pdfDocuments[tabID] == nil {
                if let doc = try? coordinator.pdfEngine.openDocument(at: tab.fileURL) {
                    pdfDocuments[tabID] = doc
                    pdfRevisions[tabID] = 0
                }
            }
        case .markdown:
            if markdownTexts[tabID] == nil {
                let content = (try? String(contentsOf: tab.fileURL, encoding: .utf8)) ?? ""
                markdownTexts[tabID] = content
            }
        case .image, .unsupported:
            break
        }
    }

    public func presentNewDocumentPopup() {
        isNewDocumentSheetPresented = true
    }

    public func createNewMarkdownNote(named title: String = "Untitled") {
        guard let targetDir = resolveOrPromptVaultDirectory(message: "Choose a vault folder for your new Markdown note") else {
            return
        }
        do {
            let noteURL = try coordinator.fileSystem.createMarkdownNote(named: title, in: targetDir)
            refreshFileTree()
            openFile(noteURL)
        } catch {
            showStatus("Failed to create note: \(error.localizedDescription)")
        }
    }

    public func createNewPDFDocument(named title: String = "Untitled", style: PDFBlankPageStyle = .blank) {
        guard let targetDir = resolveOrPromptVaultDirectory(message: "Choose a vault folder for your new PDF") else {
            return
        }
        do {
            let pdfURL = coordinator.fileSystem.uniqueDocumentURL(named: title, extension: "pdf", in: targetDir)
            let doc = PDFDocument()
            try coordinator.pdfEngine.addPage(style: style, in: doc)
            try coordinator.pdfEngine.save(doc, to: pdfURL)
            refreshFileTree()
            openFile(pdfURL)
        } catch {
            showStatus("Failed to create PDF: \(error.localizedDescription)")
        }
    }

    private func resolveOrPromptVaultDirectory(message: String) -> URL? {
        if let root = workspace.rootURL {
            return root
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Vault"
        panel.message = message
        guard panel.runModal() == .OK, let chosen = panel.url else { return nil }
        setWorkspaceFolder(chosen)
        return chosen
    }

    public func openFilePanel() {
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
        panel.allowedContentTypes = types
        if let root = workspace.rootURL {
            panel.directoryURL = root
        }
        if panel.runModal() == .OK {
            for url in panel.urls {
                openFile(url)
            }
        }
    }

    public func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Select Vault"
        panel.message = "Choose the vault folder for workspace “\(workspace.name)”"
        if let root = workspace.rootURL {
            panel.directoryURL = root
        }
        if panel.runModal() == .OK, let url = panel.url {
            setWorkspaceFolder(url)
            showStatus("Vault set to \(url.lastPathComponent)")
        }
    }

    public func updateTabPDFPosition(tabID: UUID, pageIndex: Int, zoomScale: Double) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        guard tabs[idx].pdfPageIndex != pageIndex || abs(tabs[idx].zoomScale - zoomScale) > 0.02 else { return }
        tabs[idx].pdfPageIndex = pageIndex
        tabs[idx].zoomScale = zoomScale
        try? coordinator.store.updateTabPosition(
            tabID: tabID,
            pdfPageIndex: pageIndex,
            scrollOffsetY: tabs[idx].scrollOffsetY,
            zoomScale: zoomScale
        )
    }

    // MARK: - Tags (todo, doing, done)

    public func tag(for filePath: String) -> DocumentTag {
        let normalized = URL(fileURLWithPath: filePath).standardizedFileURL.path
        return tagsByPath[normalized] ?? .none
    }

    public func setTag(_ tag: DocumentTag, for url: URL) {
        let normalized = url.standardizedFileURL.path
        if tag == .none {
            tagsByPath.removeValue(forKey: normalized)
        } else {
            tagsByPath[normalized] = tag
        }
        try? coordinator.store.setTag(tag, for: normalized, in: workspace.id)
        refreshFileTree()
    }

    // MARK: - Markdown Actions

    public func updateMarkdownText(_ newValue: String, for tabID: UUID) {
        markdownTexts[tabID] = newValue
        markdownDirtyTabs.insert(tabID)
    }

    public func saveActiveDocument() {
        guard let tab = activeTab else { return }
        switch tab.kind {
        case .pdf:
            saveActivePDF()
        case .markdown:
            saveMarkdown(for: tab.id)
        case .image, .unsupported:
            break
        }
    }

    public func saveMarkdown(for tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              let content = markdownTexts[tabID] else { return }
        do {
            try content.write(to: tab.fileURL, atomically: true, encoding: .utf8)
            markdownDirtyTabs.remove(tabID)
            showStatus("Saved \(tab.title)")
        } catch {
            showStatus("Failed to save note: \(error.localizedDescription)")
        }
    }

    // MARK: - PDF Annotation & Editing Actions

    public func activePDFDocument() -> (tab: TabState, doc: PDFDocument)? {
        guard let tab = activeTab, tab.kind == .pdf, let doc = pdfDocuments[tab.id] else { return nil }
        return (tab, doc)
    }

    public func applyMarkupToSelection(_ subtype: PDFAnnotationSubtype) {
        guard let (tab, doc) = activePDFDocument(), let selection = activePDFSelection else {
            showStatus("Select text in the PDF first")
            return
        }
        let added = coordinator.pdfEngine.addMarkup(
            subtype: subtype,
            for: selection,
            color: pdfHighlightColor,
            in: doc
        )
        if !added.isEmpty {
            markPDFDirty(tab.id)
        }
    }

    public func addStickyNote(text: String, at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = activePDFDocument() else { return }
        do {
            try coordinator.pdfEngine.addStickyNote(text: text, at: point, onPageAt: pageIndex, in: doc)
            markPDFDirty(tab.id)
            pdfInteractionMode = .browse
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func addFreeText(_ text: String, at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = activePDFDocument() else { return }
        let bounds = CGRect(x: point.x, y: point.y - 16, width: 220, height: 32)
        do {
            try coordinator.pdfEngine.addFreeText(text, bounds: bounds, onPageAt: pageIndex, in: doc)
            markPDFDirty(tab.id)
            pdfInteractionMode = .browse
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func addInkStroke(_ points: [CGPoint], onPageAt pageIndex: Int) {
        guard let (tab, doc) = activePDFDocument() else { return }
        do {
            try coordinator.pdfEngine.addInkStroke(points: points, onPageAt: pageIndex, in: doc)
            markPDFDirty(tab.id)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func addStyledPage(_ style: PDFBlankPageStyle) {
        guard let (tab, doc) = activePDFDocument() else { return }
        let insertionIndex = min(doc.pageCount, tab.pdfPageIndex + 1)
        do {
            try coordinator.pdfEngine.addPage(style: style, at: insertionIndex, in: doc)
            markPDFDirty(tab.id, reloadView: true)
            if let idx = activeTabIndex {
                tabs[idx].pdfPageIndex = insertionIndex
            }
            showStatus("Inserted \(style.displayName)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func rotateCurrentPDFPage(by degrees: Int) {
        guard let (tab, doc) = activePDFDocument() else { return }
        do {
            try coordinator.pdfEngine.rotatePage(at: tab.pdfPageIndex, by: degrees, in: doc)
            markPDFDirty(tab.id, reloadView: true)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func deleteCurrentPDFPage() {
        guard let (tab, doc) = activePDFDocument(), doc.pageCount > 1 else {
            showStatus("Cannot delete the only page in a PDF")
            return
        }
        let pageToDelete = tab.pdfPageIndex
        do {
            try coordinator.pdfEngine.deletePage(at: pageToDelete, in: doc)
            if let idx = activeTabIndex {
                tabs[idx].pdfPageIndex = max(0, min(pageToDelete, doc.pageCount - 1))
            }
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Deleted page \(pageToDelete + 1)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func embedImage(_ image: NSImage, onPageAt pageIndex: Int, rect: CGRect) {
        guard let (tab, doc) = activePDFDocument() else { return }
        do {
            try coordinator.pdfEngine.embedImage(image, onPageAt: pageIndex, pageRect: rect, in: doc)
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Embedded image on page \(pageIndex + 1)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func pickAndEmbedImageOnCurrentPage() {
        guard let (tab, doc) = activePDFDocument(),
              let page = doc.page(at: tab.pdfPageIndex) else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url) else { return }
        let bounds = page.bounds(for: .cropBox)
        let width: CGFloat = min(220, bounds.width * 0.45)
        let aspect = image.size.width > 0 ? image.size.height / image.size.width : 1
        let height = width * aspect
        let rect = CGRect(
            x: bounds.midX - width / 2,
            y: bounds.midY - height / 2,
            width: width,
            height: height
        )
        embedImage(image, onPageAt: tab.pdfPageIndex, rect: rect)
    }

    public func placeSignature(_ signature: SavedSignature, at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = activePDFDocument() else { return }
        let rect = CGRect(x: point.x - 90, y: point.y - 35, width: 180, height: 70)
        do {
            try coordinator.pdfEngine.embedSignature(signature, onPageAt: pageIndex, pageRect: rect, in: doc)
            markPDFDirty(tab.id, reloadView: true)
            pdfInteractionMode = .browse
            pendingSignatureForPlacement = nil
            showStatus("Signed page \(pageIndex + 1)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func mergePDFPanel() {
        guard let (tab, doc) = activePDFDocument() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.pdf]
        panel.message = "Choose a PDF to append to \(tab.title)"
        guard panel.runModal() == .OK, let sourceURL = panel.url else { return }
        do {
            let sourceDoc = try coordinator.pdfEngine.openDocument(at: sourceURL)
            let count = coordinator.pdfEngine.merge(document: sourceDoc, into: doc)
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Merged \(count) page(s) from \(sourceURL.lastPathComponent)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func slideInPages(from sourceDoc: PDFDocument, indices: IndexSet, afterCurrentPage: Bool = true) {
        guard let (tab, doc) = activePDFDocument() else { return }
        let insertIndex = afterCurrentPage ? min(doc.pageCount, tab.pdfPageIndex + 1) : doc.pageCount
        let count = coordinator.pdfEngine.slideInPages(from: sourceDoc, pageIndices: indices, into: doc, at: insertIndex)
        markPDFDirty(tab.id, reloadView: true)
        showStatus("Slid in \(count) page(s)")
    }

    public func saveActivePDF() {
        guard let (tab, doc) = activePDFDocument() else { return }
        do {
            try coordinator.pdfEngine.save(doc, to: tab.fileURL)
            pdfDirtyTabs.remove(tab.id)
            showStatus("Saved \(tab.title)")
        } catch {
            showStatus("Failed to save PDF: \(error.localizedDescription)")
        }
    }

    // MARK: - Helpers

    private func markPDFDirty(_ tabID: UUID, reloadView: Bool = false) {
        pdfDirtyTabs.insert(tabID)
        if reloadView {
            pdfRevisions[tabID, default: 0] += 1
        }
    }

    private func ensureValidPanesAndSelection() {
        let validTabIDs = Set(tabs.map(\.id))
        if uiState.activeTabID.map({ !validTabIDs.contains($0) }) ?? true {
            uiState.activeTabID = tabs.first?.id
        }

        if panes.isEmpty {
            let initialPane = SplitPaneState(
                workspaceID: workspace.id,
                tabID: uiState.activeTabID,
                weight: 1.0,
                orderIndex: 0
            )
            panes = [initialPane]
            uiState.focusedPaneID = initialPane.id
        } else {
            for i in panes.indices {
                panes[i].orderIndex = i
                if let tabID = panes[i].tabID, !validTabIDs.contains(tabID) {
                    panes[i].tabID = uiState.activeTabID
                }
            }
            if uiState.focusedPaneID == nil || !panes.contains(where: { $0.id == uiState.focusedPaneID }) {
                uiState.focusedPaneID = panes[0].id
            }
            if let focusedPane = panes.first(where: { $0.id == uiState.focusedPaneID }),
               let focusedTabID = focusedPane.tabID {
                uiState.activeTabID = focusedTabID
            }
        }
    }

    private func loadDocumentsForPanes() {
        for pane in panes {
            if let tabID = pane.tabID {
                loadDocumentIfNeeded(for: tabID)
            }
        }
        if let activeID = uiState.activeTabID {
            loadDocumentIfNeeded(for: activeID)
        }
    }

    private func assignTabToFocusedPane(_ tabID: UUID) {
        uiState.activeTabID = tabID
        if panes.isEmpty {
            let pane = SplitPaneState(workspaceID: workspace.id, tabID: tabID, weight: 1.0, orderIndex: 0)
            panes = [pane]
            uiState.focusedPaneID = pane.id
        } else if let idx = panes.firstIndex(where: { $0.id == uiState.focusedPaneID }) {
            panes[idx].tabID = tabID
        } else {
            panes[0].tabID = tabID
            uiState.focusedPaneID = panes[0].id
        }
    }

    private func persistTabsAndUI() {
        try? coordinator.store.saveTabs(tabs, for: workspace.id)
        try? coordinator.store.saveSplitPanes(panes, for: workspace.id)
        saveUIState()
    }

    private func saveUIState() {
        try? coordinator.store.saveUIState(uiState)
    }

    public func showStatus(_ message: String) {
        statusMessage = message
        Task {
            try? await Task.sleep(for: .seconds(2.8))
            if self.statusMessage == message {
                self.statusMessage = nil
            }
        }
    }
}
