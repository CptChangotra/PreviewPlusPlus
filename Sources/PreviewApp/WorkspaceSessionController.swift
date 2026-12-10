import AppKit
import Observation
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

public struct FreeTextEditingSession: Identifiable {
    public let id: ObjectIdentifier
    public let tabID: UUID
    public let pageIndex: Int
    public let annotation: PDFAnnotation
    public var text: String
    public var style: PDFFreeTextStyle
    public let initialText: String
    public let initialStyle: PDFFreeTextStyle
    public let initialBounds: CGRect
    public let initialManualSizing: Bool
    public let isNewAnnotation: Bool

    public init(
        tabID: UUID,
        pageIndex: Int,
        annotation: PDFAnnotation,
        text: String,
        style: PDFFreeTextStyle = PDFFreeTextStyle(),
        isNewAnnotation: Bool = false,
        initialBounds: CGRect? = nil,
        initialManualSizing: Bool? = nil
    ) {
        self.id = ObjectIdentifier(annotation)
        self.tabID = tabID
        self.pageIndex = pageIndex
        self.annotation = annotation
        self.text = text
        self.style = style
        self.initialText = text
        self.initialStyle = style
        self.initialBounds = initialBounds ?? annotation.bounds
        self.initialManualSizing = initialManualSizing ?? PDFFreeTextStyle.isManuallySized(annotation)
        self.isNewAnnotation = isNewAnnotation
    }
}

public struct SidebarDraftRequest: Identifiable, Equatable {
    public enum Kind: Equatable {
        case file
        case folder
    }

    public let id = UUID()
    public let kind: Kind
    public let parentDirectoryURL: URL
}

public struct MarkdownOutlineEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let level: Int
    public let title: String
    public let isTask: Bool
    public let isCompleted: Bool

    public init(id: String, level: Int, title: String, isTask: Bool = false, isCompleted: Bool = false) {
        self.id = id
        self.level = level
        self.title = title
        self.isTask = isTask
        self.isCompleted = isCompleted
    }
}

enum SideIslandOverlay {
    case hidden
    case hovered
    case pinned

    var isVisible: Bool { self != .hidden }

    mutating func setHovering(_ isHovering: Bool) {
        guard self != .pinned else { return }
        self = isHovering ? .hovered : .hidden
    }

    mutating func toggle() {
        self = isVisible ? .hidden : .pinned
    }
}

/// Per-window session controller managing tabs, folder tree, tags, and active document state.
@MainActor
@Observable
public final class WorkspaceSessionController {
    public unowned let coordinator: AppCoordinator
    public var workspace: Workspace
    public var activeGroup: WorkspaceGroup?

    public var tabs: [TabState] = []
    let tabDragSessionID = UUID()
    let tabDragController = TabStripDragController()
    public var panes: [SplitPaneState] {
        let selectedTabs: [TabState]
        if let groupID = activeTab?.splitGroupID {
            selectedTabs = splitTabs(in: groupID)
        } else if let activeTab {
            selectedTabs = [activeTab]
        } else {
            return [SplitPaneState(id: workspace.id, workspaceID: workspace.id)]
        }
        return selectedTabs.enumerated().map { index, tab in
            SplitPaneState(
                id: tab.id, workspaceID: workspace.id, tabID: tab.id,
                weight: tab.splitWeight ?? 1, orderIndex: index
            )
        }
    }

    private var lastActiveSplitGroupID: UUID?
    private var preferredLeadingPaneID: UUID?
    public var uiState: WorkspaceUIState
    public var fileTree: [FileTreeNode] = []
    public var tagsByPath: [String: DocumentTag] = [:]
    public var expandedFolderPaths: Set<String> = []
    public var externalFilePaths: [String] = []

    public var availableCanvasWidth: CGFloat = 960
    public let minimumPaneWidth: CGFloat = SplitPaneLayoutCalculator.defaultMinimumPaneWidth
    public let layoutCalculator = SplitPaneLayoutCalculator()

    // Active document runtime state (kept light in memory)
    public var pdfDocuments: [UUID: PDFDocument] = [:]
    public var epubDocuments: [UUID: EPUBDocument] = [:]
    public var epubChapterIndices: [UUID: Int] = [:]
    public var pdfRevisions: [UUID: Int] = [:]
    public private(set) var pdfRedactions: [UUID: [PDFRedaction]] = [:]
    public private(set) var isExportingRedactedCopy = false
    public var pdfAnnotationRevisions: [UUID: Int] = [:]
    public private(set) var newPDFTabIDs: Set<UUID> = []
    public var pdfZoomRevisions: [UUID: Int] = [:]
    public var pdfFitRevisions: [UUID: Int] = [:]
    public var pdfFitWidthRevisions: [UUID: Int] = [:]
    public var pdfFitHeightRevisions: [UUID: Int] = [:]
    public var pdfFitMetricsByTab: [UUID: PDFZoomFitMetrics] = [:]
    public var pdfDirtyTabs: Set<UUID> = []
    private var defaultPDFDisplayMode: DefaultPDFDisplayMode
    public var pdfDisplayMode: PDFDisplayMode {
        activeTab.map { pdfDisplayMode(for: $0) } ?? Self.mapPDFDisplayMode(defaultPDFDisplayMode)
    }

    func pdfDisplayMode(for tab: TabState) -> PDFDisplayMode {
        Self.mapPDFDisplayMode(tab.pdfLayout ?? defaultPDFDisplayMode)
    }
    public var sidebarSpace: SidebarSpace = .directory
    var visibleSidebarSpace: SidebarSpace? {
        coordinator.appSettings.visibleSidebarSpace(preferred: sidebarSpace)
    }
    public var isPDFThumbnailsVisible = false
    public let createdAt = Date()
    public var isWorkspaceAutoOpenActive: Bool = false
    public var workspaceAutoOpenSecondsRemaining: Int = 5
    public var workspaceAutoOpenStartedAt: Date?
    public var workspaceAutoOpenDuration: TimeInterval = 5.0
    @ObservationIgnored private var workspaceAutoOpenTask: Task<Void, Never>?
    @ObservationIgnored private var scrollSaveTask: Task<Void, Never>?

    public var recentTabIDs: [UUID] = []
    public private(set) var tabHistories: [UUID: NavigationHistoryStack] = [:]
    @ObservationIgnored private var isNavigatingHistory = false
    public var isTabSwitcherPresented = false
    public var tabSwitcherSelectedID: UUID? = nil

    public var isTemporaryWindow: Bool
    public var isFullScreen = false {
        didSet {
            guard isFullScreen != oldValue else { return }
            leftSidebarOverlay = .hidden
            rightInspectorOverlay = .hidden
        }
    }
    public var fullScreenTopInset: CGFloat = 0
    var leftSidebarOverlay: SideIslandOverlay = .hidden
    var rightInspectorOverlay: SideIslandOverlay = .hidden
    public var permissionDeniedFolderURL: URL?
    @ObservationIgnored var titleBarHitRegions: [TitleBarHitRegion] = []
    public var activePDFSelection: PDFSelection?
    public var pdfInteractionMode: PDFInteractionMode = .browse
    public var pdfHighlightColor: PDFHighlightColor = .yellow
    public var pdfBrushSize: Double = 2.5
    public var pdfFreeTextColor: PDFTextColorOption = .black
    public var pendingSignatureForPlacement: SavedSignature?
    public var pendingImageForPlacement: NSImage?
    private var armedTextBoxPreset: PDFFreeTextStyle?
    public var activeFreeTextSession: FreeTextEditingSession?
    var pdfRecognizedPages: [UUID: [Int: [RecognizedTextLine]]] = [:]
    var pdfOCRRevisions: [UUID: Int] = [:]

    func recognizePDFText(for tab: TabState) async {
        let url = tab.fileURL
        let worker = Task.detached(priority: .utility) {
            (try? DocumentTextRecognition.scannedPDFPages(at: url)) ?? [:]
        }
        let pages = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard !Task.isCancelled, tabs.contains(where: { $0.id == tab.id && $0.fileURL == url }) else { return }
        pdfRecognizedPages[tab.id] = pages
    }

    public var findQuery = "" {
        didSet { findMatchIndex = 0 }
    }
    public var findOptions = DocumentFindOptions() {
        didSet { findMatchIndex = 0 }
    }
    public var isFindPresented = false
    public private(set) var findFocusRequest = 0
    public var findMatchCount = 0
    public var findMatchIndex = 0

    var findExpressionInvalid: Bool {
        do { _ = try DocumentSearchPattern(findQuery, options: findOptions); return false }
        catch { return true }
    }
    private var pdfUndoManagers: [UUID: UndoManager] = [:]
    public var undoStateVersion = 0

    public var markdownTexts: [UUID: String] = [:]
    public var markdownDirtyTabs: Set<UUID> = []
    @ObservationIgnored private var autosaveTasks: [UUID: Task<Void, Never>] = [:]
    private var documentVersions: [UUID: DocumentFileVersion] = [:]
    public private(set) var documentLoadErrors: [UUID: String] = [:]
    public private(set) var documentSaveErrors: [UUID: String] = [:]
    public private(set) var documentConflicts: Set<UUID> = []
    private var defaultMarkdownViewMode: MarkdownViewMode
    @ObservationIgnored private var markdownControllers: [UUID: MarkdownEditorController] = [:]
    public struct IndependentFileNotice: Identifiable, Equatable {
        public let id = UUID()
        public let noteURL: URL

        public init(noteURL: URL) {
            self.noteURL = noteURL
        }
    }

    public var armedMarkdownFormat: MarkdownArmedFormat?
    public var markdownAssetRevision = 0
    public var independentFileNotice: IndependentFileNotice?
    private var shownWikilinkNoticePaths: Set<String> = []
    @ObservationIgnored private var pendingUploadTokens: [String: UUID] = [:]

    public var activeLinkIndex: WorkspaceLinkIndex? {
        activeGroup == nil ? coordinator.linkIndex(for: workspace) : nil
    }

    public var isWorkspaceGraphEnabled: Bool {
        activeGroup == nil && workspace.rootURL != nil
    }

    public func isTabInsideWorkspace(_ tab: TabState) -> Bool {
        guard activeGroup == nil,
              tab.kind != .graph,
              let rootURL = workspace.rootURL else {
            return false
        }
        return WorkspaceScopeGate.isInsideWorkspace(fileURL: tab.fileURL, workspaceRootURL: rootURL)
    }

    public func presentIndependentFileNotice(for noteURL: URL) {
        guard independentFileNotice == nil else { return }
        independentFileNotice = IndependentFileNotice(noteURL: noteURL.standardizedFileURL)
    }

    public func openParentFolderAsWorkspaceForNotice() {
        guard let notice = independentFileNotice else { return }
        independentFileNotice = nil
        let folderURL = notice.noteURL.deletingLastPathComponent()
        setWorkspaceFolder(folderURL)
    }

    public var activeMarkdownController: MarkdownEditorController? {
        guard let tab = activeTab, tab.kind == .markdown else { return nil }
        return markdownController(for: tab.id)
    }

    public func markdownController(for tabID: UUID) -> MarkdownEditorController {
        if let controller = markdownControllers[tabID] { return controller }
        let controller = MarkdownEditorController()
        controller.onEditingEnded = { [weak self] in
            guard let self, self.isDocumentDirty(tabID) else { return }
            self.saveDocument(tabID)
        }
        controller.onUndoStateChanged = { [weak self] in
            self?.notifyUndoStateChanged()
        }
        markdownControllers[tabID] = controller
        return controller
    }

    public func notifyUndoStateChanged() {
        undoStateVersion += 1
    }

    public var imageRotations: [UUID: Double] = [:]

    public var isNewDocumentSheetPresented = false
    public var preferredNewDocumentType: CLINewDocumentType = .markdown
    public var pendingNewDocumentDirectory: URL?
    public var pendingNewDocumentName: String = ""
    public var isNewGroupSheetPresented = false
    public var isQuickOpenPresented = false
    public var isWorkspaceSwitcherPresented = false
    public var workspacePillFrame: CGRect = .zero
    public var isSlideInSheetPresented = false
    public var isSignaturePadPresented = false
    public var statusMessage: String?

    public var scopedSearchFolderURL: URL?
    public var selectedSidebarPaths: Set<String> = []
    public var lastSelectedSidebarPath: String?
    public var renamingSidebarPath: String?
    public var pendingSidebarDraft: SidebarDraftRequest?
    public var revealScrollTargetPath: String?
    public var renamingTab: TabState?
    public var isSidebarInteractionActive = false

    let fileOps = FileOperationsService()
    @ObservationIgnored var fileWatcher: WorkspaceFileWatcher?
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored var trashedUndoStack: [(records: [TrashedFileRecord], closedTabs: [ClosedTabSnapshot])] = []

    public var headerTitle: String {
        if let group = activeGroup {
            return group.headerTitle(parentWorkspaceName: workspace.name)
        }
        return workspace.name
    }

    public var headerColor: WorkspaceColor {
        activeGroup?.color ?? workspace.color
    }

    public init(
        workspace: Workspace,
        coordinator: AppCoordinator,
        isTemporaryWindow: Bool = false,
        startWorkspaceCountdown: Bool = false
    ) {
        self.workspace = workspace
        self.coordinator = coordinator
        self.isTemporaryWindow = isTemporaryWindow
        let settings = coordinator.appSettings
        self.defaultMarkdownViewMode = settings.defaultMarkdownViewMode
        self.defaultPDFDisplayMode = settings.defaultPDFDisplayMode
        self.isPDFThumbnailsVisible = settings.defaultShowPDFThumbnails

        let isPersistedWS = coordinator.isPersistedWorkspace(workspace.id)
        if !isTemporaryWindow,
           isPersistedWS,
           let lastGroupID = settings.lastActiveGroupID,
           let restoredGroup = coordinator.groups.first(where: {
               $0.id == lastGroupID && ($0.workspaceID == workspace.id || $0.isIndependent)
           }) {
            self.activeGroup = restoredGroup
            self.uiState = (try? coordinator.store.fetchGroupUIState(
                for: restoredGroup.id,
                defaultLeftSidebarVisible: settings.defaultShowLeftSidebar,
                defaultRightInspectorVisible: settings.defaultShowRightInspector
            )) ?? WorkspaceUIState(
                workspaceID: restoredGroup.id,
                isLeftSidebarVisible: settings.defaultShowLeftSidebar,
                isRightInspectorVisible: settings.defaultShowRightInspector
            )
            self.tabs = (try? coordinator.store.fetchGroupTabs(for: restoredGroup.id)) ?? []
            self.tagsByPath = (try? coordinator.store.fetchGroupTags(for: restoredGroup.id)) ?? [:]
        } else if !isTemporaryWindow, isPersistedWS {
            self.activeGroup = nil
            self.uiState = (try? coordinator.store.fetchUIState(
                for: workspace.id,
                defaultLeftSidebarVisible: settings.defaultShowLeftSidebar,
                defaultRightInspectorVisible: settings.defaultShowRightInspector
            )) ?? WorkspaceUIState(
                workspaceID: workspace.id,
                isLeftSidebarVisible: settings.defaultShowLeftSidebar,
                isRightInspectorVisible: settings.defaultShowRightInspector
            )
            self.tabs = (try? coordinator.store.fetchTabs(for: workspace.id)) ?? []
            self.tagsByPath = (try? coordinator.store.fetchTags(for: workspace.id)) ?? [:]
        } else {
            self.activeGroup = nil
            self.uiState = WorkspaceUIState(
                workspaceID: workspace.id,
                isLeftSidebarVisible: settings.defaultShowLeftSidebar,
                isRightInspectorVisible: settings.defaultShowRightInspector
            )
            self.tabs = []
            self.tagsByPath = [:]
        }
        self.expandedFolderPaths = (!isTemporaryWindow && isPersistedWS)
            ? ((try? coordinator.store.fetchExpandedFolders(for: workspace.id)) ?? [])
            : []
        self.externalFilePaths = (!isTemporaryWindow && isPersistedWS)
            ? ((try? coordinator.store.fetchExternalFilePaths(for: workspace.id)) ?? [])
            : []
        self.sidebarSpace = (isTemporaryWindow || !isPersistedWS)
            ? settings.defaultIndependentSidebarSpace
            : settings.defaultWorkspaceSidebarSpace

        restoreTabSelection()
        refreshFileTree()
        loadDocumentsForPanes()
        setupFileWatcher()

        if startWorkspaceCountdown {
            startWorkspaceAutoOpenCountdown()
        }
    }

    deinit {
        workspaceAutoOpenTask?.cancel()
        scrollSaveTask?.cancel()
        statusTask?.cancel()
    }

    public var resolvedSplitLayout: SplitPaneLayoutResult {
        resolveSplitLayout(availableWidth: availableCanvasWidth)
    }

    func resolveSplitLayout(availableWidth: CGFloat) -> SplitPaneLayoutResult {
        layoutCalculator.resolveLayout(
            panes: panes,
            focusedPaneID: uiState.focusedPaneID,
            availableWidth: max(0, availableWidth),
            minimumPaneWidth: minimumPaneWidth,
            preferredLeadingPaneID: preferredLeadingPaneID
        )
    }

    public var maxVisiblePaneCount: Int {
        layoutCalculator.maxVisiblePanes(
            for: availableCanvasWidth,
            minimumPaneWidth: minimumPaneWidth
        )
    }

    func canDragWindow(at point: CGPoint) -> Bool {
        guard !isWorkspaceSwitcherPresented, !isQuickOpenPresented, !isTabSwitcherPresented,
              !(isWorkspaceAutoOpenActive && tabs.isEmpty) else { return false }
        return TitleBarHitRegion.isEmptySpace(at: point, regions: titleBarHitRegions)
    }

    public var canSplitFocusedPane: Bool {
        panes.count < maxVisiblePaneCount && nextStandaloneTab != nil
    }

    private var nextStandaloneTab: TabState? {
        guard let activeTabIndex else { return nil }
        return tabs.dropFirst(activeTabIndex + 1).first(where: { $0.splitGroupID == nil })
            ?? tabs.prefix(activeTabIndex).last(where: { $0.splitGroupID == nil })
    }

    public var targetSplitGroupID: UUID? {
        if let groupID = activeTab?.splitGroupID { return groupID }
        if let groupID = lastActiveSplitGroupID, tabs.contains(where: { $0.splitGroupID == groupID }) {
            return groupID
        }
        return tabs.compactMap(\.splitGroupID).first
    }

    public func splitTabs(in groupID: UUID) -> [TabState] {
        tabs.filter { $0.splitGroupID == groupID }
    }

    func reorderTab(_ sourceID: UUID, relativeTo targetID: UUID, after: Bool, persist: Bool = true) {
        guard sourceID != targetID,
              let source = tabs.first(where: { $0.id == sourceID }),
              let target = tabs.first(where: { $0.id == targetID }),
              source.isPinned == target.isPinned else { return }

        let sharedGroup = source.splitGroupID == target.splitGroupID ? source.splitGroupID : nil
        // A drag within one split changes pane order. Between splits, move the whole group.
        let movesTab: (TabState) -> Bool = { tab in
            tab.id == sourceID || (sharedGroup == nil && source.splitGroupID != nil && tab.splitGroupID == source.splitGroupID)
        }
        let matchesTarget: (TabState) -> Bool = { tab in
            tab.id == targetID || (sharedGroup == nil && target.splitGroupID != nil && tab.splitGroupID == target.splitGroupID)
        }
        var reordered = tabs.filter { !movesTab($0) }
        let destination = after ? reordered.lastIndex(where: matchesTarget) : reordered.firstIndex(where: matchesTarget)
        guard let destination else { return }
        reordered.insert(contentsOf: tabs.filter(movesTab), at: after ? destination + 1 : destination)
        guard reordered.map(\.id) != tabs.map(\.id) else { return }

        if let sharedGroup {
            let widths = splitTabs(in: sharedGroup).map(\.splitWeight)
            let indices = reordered.indices.filter { reordered[$0].splitGroupID == sharedGroup }
            for (index, width) in zip(indices, widths) {
                reordered[index].splitWeight = width
            }
            if activeTab?.splitGroupID == sharedGroup {
                preferredLeadingPaneID = nil
            }
        }

        tabs = reordered
        updateTabOrder()
        if persist {
            persistTabsAndUI()
        }
    }

    func restoreTabOrderSnapshot(_ snapshotTabs: [TabState], activeTabID: UUID?, focusedPaneID: UUID?) {
        let currentByID = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        var restored: [TabState] = []
        restored.reserveCapacity(snapshotTabs.count)
        for snap in snapshotTabs {
            if var live = currentByID[snap.id] {
                live.splitWeight = snap.splitWeight
                restored.append(live)
            }
        }
        for tab in tabs where !restored.contains(where: { $0.id == tab.id }) {
            restored.append(tab)
        }
        tabs = restored
        updateTabOrder()
        if let activeTabID, tabs.contains(where: { $0.id == activeTabID }) {
            uiState.activeTabID = activeTabID
        }
        if let focusedPaneID, tabs.contains(where: { $0.id == focusedPaneID }) {
            uiState.focusedPaneID = focusedPaneID
        }
        preferredLeadingPaneID = nil
        persistTabsAndUI()
    }

    @discardableResult
    func moveTabStep(_ tabID: UUID, direction: Int) -> Bool {
        guard direction != 0, let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        let entries = TabBarEntry.build(from: tabs)

        if let groupID = tab.splitGroupID {
            let members = splitTabs(in: groupID)
            if members.count > 1, let subIdx = members.firstIndex(where: { $0.id == tabID }) {
                let targetSubIdx = subIdx + (direction > 0 ? 1 : -1)
                if members.indices.contains(targetSubIdx) {
                    reorderTab(tabID, relativeTo: members[targetSubIdx].id, after: direction > 0)
                    return true
                }
            }
            guard let entryIdx = entries.firstIndex(where: {
                if case .splitCluster(let gid, _) = $0 { return gid == groupID }
                return false
            }) else { return false }
            let targetEntryIdx = entryIdx + (direction > 0 ? 1 : -1)
            guard entries.indices.contains(targetEntryIdx),
                  entries[targetEntryIdx].isPinned == tab.isPinned else { return false }
            reorderTab(tabID, relativeTo: entries[targetEntryIdx].primaryTabID, after: direction > 0)
            return true
        }

        guard let entryIdx = entries.firstIndex(where: { $0.primaryTabID == tabID }) else { return false }
        let targetEntryIdx = entryIdx + (direction > 0 ? 1 : -1)
        guard entries.indices.contains(targetEntryIdx),
              entries[targetEntryIdx].isPinned == tab.isPinned else { return false }
        reorderTab(tabID, relativeTo: entries[targetEntryIdx].primaryTabID, after: direction > 0)
        return true
    }

    func canMoveTabStep(_ tabID: UUID, direction: Int) -> Bool {
        guard direction != 0, let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        let entries = TabBarEntry.build(from: tabs)
        if let groupID = tab.splitGroupID {
            let members = splitTabs(in: groupID)
            if members.count > 1, let subIdx = members.firstIndex(where: { $0.id == tabID }),
               members.indices.contains(subIdx + (direction > 0 ? 1 : -1)) {
                return true
            }
            guard let entryIdx = entries.firstIndex(where: {
                if case .splitCluster(let gid, _) = $0 { return gid == groupID }
                return false
            }) else { return false }
            let targetIdx = entryIdx + (direction > 0 ? 1 : -1)
            return entries.indices.contains(targetIdx) && entries[targetIdx].isPinned == tab.isPinned
        }
        guard let entryIdx = entries.firstIndex(where: { $0.primaryTabID == tabID }) else { return false }
        let targetIdx = entryIdx + (direction > 0 ? 1 : -1)
        return entries.indices.contains(targetIdx) && entries[targetIdx].isPinned == tab.isPinned
    }

    public var activeTabIndex: Int? {
        guard let activeID = uiState.activeTabID else { return nil }
        return tabs.firstIndex(where: { $0.id == activeID })
    }

    public var activeTab: TabState? {
        guard let idx = activeTabIndex else { return nil }
        return tabs[idx]
    }

    public var dockWindowTitle: String {
        guard let tab = activeTab else {
            if let activeGroup {
                return activeGroup.workspaceID == nil
                    ? activeGroup.name
                    : "\(workspace.name) - \(activeGroup.name)"
            }
            return workspace.name
        }

        let filename = tab.kind == .graph ? tab.title : tab.fileURL.lastPathComponent
        if tab.splitGroupID != nil { return filename }
        if let activeGroup {
            return activeGroup.workspaceID == nil
                ? "\(activeGroup.name) - \(filename)"
                : "\(workspace.name) - \(filename)"
        }
        return isTemporaryWindow ? filename : "\(workspace.name) - \(filename)"
    }

    public var workspaceFileNames: [String] {
        guard let root = workspace.rootURL else { return [] }
        return coordinator.fileSystem.listSupportedFiles(at: root).map { $0.lastPathComponent }
    }

    func openWikiLink(_ target: String, from tab: TabState) {
        openMarkdownLink(MarkdownRenderedLinkClick(target: target, isWikilink: true, openInNewTab: false), from: tab)
    }

    public func resolveMarkdownImageURL(destination: String, isWikilink: Bool, for tabID: UUID) -> URL? {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              isTabInsideWorkspace(tab),
              let index = activeLinkIndex else {
            return nil
        }
        return index.resolveImageURL(destination: destination, isWikilink: isWikilink, from: tab.fileURL)
    }

    public func makeMarkdownImageResolver(for tabID: UUID) -> (@Sendable (String, Bool) -> URL?)? {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              isTabInsideWorkspace(tab),
              let snapshot = activeLinkIndex?.resolverSnapshot() else {
            return nil
        }
        let noteURL = tab.fileURL
        return { destination, isWikilink in
            snapshot.resolveImageURL(destination: destination, isWikilink: isWikilink, from: noteURL)
        }
    }

    public func makeMarkdownLinkMetaResolver(for tabID: UUID) -> (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? {
        guard let tab = tabs.first(where: { $0.id == tabID }) else {
            return nil
        }
        guard isTabInsideWorkspace(tab), let snapshot = activeLinkIndex?.resolverSnapshot() else {
            return { _, isWikilink in
                MarkdownResolvedLinkMeta(isResolved: !isWikilink, tooltipPath: nil)
            }
        }
        let noteURL = tab.fileURL
        return { target, isWikilink in
            switch snapshot.resolveLink(rawTarget: target, isWikilink: isWikilink, from: noteURL) {
            case .resolved(let url, _, let isAmbiguous, let candidates):
                if isAmbiguous && candidates.count > 1 {
                    let rels = candidates.prefix(3).map { snapshot.relativePath(for: $0) }.joined(separator: ", ")
                    return MarkdownResolvedLinkMeta(isResolved: true, tooltipPath: "Multiple matches: \(rels)")
                }
                return MarkdownResolvedLinkMeta(isResolved: true, tooltipPath: snapshot.relativePath(for: url))
            case .unresolved(let clean, _):
                return MarkdownResolvedLinkMeta(isResolved: false, tooltipPath: clean)
            }
        }
    }

    public func resolveMarkdownLinkMeta(target: String, isWikilink: Bool, for tabID: UUID) -> MarkdownResolvedLinkMeta {
        guard let tab = tabs.first(where: { $0.id == tabID }) else {
            return MarkdownResolvedLinkMeta(isResolved: false, tooltipPath: nil)
        }
        guard isTabInsideWorkspace(tab), let index = activeLinkIndex else {
            return MarkdownResolvedLinkMeta(isResolved: !isWikilink, tooltipPath: nil)
        }
        switch index.resolveLink(rawTarget: target, isWikilink: isWikilink, from: tab.fileURL) {
        case .resolved(let url, _, let isAmbiguous, let candidates):
            if isAmbiguous && candidates.count > 1 {
                let rels = candidates.prefix(3).map { relativePath(for: $0) }.joined(separator: ", ")
                return MarkdownResolvedLinkMeta(isResolved: true, tooltipPath: "Multiple matches: \(rels)")
            }
            return MarkdownResolvedLinkMeta(isResolved: true, tooltipPath: relativePath(for: url))
        case .unresolved(let clean, _):
            return MarkdownResolvedLinkMeta(isResolved: false, tooltipPath: clean)
        }
    }

    public func openMarkdownLink(_ click: MarkdownRenderedLinkClick, from sourceTab: TabState) {
        let trimmed = click.target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Same-document heading jump works everywhere (both inside workspaces and in independent files).
        if trimmed.hasPrefix("#") {
            let anchor = String(trimmed.dropFirst())
            scrollTabToHeading(sourceTab.id, anchor: anchor)
            return
        }

        guard isTabInsideWorkspace(sourceTab), let index = activeLinkIndex else {
            if click.isWikilink {
                let key = WorkspaceScopeGate.resolveCanonicalURL(sourceTab.fileURL).path
                if !shownWikilinkNoticePaths.contains(key) {
                    shownWikilinkNoticePaths.insert(key)
                    presentIndependentFileNotice(for: sourceTab.fileURL)
                } else {
                    showStatus("Wikilinks are only available inside a workspace.")
                }
                return
            }
            let rawPath = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? trimmed
            let anchor = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).dropFirst().first.map(String.init)
            let decoded = rawPath.removingPercentEncoding ?? rawPath
            let candidate = URL(fileURLWithPath: decoded, relativeTo: sourceTab.fileURL.deletingLastPathComponent()).standardizedFileURL
            if FileManager.default.fileExists(atPath: candidate.path), DocumentKind.detect(for: candidate) != .unsupported {
                navigateFromMarkdownLink(to: candidate, headingAnchor: anchor, openInNewTab: click.openInNewTab, from: sourceTab)
            } else {
                showStatus("No file named “\(decoded)” was found.")
            }
            return
        }

        switch index.resolveLink(rawTarget: trimmed, isWikilink: click.isWikilink, from: sourceTab.fileURL) {
        case .resolved(let targetURL, let headingAnchor, let isAmbiguous, let candidates):
            let chosenURL: URL
            if isAmbiguous && candidates.count > 1 && canPresentAlerts {
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = "Multiple notes match “\(trimmed)”"
                alert.informativeText = "Choose which note to open:"
                let limited = Array(candidates.prefix(5))
                for url in limited {
                    alert.addButton(withTitle: relativePath(for: url))
                }
                alert.addButton(withTitle: "Cancel")
                let response = alert.runModal()
                let idx = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                guard limited.indices.contains(idx) else { return }
                chosenURL = limited[idx]
            } else {
                chosenURL = targetURL
            }
            navigateFromMarkdownLink(to: chosenURL, headingAnchor: headingAnchor, openInNewTab: click.openInNewTab, from: sourceTab)

        case .unresolved(let cleanTarget, let headingAnchor):
            guard click.isWikilink else {
                showStatus("No file named “\(cleanTarget)” was found.")
                return
            }
            let pathPart = cleanTarget.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pathPart.isEmpty else { return }
            let ext = URL(fileURLWithPath: pathPart).pathExtension.lowercased()
            if !ext.isEmpty && ext != "md" && ext != "markdown" {
                showStatus("File “\(pathPart)” was not found.")
                return
            }
            guard let baseFolder = sourceTab.kind == .markdown ? sourceTab.fileURL.deletingLastPathComponent() : workspace.rootURL else {
                return
            }
            let targetDir = (pathPart.contains("/") ? workspace.rootURL : baseFolder) ?? baseFolder
            switch fileOps.createMarkdownFile(named: pathPart, in: targetDir, defaultExtension: "md", autoSuffixOnCollision: false) {
            case .success(let createdURL):
                expandAncestors(of: createdURL)
                refreshFileTree()
                activeLinkIndex?.updateFile(at: createdURL)
                markdownAssetRevision += 1
                navigateFromMarkdownLink(to: createdURL, headingAnchor: headingAnchor, openInNewTab: click.openInNewTab, from: sourceTab)
                showStatus("Created “\(createdURL.lastPathComponent)”")
            case .failure(let error):
                showStatus("Could not create note “\(pathPart)”: \(error.localizedDescription)", duration: 5)
            }
        }
    }

    private func navigateFromMarkdownLink(
        to targetURL: URL,
        headingAnchor: String?,
        openInNewTab: Bool,
        from sourceTab: TabState
    ) {
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(targetURL)
        let targetKind = DocumentKind.detect(for: canonical)
        guard targetKind != .unsupported, targetKind != .graph else {
            showStatus("Unsupported file type: \(canonical.lastPathComponent)")
            return
        }

        if openInNewTab {
            if let existing = tabs.first(where: { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical.path }) {
                selectTab(existing.id)
                if let headingAnchor {
                    scheduleHeadingScroll(for: existing.id, anchor: headingAnchor)
                }
            } else {
                openFile(canonical, inNewTab: true, allowOutsideWorkspacePrompt: false)
                if let headingAnchor,
                   let opened = tabs.first(where: { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical.path }) {
                    scheduleHeadingScroll(for: opened.id, anchor: headingAnchor)
                }
            }
            return
        }

        let isSourceDirty = markdownDirtyTabs.contains(sourceTab.id) || pdfDirtyTabs.contains(sourceTab.id)
        if sourceTab.kind == .markdown,
           targetKind == .markdown,
           !isSourceDirty,
           let idx = tabs.firstIndex(where: { $0.id == sourceTab.id }) {
            let sourceCanonical = WorkspaceScopeGate.resolveCanonicalURL(sourceTab.fileURL)
            if sourceCanonical.path == canonical.path {
                if let headingAnchor {
                    scrollTabToHeading(sourceTab.id, anchor: headingAnchor)
                }
                return
            }

            let oldCursor = markdownController(for: sourceTab.id).textView?.selectedRange().location ?? 0
            ensureHistoryInitialized(
                for: sourceTab.id,
                fallbackLocation: NavigationLocation(filePath: sourceCanonical.path, cursorLocation: oldCursor)
            )
            tabHistories[sourceTab.id]?.updateCurrentInPlace(
                NavigationLocation(filePath: sourceCanonical.path, cursorLocation: oldCursor)
            )

            tabs[idx].filePath = canonical.path
            tabs[idx].title = canonical.lastPathComponent
            markdownTexts.removeValue(forKey: sourceTab.id)
            documentVersions.removeValue(forKey: sourceTab.id)
            documentLoadErrors.removeValue(forKey: sourceTab.id)
            documentSaveErrors.removeValue(forKey: sourceTab.id)
            documentConflicts.remove(sourceTab.id)
            markdownController(for: sourceTab.id).resetUndoHistory()
            loadDocumentIfNeeded(for: sourceTab.id)

            let targetLocation = resolvedHeadingLocation(anchor: headingAnchor, in: canonical, tabID: sourceTab.id)
            tabHistories[sourceTab.id]?.visit(
                NavigationLocation(
                    filePath: canonical.path,
                    cursorLocation: targetLocation?.characterLocation ?? 0,
                    headingAnchor: headingAnchor
                )
            )
            persistTabsAndUI()
            if let headingAnchor {
                scheduleHeadingScroll(for: sourceTab.id, anchor: headingAnchor)
            }
            return
        }

        openFile(canonical, inNewTab: true, allowOutsideWorkspacePrompt: false)
        if let headingAnchor,
           let opened = tabs.first(where: { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical.path }) {
            scheduleHeadingScroll(for: opened.id, anchor: headingAnchor)
        }
    }

    private func resolvedHeadingLocation(anchor: String?, in noteURL: URL, tabID: UUID) -> MarkdownHeadingInfo? {
        guard let anchor, !anchor.isEmpty else { return nil }
        if let text = markdownTexts[tabID] {
            let headings = WorkspaceLinkParser.parse(markdown: text).headings
            let normalized = WorkspaceLinkParser.headingSlug(anchor)
            if let hit = headings.first(where: { $0.slug == normalized || $0.title.localizedCaseInsensitiveCompare(anchor) == .orderedSame }) {
                return hit
            }
        }
        return activeLinkIndex?.headingMatch(anchor: anchor, in: noteURL)
    }

    private func scheduleHeadingScroll(for tabID: UUID, anchor: String) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            self?.scrollTabToHeading(tabID, anchor: anchor)
        }
    }

    public func scrollTabToHeading(_ tabID: UUID, anchor: String) {
        guard let tab = tabs.first(where: { $0.id == tabID }), tab.kind == .markdown else { return }
        let slug = WorkspaceLinkParser.headingSlug(anchor)
        let heading = resolvedHeadingLocation(anchor: anchor, in: tab.fileURL, tabID: tabID)
        let controller = markdownController(for: tabID)
        if !isNavigatingHistory {
            let oldCursor = controller.textView?.selectedRange().location ?? 0
            let canonicalPath = WorkspaceScopeGate.resolveCanonicalURL(tab.fileURL).path
            ensureHistoryInitialized(
                for: tabID,
                fallbackLocation: NavigationLocation(filePath: canonicalPath, cursorLocation: oldCursor)
            )
            tabHistories[tabID]?.visit(
                NavigationLocation(
                    filePath: canonicalPath,
                    cursorLocation: heading?.characterLocation ?? 0,
                    headingAnchor: anchor
                )
            )
        }
        controller.scrollToHeading(
            slug: heading?.slug ?? slug,
            lineNumber: heading?.lineNumber,
            characterLocation: heading?.characterLocation
        )
    }

    public func activeBacklinks() -> [BacklinkMention] {
        guard let tab = activeTab,
              tab.kind == .markdown,
              isTabInsideWorkspace(tab),
              let index = activeLinkIndex else {
            return []
        }
        return index.backlinks(for: tab.fileURL)
    }

    public func openBacklink(_ mention: BacklinkMention, inNewTab: Bool = false) {
        guard let sourceTab = activeTab else {
            openFile(mention.sourceURL, inNewTab: inNewTab, allowOutsideWorkspacePrompt: false)
            return
        }
        navigateFromMarkdownLink(
            to: mention.sourceURL,
            headingAnchor: mention.headingAnchor,
            openInNewTab: inNewTab,
            from: sourceTab
        )
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard let self,
                  let targetTab = self.tabs.first(where: {
                      WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path
                          == WorkspaceScopeGate.resolveCanonicalURL(mention.sourceURL).path
                  }) else {
                return
            }
            self.jumpToMarkdownLocation(mention.rangeLocation, in: targetTab.id)
        }
    }

    public func openGraphTab() {
        guard isWorkspaceGraphEnabled else {
            showStatus("Open a workspace to use the graph")
            return
        }
        if let existing = tabs.first(where: { $0.kind == .graph }) {
            selectTab(existing.id)
            return
        }
        let tab = TabState(
            workspaceID: workspace.id,
            filePath: "previewpp://graph/\(workspace.id.uuidString)",
            title: "Graph View",
            kind: .graph,
            orderIndex: tabs.count
        )
        tabs.append(tab)
        activateTab(tab.id)
        persistTabsAndUI()
    }

    public func openGraphNode(_ node: GraphNode, inBackground: Bool) {
        guard isWorkspaceGraphEnabled, let rootURL = workspace.rootURL else {
            showStatus("Open a workspace to use the graph")
            return
        }
        if node.isUnresolved {
            switch fileOps.createMarkdownFile(named: node.label, in: rootURL, defaultExtension: "md", autoSuffixOnCollision: false) {
            case .success(let created):
                expandAncestors(of: created)
                refreshFileTree()
                activeLinkIndex?.updateFile(at: created)
                markdownAssetRevision += 1
                openFileInTab(created, activate: !inBackground)
                showStatus("Created “\(created.lastPathComponent)”")
            case .failure(let error):
                showStatus("Could not create note “\(node.label)”: \(error.localizedDescription)", duration: 5)
            }
            return
        }
        guard let url = node.fileURL else { return }
        openFileInTab(url, activate: !inBackground)
    }

    private func openFileInTab(_ url: URL, activate: Bool) {
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(url)
        let kind = DocumentKind.detect(for: canonical)
        guard kind != .unsupported, kind != .graph else { return }
        if let existing = tabs.first(where: { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical.path }) {
            if activate { selectTab(existing.id) }
            return
        }
        let tab = TabState(
            workspaceID: workspace.id,
            filePath: canonical.path,
            title: canonical.lastPathComponent,
            kind: kind,
            orderIndex: tabs.count
        )
        tabs.append(tab)
        if kind == .pdf { newPDFTabIDs.insert(tab.id) }
        if activate {
            activateTab(tab.id)
        } else {
            updateTabOrder()
        }
        persistTabsAndUI()
    }

    public func handleInlineImageContextAction(_ action: InlineImageContextAction, for tabID: UUID) {
        switch action {
        case .openInNewTab(let url):
            openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
        case .copyPath(let url):
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(url.path, forType: .string)
            showStatus("Copied image path")
        case .revealInFinder(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .selectSourceRange(let range):
            guard let tv = markdownController(for: tabID).textView else { return }
            tv.window?.makeFirstResponder(tv)
            let maxLen = (tv.string as NSString).length
            let loc = min(max(0, range.location), maxLen)
            let len = min(max(0, range.length), maxLen - loc)
            let safe = NSRange(location: loc, length: len)
            tv.setSelectedRange(safe)
            tv.scrollRangeToVisible(safe)
        }
    }

    // MARK: - Startup Workspace Countdown & Independent Mode

    public func startWorkspaceAutoOpenCountdown(seconds: Int = 5) {
        workspaceAutoOpenTask?.cancel()
        guard !isTemporaryWindow, tabs.isEmpty, (!coordinator.workspaces.isEmpty || !coordinator.independentGroups.isEmpty) else {
            isWorkspaceAutoOpenActive = false
            workspaceAutoOpenStartedAt = nil
            return
        }
        let clampedSeconds = max(1, seconds)
        let duration = TimeInterval(clampedSeconds)
        let startedAt = Date()
        workspaceAutoOpenDuration = duration
        workspaceAutoOpenStartedAt = startedAt
        workspaceAutoOpenSecondsRemaining = clampedSeconds
        isWorkspaceAutoOpenActive = true
        workspaceAutoOpenTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, self.isWorkspaceAutoOpenActive else { break }
                let elapsed = Date().timeIntervalSince(startedAt)
                let remaining = max(0, duration - elapsed)
                if remaining <= 0 {
                    self.workspaceAutoOpenSecondsRemaining = 0
                    self.completeWorkspaceAutoOpenTimeout()
                    break
                } else {
                    let whole = max(1, Int(ceil(remaining)))
                    if self.workspaceAutoOpenSecondsRemaining != whole {
                        self.workspaceAutoOpenSecondsRemaining = whole
                    }
                }
            }
        }
    }

    /// Advances the startup countdown by 1 second and opens the previous workspace when reaching zero.
    public func stepWorkspaceAutoOpenCountdownTick() {
        guard isWorkspaceAutoOpenActive else { return }
        if workspaceAutoOpenSecondsRemaining > 1 {
            workspaceAutoOpenSecondsRemaining -= 1
        } else {
            workspaceAutoOpenSecondsRemaining = 0
            completeWorkspaceAutoOpenTimeout()
        }
    }

    var workspaceOpenCandidates: [Workspace]?
    private var workspaceChoiceFiles: [URL] = []

    func promptForWorkspace(_ candidates: [Workspace], opening files: [URL]) {
        workspaceOpenCandidates = candidates
        workspaceChoiceFiles = files
        startWorkspaceAutoOpenCountdown()
    }

    private func openPendingWorkspaceFiles() {
        let files = workspaceChoiceFiles
        workspaceChoiceFiles = []
        workspaceOpenCandidates = nil
        for file in files { openFile(file, inNewTab: true, allowOutsideWorkspacePrompt: false) }
    }

    public func completeWorkspaceAutoOpenTimeout() {
        guard isWorkspaceAutoOpenActive, tabs.isEmpty else {
            cancelWorkspaceAutoOpen()
            return
        }
        cancelWorkspaceAutoOpen()
        if workspaceOpenCandidates != nil {
            stayIndependentWindow()
            return
        }
        if let target = coordinator.previousUsedWorkspace {
            switchWorkspace(to: target)
        }
    }

    public func chooseStartupWorkspace(_ target: Workspace) {
        cancelWorkspaceAutoOpen()
        switchWorkspace(to: target)
        openPendingWorkspaceFiles()
    }

    public func chooseStartupGroup(_ group: WorkspaceGroup) {
        cancelWorkspaceAutoOpen()
        switchToGroup(group)
    }

    public func cancelWorkspaceAutoOpen() {
        workspaceAutoOpenTask?.cancel()
        workspaceAutoOpenTask = nil
        workspaceAutoOpenStartedAt = nil
        isWorkspaceAutoOpenActive = false
    }

    public func becomeIndependentWindow() {
        cancelWorkspaceAutoOpen()
        isTemporaryWindow = true
        activeGroup = nil
        sidebarSpace = coordinator.appSettings.defaultIndependentSidebarSpace
        if !coordinator.isPersistedWorkspace(workspace.id) {
            workspace.name = "Independent"
            workspace.rootPath = nil
            workspace.color = .amber
        }
    }

    public func stayIndependentWindow() {
        becomeIndependentWindow()
        openPendingWorkspaceFiles()
        showStatus("Staying in independent window")
    }

    // MARK: - Workspace & Group Switching

    public func switchWorkspace(to newWorkspace: Workspace) {
        guard flushAutosaves() else { return }
        cancelWorkspaceAutoOpen()
        persistTabsAndUI()
        self.isTemporaryWindow = false
        self.activeGroup = nil
        self.sidebarSpace = coordinator.appSettings.defaultWorkspaceSidebarSpace
        self.workspace = newWorkspace
        coordinator.markWorkspaceActive(newWorkspace.id)
        coordinator.markGroupActive(nil)

        reloadStateFromCurrentContext()
    }

    public func switchToGroup(_ group: WorkspaceGroup, isTemporary: Bool = false) {
        guard flushAutosaves() else { return }
        cancelWorkspaceAutoOpen()
        persistTabsAndUI()
        self.isTemporaryWindow = isTemporary
        self.sidebarSpace = isTemporary
            ? coordinator.appSettings.defaultIndependentSidebarSpace
            : coordinator.appSettings.defaultWorkspaceSidebarSpace
        if let parentID = group.workspaceID,
           let parentWS = coordinator.workspaces.first(where: { $0.id == parentID }) {
            self.workspace = parentWS
            if !isTemporary {
                coordinator.markWorkspaceActive(parentWS.id)
            }
        }
        self.activeGroup = group
        if !isTemporary {
            coordinator.markGroupActive(group.id)
        }
        reloadStateFromCurrentContext()
    }

    func didAssignActiveGroup(_ group: WorkspaceGroup, to workspace: Workspace) {
        self.activeGroup = group
        self.workspace = workspace
        expandedFolderPaths = (try? coordinator.store.fetchExpandedFolders(for: workspace.id)) ?? []
        externalFilePaths = (try? coordinator.store.fetchExternalFilePaths(for: workspace.id)) ?? []
        scopedSearchFolderURL = nil
        refreshFileTree()
        updateFileWatcher()
        if !isTemporaryWindow, coordinator.activeSession === self {
            coordinator.markWorkspaceActive(workspace.id)
        }
    }

    public func exitGroup() {
        guard activeGroup != nil, flushAutosaves() else { return }
        persistTabsAndUI()
        self.activeGroup = nil
        coordinator.markGroupActive(nil)
        reloadStateFromCurrentContext()
    }

    public func addFileToActiveGroup(_ url: URL) {
        guard var group = activeGroup else { return }
        let path = url.standardizedFileURL.path
        guard !group.filePaths.contains(path) else { return }
        group.filePaths.append(path)
        coordinator.updateGroup(group)
        self.activeGroup = group
        refreshFileTree()
    }

    public func removeFileFromActiveGroup(_ url: URL) {
        guard var group = activeGroup else { return }
        let path = url.standardizedFileURL.path
        group.filePaths.removeAll { $0 == path }
        coordinator.updateGroup(group)
        self.activeGroup = group
        refreshFileTree()
    }

    public func addFile(_ url: URL, toGroup group: WorkspaceGroup) {
        var updated = group
        let path = url.standardizedFileURL.path
        if !updated.filePaths.contains(path) {
            updated.filePaths.append(path)
            coordinator.updateGroup(updated)
            showStatus("Added \(url.lastPathComponent) to \(group.name)")
        }
    }

    private func reloadStateFromCurrentContext() {
        let settings = coordinator.appSettings
        if let group = activeGroup {
            self.uiState = (try? coordinator.store.fetchGroupUIState(
                for: group.id,
                defaultLeftSidebarVisible: settings.defaultShowLeftSidebar,
                defaultRightInspectorVisible: settings.defaultShowRightInspector
            )) ?? WorkspaceUIState(
                workspaceID: group.id,
                isLeftSidebarVisible: settings.defaultShowLeftSidebar,
                isRightInspectorVisible: settings.defaultShowRightInspector
            )
            self.tabs = (try? coordinator.store.fetchGroupTabs(for: group.id)) ?? []
            self.tagsByPath = (try? coordinator.store.fetchGroupTags(for: group.id)) ?? [:]
        } else {
            self.uiState = (try? coordinator.store.fetchUIState(
                for: workspace.id,
                defaultLeftSidebarVisible: settings.defaultShowLeftSidebar,
                defaultRightInspectorVisible: settings.defaultShowRightInspector
            )) ?? WorkspaceUIState(
                workspaceID: workspace.id,
                isLeftSidebarVisible: settings.defaultShowLeftSidebar,
                isRightInspectorVisible: settings.defaultShowRightInspector
            )
            self.tabs = (try? coordinator.store.fetchTabs(for: workspace.id)) ?? []
            self.tagsByPath = (try? coordinator.store.fetchTags(for: workspace.id)) ?? [:]
        }
        self.expandedFolderPaths = (try? coordinator.store.fetchExpandedFolders(for: workspace.id)) ?? []
        self.externalFilePaths = (try? coordinator.store.fetchExternalFilePaths(for: workspace.id)) ?? []
        restoreTabSelection()

        pdfDocuments.removeAll()
        tabHistories.removeAll()
        newPDFTabIDs.removeAll()
        pdfRedactions.removeAll()
        pdfDirtyTabs.removeAll()
        pdfUndoManagers.removeAll()
        markdownTexts.removeAll()
        markdownDirtyTabs.removeAll()
        autosaveTasks.values.forEach { $0.cancel() }
        autosaveTasks.removeAll()
        documentVersions.removeAll()
        documentLoadErrors.removeAll()
        documentSaveErrors.removeAll()
        documentConflicts.removeAll()
        activePDFSelection = nil
        activeFreeTextSession = nil
        pdfInteractionMode = .browse

        refreshFileTree()
        loadDocumentsForPanes()
        updateFileWatcher()
    }

    public func setWorkspaceFolder(_ url: URL) {
        let granted = LocationPermissionPrompter.shared.requestAccessIfNeeded(
            for: url,
            isDirectory: true,
            reason: "Linking workspace folder.",
            forcePrompt: true
        ) ?? url.standardizedFileURL
        LocationPermissionPrompter.shared.saveBookmark(for: granted)
        if !coordinator.isPersistedWorkspace(workspace.id) || isTemporaryWindow {
            if let existing = coordinator.workspaces.first(where: { $0.rootURL?.standardizedFileURL.path == granted.path }) {
                switchWorkspace(to: existing)
            } else {
                let created = coordinator.createWorkspace(name: granted.lastPathComponent, color: .sage, rootURL: granted)
                switchWorkspace(to: created)
            }
            return
        }
        var updated = workspace
        updated.rootPath = granted.path
        if updated.name == "Study Space" || updated.name == "Workspace" || updated.name == "Independent" {
            updated.name = granted.lastPathComponent
        }
        coordinator.updateWorkspace(updated)
    }

    public func promptAccessForDeniedWorkspaceFolder() {
        guard let root = permissionDeniedFolderURL ?? workspace.rootURL else { return }
        if let granted = LocationPermissionPrompter.shared.promptWithOpenPanel(for: root, isDirectory: true) {
            permissionDeniedFolderURL = nil
            if granted.path != root.standardizedFileURL.path {
                setWorkspaceFolder(granted)
            } else {
                refreshFileTree()
            }
        }
    }

    public func refreshFileTree() {
        permissionDeniedFolderURL = nil
        if let group = activeGroup {
            let nodes: [FileTreeNode] = group.filePaths.compactMap { path in
                let url = URL(fileURLWithPath: path).standardizedFileURL
                let kind = DocumentKind.detect(for: url)
                guard kind != .unsupported else { return nil }
                if let filter = uiState.activeTagFilter, filter != .none {
                    guard tagsByPath[url.path] == filter else { return nil }
                }
                return FileTreeNode(url: url, isDirectory: false, kind: kind)
            }
            fileTree = nodes.sorted(by: FileTreeNode.orderedByName)
            return
        }

        var tree: [FileTreeNode] = []
        if let root = workspace.rootURL {
            guard coordinator.fileSystem.checkDirectoryAccess(at: root) else {
                permissionDeniedFolderURL = root
                fileTree = []
                if let granted = LocationPermissionPrompter.shared.requestAccessIfNeeded(
                    for: root, isDirectory: true,
                    reason: "Preview++ needs access to display files in this workspace folder."
                ) {
                    permissionDeniedFolderURL = nil
                    fileTree = coordinator.fileSystem.buildTree(
                        at: granted, tagMap: tagsByPath, filterTag: uiState.activeTagFilter
                    )
                }
                return
            }
            tree = coordinator.fileSystem.buildTree(at: root, tagMap: tagsByPath, filterTag: uiState.activeTagFilter)
        }
        // Include persistently added external files in the workspace file tree
        for extPath in externalFilePaths {
            let extURL = URL(fileURLWithPath: extPath).standardizedFileURL
            let kind = DocumentKind.detect(for: extURL)
            guard kind != .unsupported else { continue }
            if let filter = uiState.activeTagFilter, filter != .none {
                guard tagsByPath[extURL.path] == filter else { continue }
            }
            if !tree.contains(where: { !$0.isDirectory && $0.url.path == extURL.path }) {
                tree.append(FileTreeNode(url: extURL, isDirectory: false, kind: kind))
            }
        }
        fileTree = tree.sorted(by: FileTreeNode.orderedByName)
    }

    func receiveDroppedFile(_ url: URL, into folder: URL? = nil, openInTab: Bool = false) {
        let file = url.standardizedFileURL
        let kind = DocumentKind.detect(for: file)
        guard file.isFileURL, kind != .unsupported, kind != .graph else {
            showStatus("This file type cannot be added to the workspace.")
            return
        }
        if activeGroup?.isIndependent != true, let root = workspace.rootURL {
            if openInTab, isURLInsideWorkspaceFolder(file, rootURL: root) {
                openFile(file, inNewTab: true, allowOutsideWorkspacePrompt: false)
                return
            }
            let target = folder ?? root
            do {
                let destination = try coordinator.moveWorkspaceFile(file, into: target, root: root, importingInto: workspace.id)
                if openInTab {
                    openFile(destination, inNewTab: true, allowOutsideWorkspacePrompt: false)
                } else if activeGroup != nil {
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
        if openInTab {
            openFile(file, inNewTab: true, allowOutsideWorkspacePrompt: false)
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
        if let group = activeGroup {
            activeGroup = coordinator.groups.first(where: { $0.id == group.id }) ?? group
        }
        if let tag = tagsByPath.removeValue(forKey: source.path) { tagsByPath[destination.path] = tag }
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
        try? coordinator.store.removeExternalFilePath(stdPath, from: workspace.id)
        refreshFileTree()
    }

    // MARK: - Sidebars & Layout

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

    public func toggleLeftSidebar() {
        isSidebarInteractionActive = false
        if isFullScreen {
            leftSidebarOverlay.toggle()
            return
        }
        uiState.isLeftSidebarVisible.toggle()
        saveUIState()
    }

    public func toggleRightInspector() {
        isSidebarInteractionActive = false
        if isFullScreen {
            rightInspectorOverlay.toggle()
            return
        }
        uiState.isRightInspectorVisible.toggle()
        saveUIState()
    }

    public func setTagFilter(_ tag: DocumentTag?) {
        uiState.activeTagFilter = tag == DocumentTag.none ? nil : tag
        saveUIState()
        refreshFileTree()
    }

    public func isFolderExpanded(_ url: URL) -> Bool {
        if uiState.activeTagFilter != nil {
            return true
        }
        return expandedFolderPaths.contains(url.standardizedFileURL.path)
    }

    public func toggleFolderExpanded(_ url: URL) {
        let path = url.standardizedFileURL.path
        let nextExpanded: Bool
        if expandedFolderPaths.contains(path) {
            expandedFolderPaths.remove(path)
            nextExpanded = false
        } else {
            expandedFolderPaths.insert(path)
            nextExpanded = true
        }
        try? coordinator.store.setFolderExpanded(nextExpanded, folderPath: path, in: workspace.id)
    }

    public func selectSidebarSpace(_ space: SidebarSpace) {
        guard !coordinator.appSettings.hiddenSidebarSpaces.contains(space) else { return }
        sidebarSpace = space
        if !uiState.isLeftSidebarVisible {
            uiState.isLeftSidebarVisible = true
            persistTabsAndUI()
        }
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

    var epubSearchReveals: [UUID: EPUBTextRevealRequest] = [:]
    var isWorkspaceContentSearchPresented = false

    func workspaceContentSearchScope() -> (URL?, [URL], [URL: String]) {
        let group = activeGroup
        let root = group == nil ? workspace.rootURL : nil
        let additional = (group?.filePaths ?? externalFilePaths).map { URL(fileURLWithPath: $0) }
        var buffers: [URL: String] = [:]
        for tab in tabs where tab.kind == .markdown {
            buffers[tab.fileURL] = markdownTexts[tab.id]
        }
        return (root, tabs.map(\.fileURL) + additional, buffers)
    }

    func openWorkspaceContentMatch(_ match: WorkspaceContentMatch, query: String) {
        openFile(match.file.url, inNewTab: true, allowOutsideWorkspacePrompt: false)
        guard let tab = activeTab, tab.fileURL == match.file.url else { return }
        switch match.location {
        case .filename:
            break
        case .markdown(let range):
            if markdownViewMode(for: tab.id) == .preview { setMarkdownViewMode(.split, for: tab.id) }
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
        case .pdf(let page, let index):
            if activeFreeTextSession?.tabID == tab.id { finishFreeTextEditing() }
            updateTabPDFPosition(tabID: tab.id, pageIndex: page, zoomScale: tab.zoomScale)
            findQuery = query
            isFindPresented = true
            findMatchIndex = index
        }
    }

    public func openSearch(inFolder folderURL: URL? = nil) {
        scopedSearchFolderURL = folderURL?.standardizedFileURL
        isQuickOpenPresented = true
    }

    // MARK: - Split Panes

    public func focusPane(_ paneID: UUID) {
        isSidebarInteractionActive = false
        guard uiState.focusedPaneID != paneID, panes.contains(where: { $0.tabID == paneID }) else { return }
        let visiblePanes = resolvedSplitLayout.visiblePanes
        activateTab(paneID)
        if visiblePanes.contains(where: { $0.id == paneID }) {
            preferredLeadingPaneID = visiblePanes.first?.id
        }
        saveUIState()
    }

    public func splitFocusedPane(withTabID targetTabID: UUID? = nil) {
        guard let targetID = targetTabID ?? nextStandaloneTab?.id,
              let target = tabs.first(where: { $0.id == targetID }),
              let activeTab, target.id != activeTab.id else { return }

        if target.splitGroupID != nil {
            selectTab(target.id)
        } else if let groupID = activeTab.splitGroupID {
            addTabToSplitGroup(target.id, groupID: groupID)
        } else {
            guard maxVisiblePaneCount >= 2 else {
                showSplitCapacityStatus()
                return
            }
            guard let activeTabIndex else { return }
            let groupID = UUID()
            tabs[activeTabIndex].splitGroupID = groupID
            addTabToSplitGroup(target.id, groupID: groupID)
        }
    }

    public func addTabToSplitGroup(_ tabID: UUID, groupID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID && $0.splitGroupID == nil }) else { return }
        let members = splitTabs(in: groupID)
        guard !members.isEmpty else { return }
        guard members.count < maxVisiblePaneCount else {
            showSplitCapacityStatus()
            return
        }

        var tab = tabs.remove(at: index)
        tab.splitGroupID = groupID
        tab.splitWeight = members.reduce(0) { $0 + ($1.splitWeight ?? 1) } / Double(members.count)
        if let lastIndex = tabs.lastIndex(where: { $0.splitGroupID == groupID }) {
            tabs.insert(tab, at: lastIndex + 1)
        }
        updateTabOrder()
        activateTab(tab.id)
        persistTabsAndUI()
    }

    public func swapSplitPaneTab(atPaneIndex index: Int, withTabID newTabID: UUID) {
        guard let groupID = targetSplitGroupID,
              let newIndex = tabs.firstIndex(where: { $0.id == newTabID && $0.splitGroupID == nil }) else { return }
        let memberIndices = tabs.indices.filter { tabs[$0].splitGroupID == groupID }
        guard memberIndices.indices.contains(index) else { return }
        let oldIndex = memberIndices[index]
        tabs[newIndex].splitGroupID = groupID
        tabs[newIndex].splitWeight = tabs[oldIndex].splitWeight
        clearSplitMembership(at: oldIndex)
        tabs.swapAt(oldIndex, newIndex)
        updateTabOrder()
        activateTab(newTabID)
        persistTabsAndUI()
    }

    public func swapOuterSplitPanes(in groupID: UUID) {
        guard let left = tabs.firstIndex(where: { $0.splitGroupID == groupID }),
              let right = tabs.lastIndex(where: { $0.splitGroupID == groupID }),
              left != right else { return }
        let leftWeight = tabs[left].splitWeight
        let rightWeight = tabs[right].splitWeight
        tabs.swapAt(left, right)
        tabs[left].splitWeight = leftWeight
        tabs[right].splitWeight = rightWeight
        updateTabOrder()
        persistTabsAndUI()
    }

    public func breakSplitGroup(_ groupID: UUID) {
        for index in tabs.indices where tabs[index].splitGroupID == groupID {
            clearSplitMembership(at: index)
        }
        persistTabsAndUI()
    }

    public func closeSplitPane(_ paneID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == paneID }),
              let groupID = tabs[index].splitGroupID else { return }
        let nextTabID = nearbySplitPartner(ofTabAt: index)
        var detachedTab = tabs.remove(at: index)
        detachedTab.splitGroupID = nil
        detachedTab.splitWeight = nil
        if let lastIndex = tabs.lastIndex(where: { $0.splitGroupID == groupID }) {
            tabs.insert(detachedTab, at: lastIndex + 1)
        } else {
            tabs.insert(detachedTab, at: index)
        }
        clearSingleMemberSplit(groupID)
        updateTabOrder()
        if uiState.activeTabID == paneID { activateTab(nextTabID ?? paneID) }
        persistTabsAndUI()
    }

    private func nearbySplitPartner(ofTabAt index: Int) -> UUID? {
        guard let groupID = tabs[index].splitGroupID else { return nil }
        return tabs.dropFirst(index + 1).first(where: { $0.splitGroupID == groupID })?.id
            ?? tabs.prefix(index).last(where: { $0.splitGroupID == groupID })?.id
    }

    func clearSplitMembership(at index: Int) {
        tabs[index].splitGroupID = nil
        tabs[index].splitWeight = nil
    }

    private func clearSingleMemberSplit(_ groupID: UUID) {
        let members = tabs.indices.filter { tabs[$0].splitGroupID == groupID }
        if members.count == 1 { clearSplitMembership(at: members[0]) }
    }

    private func showSplitCapacityStatus() {
        showStatus("Fits up to \(maxVisiblePaneCount) pane(s) at \(Int(minimumPaneWidth)) pt minimum width")
    }

    public func openFileInSplitPane(_ url: URL) {
        let standardized = url.standardizedFileURL
        let kind = DocumentKind.detect(for: standardized)
        guard kind != .unsupported, kind != .graph else {
            showStatus("Unsupported file type: \(standardized.lastPathComponent)")
            return
        }

        if activeGroup != nil {
            addFileToActiveGroup(standardized)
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
            if created.kind == .pdf { newPDFTabIDs.insert(created.id) }
            tab = created
        }

        if tab.splitGroupID != nil || activeTab == nil || activeTab?.id == tab.id {
            activateTab(tab.id)
            persistTabsAndUI()
        } else if panes.count < maxVisiblePaneCount {
            splitFocusedPane(withTabID: tab.id)
        } else {
            activateTab(tab.id)
            persistTabsAndUI()
            showSplitCapacityStatus()
        }
    }

    public func updatePaneWeightsAfterDrag(leftIndex: Int, deltaX: CGFloat) {
        let visiblePanes = resolvedSplitLayout.visiblePanes
        let updated = layoutCalculator.updatedWeightsAfterDrag(
            visiblePanes: visiblePanes,
            leftIndex: leftIndex,
            deltaX: deltaX,
            minimumPaneWidth: minimumPaneWidth
        )
        guard !updated.isEmpty else { return }
        let visibleWeight = visiblePanes.reduce(0) { $0 + $1.pane.weight }
        for index in tabs.indices {
            if let weight = updated[tabs[index].id] {
                tabs[index].splitWeight = weight * visibleWeight
            }
        }
        persistTabsAndUI()
    }

    // MARK: - Tabs & Document Lifecycle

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

    private func isURLInsideWorkspaceFolder(_ fileURL: URL, rootURL: URL) -> Bool {
        WorkspaceScopeGate.isInsideWorkspace(fileURL: fileURL, workspaceRootURL: rootURL)
    }

    private func unloadCachedResources(for tabID: UUID) {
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
    }

    public func selectTab(_ tabID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        activateTab(tabID)
        saveUIState()
    }

    public func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectTab(tabs[index].id)
    }

    public static let pdfDisplayModes: [PDFDisplayMode] = [
        .singlePage,
        .singlePageContinuous,
        .twoUp,
        .twoUpContinuous
    ]

    func setPDFDisplayMode(_ mode: PDFDisplayMode) {
        guard let index = activeTabIndex, tabs[index].kind == .pdf,
              let layout = DefaultPDFDisplayMode.allCases.first(where: { Self.mapPDFDisplayMode($0) == mode }) else { return }
        tabs[index].pdfLayout = layout
        persistTabsAndUI()
        if activeTab?.kind == .pdf, activeZoomMode == .fitPage, mode.isContinuous {
            zoomToFitWidth()
        }
    }

    public func cyclePDFDisplayMode(by delta: Int) {
        let modes = Self.pdfDisplayModes
        let currentIndex = modes.firstIndex(of: pdfDisplayMode) ?? 1
        let nextIndex = (currentIndex + delta + modes.count) % modes.count
        setPDFDisplayMode(modes[nextIndex])
        let label = switch pdfDisplayMode {
        case .singlePage: "Single Page"
        case .singlePageContinuous: "Continuous Scroll"
        case .twoUp: "Two Pages"
        case .twoUpContinuous: "Two Pages Continuous"
        @unknown default: "View Mode"
        }
        showStatus(label)
    }

    public func requestCloseTab(_ tabID: UUID) {
        closeTab(tabID)
    }

    var hasDirtyDocuments: Bool {
        !markdownDirtyTabs.isEmpty || !pdfDirtyTabs.isEmpty
    }

    func flushAutosaves() -> Bool {
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        var succeeded = true
        for tab in tabs where isDocumentDirty(tab.id) {
            if !saveDocument(tab.id) { succeeded = false }
        }
        return succeeded
    }

    func isDocumentDirty(_ tabID: UUID) -> Bool {
        pdfDirtyTabs.contains(tabID) || markdownDirtyTabs.contains(tabID)
    }

    private func scheduleAutosave(_ tabID: UUID) {
        autosaveTasks[tabID]?.cancel()
        autosaveTasks[tabID] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
            guard let self else { return }
            self.autosaveTasks.removeValue(forKey: tabID)
            if self.isDocumentDirty(tabID) { self.saveDocument(tabID) }
        }
    }

    public func closeTab(_ tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if activeFreeTextSession?.tabID == tabID { finishFreeTextEditing() }
        if isDocumentDirty(tabID), !saveDocument(tabID) { return }
        let closingTab = tabs[index]
        coordinator.recordClosedTab(
            closingTab,
            epubChapterIndex: epubChapterIndices[tabID],
            in: self,
            atIndex: index
        )
        let splitPartnerID = nearbySplitPartner(ofTabAt: index)
        tabs.remove(at: index)
        if let groupID = closingTab.splitGroupID { clearSingleMemberSplit(groupID) }
        unloadCachedResources(for: tabID)
        forgetMarkdownView(for: tabID)
        updateTabOrder()

        if uiState.activeTabID == tabID {
            let neighborID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
            activateTab(splitPartnerID ?? neighborID)
        }
        persistTabsAndUI()

        if tabs.isEmpty, let group = activeGroup {
            coordinator.deleteGroup(id: group.id)
        }
        if tabs.isEmpty, isTemporaryWindow {
            coordinator.closeWindow(for: self)
        }
    }

    public func restoreClosedTab(_ snapshot: ClosedTabSnapshot, groupSnapshot: WorkspaceGroup? = nil) {
        if isWorkspaceAutoOpenActive {
            becomeIndependentWindow()
        }

        let standardized = snapshot.fileURL.standardizedFileURL
        guard FileManager.default.fileExists(atPath: standardized.path) else {
            showStatus("“\(snapshot.title)” no longer exists on disk")
            return
        }

        if let groupSnapshot, activeGroup == nil {
            if let existingGroup = coordinator.groups.first(where: { $0.id == groupSnapshot.id }) {
                switchToGroup(existingGroup, isTemporary: isTemporaryWindow)
            } else {
                let recreated = coordinator.createGroup(
                    name: groupSnapshot.name,
                    workspaceID: groupSnapshot.workspaceID,
                    color: groupSnapshot.color,
                    filePaths: groupSnapshot.filePaths
                )
                switchToGroup(recreated, isTemporary: isTemporaryWindow)
            }
        }

        if activeGroup != nil {
            addFileToActiveGroup(standardized)
        }

        if let existing = tabs.first(where: { $0.filePath == standardized.path }) {
            selectTab(existing.id)
            showStatus("Reopened “\(existing.title)”")
            return
        }

        var insertAt = min(max(0, snapshot.orderIndex), tabs.count)
        if insertAt > 0, insertAt < tabs.count,
           let groupID = tabs[insertAt - 1].splitGroupID, tabs[insertAt].splitGroupID == groupID,
           let lastIndex = tabs.lastIndex(where: { $0.splitGroupID == groupID }) {
            insertAt = lastIndex + 1
        }
        let restored = TabState(
            workspaceID: workspace.id,
            filePath: standardized.path,
            title: snapshot.title,
            kind: snapshot.kind,
            pdfPageIndex: snapshot.pdfPageIndex,
            scrollOffsetY: snapshot.scrollOffsetY,
            zoomScale: snapshot.zoomScale,
            zoomMode: snapshot.zoomMode ?? .fitWidth,
            pdfLayout: snapshot.pdfLayout,
            markdownLayout: snapshot.markdownLayout,
            orderIndex: insertAt
        )
        tabs.insert(restored, at: insertAt)
        updateTabOrder()
        if let chapter = snapshot.epubChapterIndex, snapshot.kind == .epub {
            epubChapterIndices[restored.id] = chapter
        }
        activateTab(restored.id)
        persistTabsAndUI()
        showStatus("Reopened “\(restored.title)”")
    }

    public func restoreMissingClosedTabs(_ snapshots: [ClosedTabSnapshot], activeIndex: Int?) {
        guard !snapshots.isEmpty else { return }
        var restoredTabsBySnapshotIndex: [Int: UUID] = [:]
        for (idx, snapshot) in snapshots.enumerated() {
            let standardized = snapshot.fileURL.standardizedFileURL
            guard FileManager.default.fileExists(atPath: standardized.path) else { continue }
            if let existing = tabs.first(where: { $0.filePath == standardized.path }) {
                restoredTabsBySnapshotIndex[idx] = existing.id
                continue
            }
            let tab = TabState(
                workspaceID: workspace.id,
                filePath: standardized.path,
                title: snapshot.title,
                kind: snapshot.kind,
                pdfPageIndex: snapshot.pdfPageIndex,
                scrollOffsetY: snapshot.scrollOffsetY,
                zoomScale: snapshot.zoomScale,
                zoomMode: snapshot.zoomMode ?? .fitWidth,
                pdfLayout: snapshot.pdfLayout,
                markdownLayout: snapshot.markdownLayout,
                orderIndex: tabs.count
            )
            tabs.append(tab)
            if let chapter = snapshot.epubChapterIndex, snapshot.kind == .epub {
                epubChapterIndices[tab.id] = chapter
            }
            restoredTabsBySnapshotIndex[idx] = tab.id
        }
        if let activeIndex, let targetID = restoredTabsBySnapshotIndex[activeIndex] {
            activateTab(targetID)
        } else if uiState.activeTabID == nil, let first = tabs.first {
            activateTab(first.id)
        }
        persistTabsAndUI()
    }

    public func restoreClosedSessionTabs(_ snapshots: [ClosedTabSnapshot], activeIndex: Int?) {
        tabs.removeAll()
        epubChapterIndices.removeAll()
        markdownControllers.removeAll()
        var restoredActiveID: UUID?
        for (index, snapshot) in snapshots.enumerated() {
            let standardized = snapshot.fileURL.standardizedFileURL
            guard FileManager.default.fileExists(atPath: standardized.path) else { continue }
            let tab = TabState(
                workspaceID: workspace.id,
                filePath: standardized.path,
                title: snapshot.title,
                kind: snapshot.kind,
                pdfPageIndex: snapshot.pdfPageIndex,
                scrollOffsetY: snapshot.scrollOffsetY,
                zoomScale: snapshot.zoomScale,
                zoomMode: snapshot.zoomMode ?? .fitWidth,
                pdfLayout: snapshot.pdfLayout,
                markdownLayout: snapshot.markdownLayout,
                orderIndex: tabs.count,
                splitGroupID: snapshot.splitGroupID,
                splitWeight: snapshot.splitWeight
            )
            tabs.append(tab)
            if index == activeIndex { restoredActiveID = tab.id }
            if let chapter = snapshot.epubChapterIndex, snapshot.kind == .epub {
                epubChapterIndices[tab.id] = chapter
            }
        }
        restoreTabSelection()
        activateTab(restoredActiveID ?? uiState.activeTabID)
    }

    public func loadDocumentIfNeeded(for tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              documentLoadErrors[tabID] == nil else { return }
        do {
            switch tab.kind {
            case .pdf:
                guard pdfDocuments[tabID] == nil else { return }
                let (document, version) = try DocumentFileVersion.checkedRead(at: tab.fileURL) {
                    try coordinator.pdfEngine.openDocument(at: tab.fileURL)
                }
                pdfDocuments[tabID] = document
                pdfRevisions[tabID] = 0
                documentVersions[tabID] = version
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

    public func updateTabPDFPosition(
        tabID: UUID,
        pageIndex: Int,
        zoomScale: Double,
        zoomMode: TabZoomMode? = nil,
        recordHistoryJump: Bool = false
    ) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let oldPage = tabs[idx].pdfPageIndex
        if oldPage != pageIndex,
           let session = activeFreeTextSession,
           session.tabID == tabID,
           session.pageIndex != pageIndex {
            finishFreeTextEditing()
        }
        let resolvedMode = zoomMode ?? tabs[idx].zoomMode
        guard oldPage != pageIndex
            || abs(tabs[idx].zoomScale - zoomScale) > 0.004
            || tabs[idx].zoomMode != resolvedMode else { return }
        tabs[idx].pdfPageIndex = pageIndex
        tabs[idx].zoomScale = zoomScale
        tabs[idx].zoomMode = resolvedMode
        if !isNavigatingHistory && oldPage != pageIndex {
            ensureHistoryInitialized(for: tabID, fallbackLocation: NavigationLocation(pageIndex: oldPage))
            let newLoc = NavigationLocation(pageIndex: pageIndex)
            if recordHistoryJump || abs(pageIndex - oldPage) > 2 {
                tabHistories[tabID]?.visit(newLoc)
            } else {
                tabHistories[tabID]?.updateCurrentInPlace(newLoc)
            }
        }
        try? coordinator.store.updateTabPosition(
            tabID: tabID,
            pdfPageIndex: pageIndex,
            scrollOffsetY: tabs[idx].scrollOffsetY,
            zoomScale: zoomScale,
            zoomMode: resolvedMode
        )
    }

    public func updateTabZoomMode(_ mode: TabZoomMode, for tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        guard tabs[idx].zoomMode != mode else { return }
        tabs[idx].zoomMode = mode
        try? coordinator.store.updateTabPosition(
            tabID: tabID,
            pdfPageIndex: tabs[idx].pdfPageIndex,
            scrollOffsetY: tabs[idx].scrollOffsetY,
            zoomScale: tabs[idx].zoomScale,
            zoomMode: mode
        )
    }

    // MARK: - Tags (todo, doing, done)

    public func tag(for filePath: String) -> DocumentTag {
        let normalized = URL(fileURLWithPath: filePath).standardizedFileURL.path
        return tagsByPath[normalized] ?? .none
    }

    public func setTag(_ tag: DocumentTag, for url: URL) {
        let source = url.standardizedFileURL
        let previousTag = self.tag(for: source.path)
        let ext = source.pathExtension
        var stem = source.deletingPathExtension().lastPathComponent
        if previousTag != .none, stem.hasSuffix(" #" + previousTag.rawValue) {
            stem.removeLast(previousTag.rawValue.count + 2)
        }
        let name = stem + (tag == .none ? "" : " #" + tag.rawValue) + (ext.isEmpty ? "" : "." + ext)
        let normalized: String
        do {
            normalized = try coordinator.renameWorkspaceItem(source, to: name).path
        } catch {
            showStatus("Could not tag \(source.lastPathComponent). \(error.localizedDescription)", duration: 6)
            return
        }
        if tag == .none {
            tagsByPath.removeValue(forKey: normalized)
        } else {
            tagsByPath[normalized] = tag
        }
        if let group = activeGroup {
            try? coordinator.store.setGroupTag(tag, for: normalized, in: group.id)
        } else {
            try? coordinator.store.setTag(tag, for: normalized, in: workspace.id)
        }
        refreshFileTree()
    }

    // MARK: - Markdown Actions

    public func updateMarkdownText(_ newValue: String, for tabID: UUID) {
        guard let oldValue = markdownTexts[tabID], !oldValue.utf8.elementsEqual(newValue.utf8) else { return }
        markdownTexts[tabID] = newValue
        markdownDirtyTabs.insert(tabID)
        scheduleAutosave(tabID)
    }

    func insertMarkdownAttachments(urls: [URL], imageData: Data?, into tabID: UUID) -> String? {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .markdown else { return nil }
        guard isTabInsideWorkspace(tab), let rootURL = workspace.rootURL else {
            presentIndependentFileNotice(for: tab.fileURL)
            return nil
        }

        let settings = coordinator.appSettings
        let folder = coordinator.fileSystem.markdownAttachmentFolderURL(
            for: tab.fileURL,
            workspaceRootURL: rootURL,
            mode: settings.attachmentFolderMode,
            customFolderName: settings.customAttachmentFolderName
        )

        var linkedURLs: [URL] = []
        var failure: Error?
        let imageURLs = urls.filter {
            WorkspaceLinkParser.isImageExtension($0.pathExtension)
                || UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
        }
        for source in imageURLs {
            if WorkspaceScopeGate.isInsideWorkspace(fileURL: source, workspaceRootURL: rootURL) {
                linkedURLs.append(WorkspaceScopeGate.resolveCanonicalURL(source))
                continue
            }
            do {
                linkedURLs.append(try coordinator.fileSystem.copyAttachmentAtomically(from: source, to: folder))
            } catch {
                failure = error
            }
        }
        if let imageData {
            do {
                linkedURLs.append(try coordinator.fileSystem.writeAttachmentAtomically(data: imageData, extension: "png", to: folder))
            } catch {
                failure = error
            }
        }
        if let failure {
            showStatus("Could not save an attachment. \(failure.localizedDescription)", duration: 6)
        }
        guard !linkedURLs.isEmpty else { return nil }
        refreshFileTree()
        activeLinkIndex?.scheduleRebuild()
        markdownAssetRevision += 1
        return linkedURLs.map {
            coordinator.fileSystem.formatAttachmentLink(to: $0, from: tab.fileURL, format: settings.markdownLinkFormat)
        }.joined(separator: "\n")
    }

    public func handleAsyncMarkdownImageInsert(
        urls: [URL],
        imageData: Data?,
        insertionRange: NSRange,
        in textView: NSTextView,
        for tabID: UUID
    ) {
        guard let tab = tabs.first(where: { $0.id == tabID }), tab.kind == .markdown else { return }
        guard isTabInsideWorkspace(tab), let rootURL = workspace.rootURL else {
            presentIndependentFileNotice(for: tab.fileURL)
            return
        }

        let imageURLs = urls.filter {
            WorkspaceLinkParser.isImageExtension($0.pathExtension)
                || UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
        }
        guard !imageURLs.isEmpty || imageData != nil else { return }

        let largeThresholdBytes: Int64 = 5 * 1024 * 1024
        let isLargeTransfer = (imageData.map { Int64($0.count) > largeThresholdBytes } ?? false)
            || imageURLs.contains { source in
                guard !WorkspaceScopeGate.isInsideWorkspace(fileURL: source, workspaceRootURL: rootURL) else { return false }
                let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                return size > largeThresholdBytes
            }

        let settings = coordinator.appSettings
        let mode = settings.attachmentFolderMode
        let customFolder = settings.customAttachmentFolderName
        let linkFormat = settings.markdownLinkFormat
        let noteURL = tab.fileURL

        if !isLargeTransfer {
            if let linkText = insertMarkdownAttachments(urls: imageURLs, imageData: imageData, into: tabID) {
                textView.insertText(linkText, replacementRange: insertionRange)
                updateMarkdownText(textView.string, for: tabID)
                activeLinkIndex?.updateFile(at: noteURL, overrideMarkdownText: textView.string)
            }
            return
        }

        let token = UUID()
        let placeholder = "<!-- Uploading image… (\(token.uuidString.prefix(8))) -->"
        pendingUploadTokens[placeholder] = token
        textView.insertText(placeholder, replacementRange: insertionRange)
        updateMarkdownText(textView.string, for: tabID)

        let fileSystem = coordinator.fileSystem
        Task.detached(priority: .userInitiated) {
            let folder = fileSystem.markdownAttachmentFolderURL(
                for: noteURL,
                workspaceRootURL: rootURL,
                mode: mode,
                customFolderName: customFolder
            )
            var linkedURLs: [URL] = []
            var firstError: Error?
            for source in imageURLs {
                if WorkspaceScopeGate.isInsideWorkspace(fileURL: source, workspaceRootURL: rootURL) {
                    linkedURLs.append(WorkspaceScopeGate.resolveCanonicalURL(source))
                    continue
                }
                do {
                    linkedURLs.append(try fileSystem.copyAttachmentAtomically(from: source, to: folder))
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            if let imageData {
                do {
                    linkedURLs.append(try fileSystem.writeAttachmentAtomically(data: imageData, extension: "png", to: folder))
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            let links = linkedURLs.map {
                fileSystem.formatAttachmentLink(to: $0, from: noteURL, format: linkFormat)
            }.joined(separator: "\n")

            await MainActor.run { [weak self, weak textView] in
                guard let self else { return }
                let stillActive = self.pendingUploadTokens.removeValue(forKey: placeholder) == token
                guard stillActive else { return }
                if let firstError {
                    self.showStatus("Could not save an attachment. \(firstError.localizedDescription)", duration: 6)
                }
                guard !links.isEmpty else { return }
                if let tv = textView ?? self.markdownController(for: tabID).textView {
                    let nsText = tv.string as NSString
                    let foundRange = nsText.range(of: placeholder)
                    // If the user undid the placeholder (`⌘Z`), cancel completing the link insertion.
                    if foundRange.location == NSNotFound { return }
                    tv.insertText(links, replacementRange: foundRange)
                    self.updateMarkdownText(tv.string, for: tabID)
                    self.activeLinkIndex?.updateFile(at: noteURL, overrideMarkdownText: tv.string)
                } else if let current = self.markdownTexts[tabID], current.contains(placeholder) {
                    let updated = current.replacingOccurrences(of: placeholder, with: links)
                    self.updateMarkdownText(updated, for: tabID)
                    self.activeLinkIndex?.updateFile(at: noteURL, overrideMarkdownText: updated)
                }
                self.refreshFileTree()
                self.activeLinkIndex?.scheduleRebuild()
                self.markdownAssetRevision += 1
            }
        }
    }

    public func handleRenderedMarkdownImageDrop(urls: [URL], imageData: Data?, for tabID: UUID) {
        guard let linkText = insertMarkdownAttachments(urls: urls, imageData: imageData, into: tabID) else { return }
        if let tv = markdownController(for: tabID).textView {
            let current = tv.string
            let prefix = current.isEmpty || current.hasSuffix("\n") ? "" : "\n\n"
            let endRange = NSRange(location: (current as NSString).length, length: 0)
            tv.insertText(prefix + linkText, replacementRange: endRange)
            updateMarkdownText(tv.string, for: tabID)
        } else {
            let current = markdownTexts[tabID] ?? ""
            let prefix = current.isEmpty || current.hasSuffix("\n") ? "" : "\n\n"
            updateMarkdownText(current + prefix + linkText, for: tabID)
        }
        if let tab = tabs.first(where: { $0.id == tabID }) {
            activeLinkIndex?.updateFile(at: tab.fileURL, overrideMarkdownText: markdownTexts[tabID])
        }
    }

    public func saveActiveDocument() {
        guard let tabID = activeTab?.id else { return }
        _ = saveDocument(tabID)
    }

    @discardableResult
    func saveDocument(_ tabID: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        if activeFreeTextSession?.tabID == tabID { finishFreeTextEditing() }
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
            let session = activeFreeTextSession.flatMap { $0.tabID == tab.id ? $0 : nil }
            let editing = session?.annotation
            let wasDisplayed = editing?.shouldDisplay ?? true
            let omittedPage = session?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
                ? editing?.page : nil
            if let editing, let omittedPage {
                omittedPage.removeAnnotation(editing)
            } else {
                editing?.shouldDisplay = true
            }
            defer {
                if let editing, let omittedPage { omittedPage.addAnnotation(editing) }
                editing?.shouldDisplay = wasDisplayed
            }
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

    public func disarmAllTools() {
        pdfInteractionMode = .browse
        pendingSignatureForPlacement = nil
        pendingImageForPlacement = nil
        finishFreeTextEditing()
        armedMarkdownFormat = nil
    }

    public func setTagForActiveDocument(_ tag: DocumentTag) {
        guard let tab = activeTab else { return }
        let current = self.tag(for: tab.filePath)
        setTag(current == tag ? .none : tag, for: tab.fileURL)
    }

    public func markdownViewMode(for tabID: UUID) -> MarkdownViewMode {
        tabs.first(where: { $0.id == tabID })?.markdownLayout ?? defaultMarkdownViewMode
    }

    public func setMarkdownViewMode(_ mode: MarkdownViewMode, for tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[index].markdownLayout = mode
        persistTabsAndUI()
    }

    func updateDefaultMarkdownViewMode(_ mode: MarkdownViewMode) {
        guard defaultMarkdownViewMode != mode else { return }
        for index in tabs.indices where tabs[index].kind == .markdown && tabs[index].markdownLayout == nil {
            tabs[index].markdownLayout = defaultMarkdownViewMode
        }
        persistTabsAndUI()
        defaultMarkdownViewMode = mode
    }

    private func forgetMarkdownView(for tabID: UUID) {
        markdownControllers.removeValue(forKey: tabID)
    }

    public func cycleMarkdownViewMode() {
        guard let tab = activeTab, tab.kind == .markdown else { return }
        let next: MarkdownViewMode = switch markdownViewMode(for: tab.id) {
        case .edit: .split
        case .split: .preview
        case .preview: .edit
        }
        setMarkdownViewMode(next, for: tab.id)
    }

    public func triggerMarkdownFormat(_ format: MarkdownArmedFormat) {
        guard let markdownController = activeMarkdownController else { return }
        if markdownController.hasSelection {
            markdownController.applyArmedFormat(format)
            armedMarkdownFormat = nil
            showStatus("Applied \(format.displayName)")
        } else if armedMarkdownFormat == format {
            armedMarkdownFormat = nil
            showStatus("\(format.displayName) disarmed")
        } else {
            armedMarkdownFormat = format
            showStatus("\(format.displayName) armed — select any text to apply")
        }
    }

    public func autoFormatActiveMarkdown() {
        guard let tab = activeTab, tab.kind == .markdown else { return }
        let current = markdownTexts[tab.id] ?? ""
        let binding = Binding<String>(
            get: { [weak self] in self?.markdownTexts[tab.id] ?? current },
            set: { [weak self] in self?.updateMarkdownText($0, for: tab.id) }
        )
        markdownController(for: tab.id).formatDocument(updating: binding)
        showStatus("Formatted Markdown")
    }

    public func rotateActiveDocument(by degrees: Int) {
        guard let tab = activeTab else { return }
        switch tab.kind {
        case .pdf:
            rotateCurrentPDFPage(by: degrees)
        case .image:
            imageRotations[tab.id, default: 0] += Double(degrees)
        case .markdown, .epub, .graph, .unsupported:
            break
        }
    }

    // MARK: - Undo / Redo, Zoom, Navigation, Find, Print & Export

    private var activeEditableTextViewUndoManager: UndoManager? {
        guard let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
              textView.isEditable else {
            return nil
        }
        return textView.undoManager
    }

    private var hasDocumentUndo: Bool {
        if activeEditableTextViewUndoManager?.canUndo == true {
            return true
        }
        guard let tab = activeTab else { return false }
        switch tab.kind {
        case .pdf:
            return pdfUndoManagers[tab.id]?.canUndo ?? false
        case .markdown:
            return markdownController(for: tab.id).canUndo
        case .epub, .image, .graph, .unsupported:
            return false
        }
    }

    public var canUndoActiveDocument: Bool {
        _ = undoStateVersion
        return hasDocumentUndo || !trashedUndoStack.isEmpty
    }

    public var canRedoActiveDocument: Bool {
        _ = undoStateVersion
        if activeEditableTextViewUndoManager?.canRedo == true {
            return true
        }
        guard let tab = activeTab else { return false }
        switch tab.kind {
        case .pdf:
            return pdfUndoManagers[tab.id]?.canRedo ?? false
        case .markdown:
            return markdownController(for: tab.id).canRedo
        case .epub, .image, .graph, .unsupported:
            return false
        }
    }

    public func undoActiveDocument() {
        if let tvUndo = activeEditableTextViewUndoManager, tvUndo.canUndo {
            tvUndo.undo()
            undoStateVersion += 1
            return
        }
        if hasDocumentUndo, let tab = activeTab {
            switch tab.kind {
            case .pdf:
                guard let manager = pdfUndoManagers[tab.id], manager.canUndo else { return }
                let actionName = manager.undoActionName
                manager.undo()
                undoStateVersion += 1
                markPDFDirty(tab.id)
                showStatus("Undid \(actionName.isEmpty ? "action" : actionName)")
                return
            case .markdown:
                markdownController(for: tab.id).undo()
                undoStateVersion += 1
                return
            case .epub, .image, .graph, .unsupported:
                break
            }
        }
        _ = undoLastFileOperation()
    }

    public func redoActiveDocument() {
        if let tvUndo = activeEditableTextViewUndoManager, tvUndo.canRedo {
            tvUndo.redo()
            undoStateVersion += 1
            return
        }
        guard let tab = activeTab else { return }
        switch tab.kind {
        case .pdf:
            guard let manager = pdfUndoManagers[tab.id], manager.canRedo else { return }
            let actionName = manager.redoActionName
            manager.redo()
            undoStateVersion += 1
            markPDFDirty(tab.id)
            showStatus("Redid \(actionName.isEmpty ? "action" : actionName)")
        case .markdown:
            markdownController(for: tab.id).redo()
            undoStateVersion += 1
        case .epub, .image, .graph, .unsupported:
            break
        }
    }

    func finishPDFOpenZoom(for tabID: UUID) {
        newPDFTabIDs.remove(tabID)
    }

    public func updatePDFFitMetrics(_ metrics: PDFZoomFitMetrics, for tabID: UUID) {
        pdfFitMetricsByTab[tabID] = metrics
    }

    public func zoomToFitWidth() {
        guard let idx = activeTabIndex else { return }
        let tabID = tabs[idx].id
        guard tabs[idx].kind == .pdf || tabs[idx].kind == .image else { return }
        tabs[idx].zoomMode = .fitWidth
        if tabs[idx].kind == .pdf {
            pdfFitWidthRevisions[tabID, default: 0] += 1
        }
        try? coordinator.store.updateTabPosition(
            tabID: tabID,
            pdfPageIndex: tabs[idx].pdfPageIndex,
            scrollOffsetY: tabs[idx].scrollOffsetY,
            zoomScale: tabs[idx].zoomScale,
            zoomMode: .fitWidth
        )
        if let metrics = pdfFitMetricsByTab[tabID], tabs[idx].kind == .pdf {
            showStatus("Fit Width (\(Int((metrics.fitWidthScale * 100).rounded()))%)")
        } else {
            showStatus("Fit Width")
        }
    }

    public func zoomToFitHeight() {
        guard let idx = activeTabIndex else { return }
        let tabID = tabs[idx].id
        guard tabs[idx].kind == .pdf || tabs[idx].kind == .image else { return }
        tabs[idx].zoomMode = .fitPage
        if tabs[idx].kind == .pdf {
            pdfFitHeightRevisions[tabID, default: 0] += 1
        }
        try? coordinator.store.updateTabPosition(
            tabID: tabID,
            pdfPageIndex: tabs[idx].pdfPageIndex,
            scrollOffsetY: tabs[idx].scrollOffsetY,
            zoomScale: tabs[idx].zoomScale,
            zoomMode: .fitPage
        )
        if let metrics = pdfFitMetricsByTab[tabID], tabs[idx].kind == .pdf {
            showStatus("Fit Height (\(Int((metrics.fitHeightScale * 100).rounded()))%)")
        } else {
            showStatus("Fit Height")
        }
    }

    public func zoomActiveDocument(by delta: Double?, reset: Bool = false, fit: Bool = false) {
        guard let idx = activeTabIndex else { return }
        let tab = tabs[idx]
        switch tab.kind {
        case .pdf:
            if fit {
                tabs[idx].zoomMode = .fitPage
                pdfFitRevisions[tab.id, default: 0] += 1
            } else if reset {
                tabs[idx].zoomMode = .custom
                tabs[idx].zoomScale = 1.0
                pdfZoomRevisions[tab.id, default: 0] += 1
            } else {
                tabs[idx].zoomMode = .custom
                let current = tab.zoomScale > 0.09 ? tab.zoomScale : 1.0
                let result = PDFZoomSnapCalculator.nextScale(
                    currentScale: current,
                    delta: delta ?? 0,
                    fitMetrics: pdfFitMetricsByTab[tab.id]
                )
                tabs[idx].zoomScale = result.scale
                pdfZoomRevisions[tab.id, default: 0] += 1
                if let snapped = result.snappedTo {
                    showStatus("\(snapped.rawValue) (\(Int((result.scale * 100).rounded()))%)")
                }
            }
            try? coordinator.store.updateTabPosition(
                tabID: tab.id,
                pdfPageIndex: tabs[idx].pdfPageIndex,
                scrollOffsetY: tabs[idx].scrollOffsetY,
                zoomScale: tabs[idx].zoomScale,
                zoomMode: tabs[idx].zoomMode
            )
        case .image:
            if fit {
                tabs[idx].zoomMode = .fitPage
            } else if reset {
                tabs[idx].zoomMode = .custom
                tabs[idx].zoomScale = 1.0
            } else if let delta {
                tabs[idx].zoomMode = .custom
                tabs[idx].zoomScale = AutoFitCalculator.clampScale(tabs[idx].zoomScale + delta)
            }
            try? coordinator.store.updateTabPosition(
                tabID: tab.id,
                pdfPageIndex: tabs[idx].pdfPageIndex,
                scrollOffsetY: tabs[idx].scrollOffsetY,
                zoomScale: tabs[idx].zoomScale,
                zoomMode: tabs[idx].zoomMode
            )
        case .markdown, .epub, .graph, .unsupported:
            break
        }
    }

    public var canZoomActiveDocument: Bool {
        guard let kind = activeTab?.kind else { return false }
        return kind == .pdf || kind == .image
    }

    public var activeZoomMode: TabZoomMode {
        activeTab?.zoomMode ?? .fitWidth
    }

    public var activeZoomPercent: Int {
        guard let tab = activeTab else { return 100 }
        let scale = tab.zoomScale > 0.05 ? tab.zoomScale : 1.0
        return Int((scale * 100.0).rounded())
    }

    public func stepPDFPage(by delta: Int) {
        guard let (tab, doc) = activePDFDocument(), let idx = activeTabIndex else { return }
        let next = min(max(0, tab.pdfPageIndex + delta), max(0, doc.pageCount - 1))
        updateTabPDFPosition(tabID: tab.id, pageIndex: next, zoomScale: tabs[idx].zoomScale, recordHistoryJump: true)
    }

    func handlePDFArrow(_ direction: MoveCommandDirection) -> Bool {
        guard let (tab, document) = activePDFDocument(), !document.isLocked, document.pageCount > 0 else {
            return false
        }
        let isContinuous = pdfDisplayMode(for: tab).readingLayout(for: tab.zoomMode).isContinuous
        if isContinuous && (direction == .up || direction == .down) {
            return false // Let PDFKit scroll the focused document.
        }
        switch direction {
        case .up, .left: stepPDFPage(by: -1)
        case .down, .right: stepPDFPage(by: 1)
        @unknown default: return false
        }
        return true
    }

    public func setEPUBChapter(_ chapterIndex: Int, for tabID: UUID) {
        let old = epubChapterIndices[tabID, default: 0]
        epubChapterIndices[tabID] = chapterIndex
        if !isNavigatingHistory && old != chapterIndex {
            ensureHistoryInitialized(for: tabID, fallbackLocation: NavigationLocation(chapterIndex: old))
            tabHistories[tabID]?.visit(NavigationLocation(chapterIndex: chapterIndex))
        }
    }

    func stepEPUBChapter(by delta: Int) {
        guard let tab = activeTab, let document = epubDocuments[tab.id], !document.chapters.isEmpty else { return }
        let last = document.chapters.count - 1
        let current = min(max(0, epubChapterIndices[tab.id, default: 0]), last)
        let next = min(max(0, current + delta), last)
        setEPUBChapter(next, for: tab.id)
    }

    public func goToPDFPage(_ index: Int) {
        guard let (tab, doc) = activePDFDocument(), let idx = activeTabIndex else { return }
        let clamped = min(max(0, index), max(0, doc.pageCount - 1))
        if activeFreeTextSession?.tabID == tab.id { finishFreeTextEditing() }
        updateTabPDFPosition(tabID: tab.id, pageIndex: clamped, zoomScale: tabs[idx].zoomScale, recordHistoryJump: true)
    }

    public func jumpToMarkdownLocation(_ cursorLocation: Int, in tabID: UUID) {
        guard let textView = markdownController(for: tabID).textView else { return }
        let oldLocation = textView.selectedRange().location
        if !isNavigatingHistory && oldLocation != cursorLocation {
            ensureHistoryInitialized(for: tabID, fallbackLocation: NavigationLocation(cursorLocation: oldLocation))
            tabHistories[tabID]?.visit(NavigationLocation(cursorLocation: cursorLocation))
        }
        let maxLen = (textView.string as NSString).length
        let safeRange = NSRange(location: min(max(0, cursorLocation), maxLen), length: 0)
        textView.setSelectedRange(safeRange)
        textView.scrollRangeToVisible(safeRange)
    }

    // MARK: - Per-Tab Navigation History (Scoped Strictly to Active Tab)

    public var canGoBack: Bool {
        guard let tabID = uiState.activeTabID else { return false }
        return tabHistories[tabID]?.canGoBack ?? false
    }

    public var canGoForward: Bool {
        guard let tabID = uiState.activeTabID else { return false }
        return tabHistories[tabID]?.canGoForward ?? false
    }

    @discardableResult
    public func navigateBack() -> Bool {
        guard let tabID = uiState.activeTabID,
              var history = tabHistories[tabID],
              let target = history.goBack() else { return false }
        tabHistories[tabID] = history
        applyNavigationLocation(target, in: tabID)
        return true
    }

    @discardableResult
    public func navigateForward() -> Bool {
        guard let tabID = uiState.activeTabID,
              var history = tabHistories[tabID],
              let target = history.goForward() else { return false }
        tabHistories[tabID] = history
        applyNavigationLocation(target, in: tabID)
        return true
    }

    private func ensureHistoryInitialized(for tabID: UUID, fallbackLocation: NavigationLocation? = nil) {
        if tabHistories[tabID] == nil {
            tabHistories[tabID] = NavigationHistoryStack(initialLocation: fallbackLocation ?? initialNavigationLocation(for: tabID))
        }
    }

    private func initialNavigationLocation(for tabID: UUID) -> NavigationLocation? {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return nil }
        switch tab.kind {
        case .pdf:
            return NavigationLocation(pageIndex: tab.pdfPageIndex)
        case .epub:
            return NavigationLocation(chapterIndex: epubChapterIndices[tabID, default: 0])
        case .markdown:
            let loc = markdownController(for: tabID).textView?.selectedRange().location ?? 0
            return NavigationLocation(filePath: tab.fileURL.standardizedFileURL.path, cursorLocation: loc)
        case .image, .graph, .unsupported:
            return NavigationLocation()
        }
    }

    private func applyNavigationLocation(_ location: NavigationLocation, in tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        isNavigatingHistory = true
        defer { isNavigatingHistory = false }

        if let targetFilePath = location.filePath,
           tabs[idx].kind == .markdown,
           WorkspaceScopeGate.resolveCanonicalURL(URL(fileURLWithPath: targetFilePath)).path
               != WorkspaceScopeGate.resolveCanonicalURL(tabs[idx].fileURL).path {
            if markdownDirtyTabs.contains(tabID) {
                showStatus("Save changes before navigating back to \(URL(fileURLWithPath: targetFilePath).lastPathComponent).")
                return
            }
            let targetURL = URL(fileURLWithPath: targetFilePath).standardizedFileURL
            tabs[idx].filePath = targetURL.path
            tabs[idx].title = targetURL.lastPathComponent
            markdownTexts.removeValue(forKey: tabID)
            documentVersions.removeValue(forKey: tabID)
            documentLoadErrors.removeValue(forKey: tabID)
            documentSaveErrors.removeValue(forKey: tabID)
            documentConflicts.remove(tabID)
            markdownController(for: tabID).resetUndoHistory()
            loadDocumentIfNeeded(for: tabID)
            persistTabsAndUI()
        }

        if let pageIndex = location.pageIndex, tabs[idx].kind == .pdf {
            let maxPage = max(0, (pdfDocuments[tabID]?.pageCount ?? Int.max) - 1)
            let clamped = min(max(0, pageIndex), maxPage)
            if activeFreeTextSession?.tabID == tabID { finishFreeTextEditing() }
            updateTabPDFPosition(tabID: tabID, pageIndex: clamped, zoomScale: tabs[idx].zoomScale)
        } else if let chapterIndex = location.chapterIndex, tabs[idx].kind == .epub {
            epubChapterIndices[tabID] = max(0, chapterIndex)
        } else if let anchor = location.headingAnchor, tabs[idx].kind == .markdown {
            scrollTabToHeading(tabID, anchor: anchor)
        } else if let cursorLocation = location.cursorLocation, tabs[idx].kind == .markdown,
                  let textView = markdownController(for: tabID).textView {
            let maxLen = (textView.string as NSString).length
            let safeRange = NSRange(location: min(max(0, cursorLocation), maxLen), length: 0)
            textView.setSelectedRange(safeRange)
            textView.scrollRangeToVisible(safeRange)
        }
    }

    public func openFind() {
        guard let tab = activeTab, [.pdf, .markdown, .image].contains(tab.kind) else { return }
        if tab.kind == .markdown, markdownViewMode(for: tab.id) == .preview {
            setMarkdownViewMode(.split, for: tab.id)
        }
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

    public func printActiveDocument() {
        guard let tab = activeTab else { return }
        switch tab.kind {
        case .pdf:
            guard let doc = pdfDocuments[tab.id],
                  let op = doc.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleToFit, autoRotate: true) else {
                return
            }
            op.showsPrintPanel = true
            op.showsProgressPanel = true
            op.run()
        case .markdown:
            markdownController(for: tab.id).printDocument()
        case .image:
            if let image = NSImage(contentsOf: tab.fileURL) {
                let imageView = NSImageView(frame: NSRect(origin: .zero, size: image.size))
                imageView.image = image
                NSPrintOperation(view: imageView).run()
            }
        case .epub, .graph, .unsupported:
            break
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

    public func convertActivePDFToMarkdown() {
        guard let tab = activeTab, tab.kind == .pdf, let document = pdfDocuments[tab.id], !document.isLocked else { return }
        guard !isDocumentDirty(tab.id) || saveDocument(tab.id) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = tab.fileURL.deletingPathExtension().lastPathComponent + ".md"
        panel.directoryURL = tab.fileURL.deletingLastPathComponent()
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let source = tab.fileURL
        Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    let markdown = try MarkdownPDFConversion.markdown(from: source)
                    try Data(markdown.utf8).write(to: destination, options: .atomic)
                }.value
                self?.refreshFileTree()
                self?.openFile(destination, inNewTab: true, allowOutsideWorkspacePrompt: false)
            } catch {
                self?.showStatus("Could not export Markdown. \(error.localizedDescription)", duration: 6)
            }
        }
    }

    public func exportActiveDocumentAsPDF(flattenAnnotations: Bool = false) {
        guard let tab = activeTab else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let baseName = tab.fileURL.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = flattenAnnotations ? "\(baseName)-flattened.pdf" : "\(baseName).pdf"
        panel.directoryURL = tab.fileURL.deletingLastPathComponent()
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        switch tab.kind {
        case .pdf:
            guard let doc = pdfDocuments[tab.id] else { return }
            if dest.resolvingSymlinksInPath() == tab.fileURL.resolvingSymlinksInPath() {
                if flattenAnnotations {
                    showStatus("Choose another file for the flattened copy.")
                } else {
                    _ = saveDocument(tab.id)
                }
                return
            }
            do {
                try coordinator.pdfEngine.save(doc, to: dest, flattenAnnotations: flattenAnnotations)
                showStatus("Exported \(dest.lastPathComponent)")
            } catch {
                showStatus("Export failed: \(error.localizedDescription)")
            }
        case .markdown:
            let rawMarkdown = markdownTexts[tab.id]
                ?? (try? String(contentsOf: tab.fileURL, encoding: .utf8))
                ?? ""
            let baseDir = tab.fileURL.deletingLastPathComponent()
            let title = tab.title
            let controller = markdownController(for: tab.id)
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await controller.exportPDF(
                        markdown: rawMarkdown,
                        title: title,
                        baseDirectoryURL: baseDir,
                        to: dest
                    )
                    self.refreshFileTree()
                    self.showStatus("Exported \(dest.lastPathComponent)")
                } catch {
                    self.showStatus("Export PDF failed: \(error.localizedDescription)")
                }
            }
        case .epub, .image, .graph, .unsupported:
            break
        }
    }

    public func zoomActiveImage(by delta: Double?, reset: Bool = false) {
        zoomActiveDocument(by: delta, reset: reset)
    }

    public func toggleSignatureTool() {
        guard activeTab?.kind == .pdf else { return }
        if let first = coordinator.savedSignatures.first {
            armSignaturePlacement(first)
        } else {
            isSignaturePadPresented = true
        }
    }

    public func armSignaturePlacement(_ signature: SavedSignature) {
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        pendingSignatureForPlacement = signature
        pendingImageForPlacement = nil
        pdfInteractionMode = .placeSignature
        showStatus("Click anywhere on the PDF page to sign (Esc to exit)")
    }

    // MARK: - PDF Annotation & Editing Actions

    public func activePDFDocument() -> (tab: TabState, doc: PDFDocument)? {
        guard let tab = activeTab, tab.kind == .pdf, let doc = pdfDocuments[tab.id] else { return nil }
        return (tab, doc)
    }

    private func editablePDFDocument() -> (tab: TabState, doc: PDFDocument)? {
        guard let active = activePDFDocument() else { return nil }
        guard !active.doc.isEncrypted else {
            showStatus("Encrypted PDFs are read-only.")
            return nil
        }
        return active
    }

    /// Triggers Highlight / Underline / Strikethrough:
    /// applies immediately if text is selected, and keeps the tool persistently armed until Esc.
    public func triggerPDFMarkup(_ mode: PDFInteractionMode) {
        guard let subtype = mode.markupSubtype, editablePDFDocument() != nil else { return }
        if let selection = activePDFSelection,
           !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyArmedPDFMarkup(selection, subtype: subtype)
        }
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        pdfInteractionMode = mode
        showStatus("\(mode.displayLabel) (Esc to exit • ⌥↑/↓ color)")
    }

    public func applyArmedPDFMarkup(_ selection: PDFSelection, subtype: PDFAnnotationSubtype) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        if subtype == .highlight {
            let removed = coordinator.pdfEngine.highlights(overlapping: selection)
            if !removed.isEmpty {
                for (page, annotation) in removed { page.removeAnnotation(annotation) }
                registerAnnotationsRedo(removed, actionName: "Remove Highlight", tabID: tab.id)
                markPDFDirty(tab.id)
                activePDFSelection = nil
                return
            }
        }
        let added = coordinator.pdfEngine.addMarkup(
            subtype: subtype,
            for: selection,
            color: pdfHighlightColor,
            in: doc
        )
        if !added.isEmpty {
            registerAnnotationsUndo(added, actionName: "Markup", tabID: tab.id)
            markPDFDirty(tab.id)
            activePDFSelection = nil
        }
    }

    public func togglePDFInteractionMode(_ mode: PDFInteractionMode) {
        armPDFInteractionMode(mode)
    }

    /// Arms a PDF annotation mode persistently; only pressing Esc returns to Browse mode.
    public func armPDFInteractionMode(_ mode: PDFInteractionMode) {
        if mode != .browse, let tab = activeTab, pdfDocuments[tab.id]?.isEncrypted == true {
            showStatus("Encrypted PDFs are read-only.")
            return
        }
        if mode != .freeText, activeFreeTextSession != nil {
            finishFreeTextEditing()
        }
        pdfInteractionMode = mode
        if mode != .placeSignature {
            pendingSignatureForPlacement = nil
        }
        if mode != .placeImage {
            pendingImageForPlacement = nil
        }
        if mode == .redact {
            showStatus("Drag over sensitive content, then export a redacted copy.")
        } else if mode != .browse {
            showStatus("\(mode.displayLabel) (Esc to exit • ⌥↑/↓ color)")
        }
    }

    public func addStickyNote(text: String, at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        do {
            let note = try coordinator.pdfEngine.addStickyNote(
                text: text,
                at: point,
                onPageAt: pageIndex,
                in: doc,
                color: pdfHighlightColor.solidNSColor
            )
            registerAnnotationsUndo([note], actionName: "Sticky Note", tabID: tab.id)
            markPDFDirty(tab.id)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    func armTextBoxPreset(_ style: PDFFreeTextStyle?) {
        if activeFreeTextSession != nil {
            updateActiveFreeText(style: style ?? TextBoxPreferences.load().defaultStyle)
        } else {
            armedTextBoxPreset = style
            armPDFInteractionMode(.freeText)
        }
    }

    func editStickyNote(_ annotation: PDFAnnotation, text: String) {
        guard let (tab, document) = editablePDFDocument(), annotation.page?.document === document,
              annotation.contents != text else { return }
        let oldText = annotation.contents ?? ""
        annotation.contents = text
        registerUndoStep(in: tab.id, actionName: "Edit Sticky Note") { manager in
            manager.registerUndo(withTarget: self) { target in
                target.editStickyNote(annotation, text: oldText)
            }
        }
        markPDFDirty(tab.id)
    }

    public func startFreeTextBox(at point: CGPoint, onPageAt pageIndex: Int) {
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        guard let (tab, doc) = editablePDFDocument() else { return }
        let style = armedTextBoxPreset ?? TextBoxPreferences.load().defaultStyle
        let initialText = ""
        let bounds = CGRect(x: point.x, y: point.y - 24, width: 50, height: 24)
        do {
            let annotation = try coordinator.pdfEngine.addFreeText(
                initialText, bounds: bounds, onPageAt: pageIndex, in: doc,
                style: style, initiallyVisible: false
            )
            activeFreeTextSession = FreeTextEditingSession(
                tabID: tab.id,
                pageIndex: pageIndex,
                annotation: annotation,
                text: initialText,
                style: style,
                isNewAnnotation: true
            )
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func editExistingFreeText(_ annotation: PDFAnnotation, onPageAt pageIndex: Int) {
        if activeFreeTextSession?.annotation === annotation {
            armPDFInteractionMode(.freeText)
            return
        }
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        guard let (tab, doc) = editablePDFDocument(),
              annotation.page?.document === doc else { return }
        armPDFInteractionMode(.freeText)
        let font = annotation.font ?? NSFont(name: "HelveticaNeue", size: 15) ?? NSFont.systemFont(ofSize: 15)
        let traits = font.fontDescriptor.symbolicTraits
        let fontName = font.fontName.lowercased()
        let familyName = (font.familyName ?? "").lowercased()
        let fontFamily: PDFFontFamily
        if fontName.contains("rounded") || familyName.contains("rounded") {
            fontFamily = .rounded
        } else if fontName.contains("menlo") || familyName.contains("mono") || familyName.contains("menlo") || familyName.contains("courier") {
            fontFamily = .mono
        } else if fontName.contains("georgia") || familyName.contains("georgia") || familyName.contains("times") || familyName.contains("serif") {
            fontFamily = .serif
        } else {
            fontFamily = .sans
        }

        let isOblique = abs(font.fontDescriptor.matrix?.m21 ?? 0) > 0.05
        let matchedColor = Self.closestTextColorOption(to: annotation.fontColor)
        let hasBackgroundFill = annotation.color.alphaComponent > 0.1

        let style = PDFFreeTextStyle(
            fontFamily: fontFamily,
            fontSize: font.pointSize,
            isBold: traits.contains(.bold) || fontName.contains("bold"),
            isItalic: traits.contains(.italic) || fontName.contains("italic") || fontName.contains("oblique") || isOblique,
            alignment: annotation.alignment,
            textColor: matchedColor,
            hasBackgroundFill: hasBackgroundFill,
            backgroundColor: hasBackgroundFill ? Self.closestBackgroundColorOption(to: annotation.color) : nil,
            borderWidth: annotation.border?.lineWidth ?? 0
        )
        activeFreeTextSession = FreeTextEditingSession(
            tabID: tab.id,
            pageIndex: pageIndex,
            annotation: annotation,
            text: annotation.contents ?? "",
            style: style
        )
    }

    private static func closestTextColorOption(to color: NSColor?) -> PDFTextColorOption {
        guard let rgb = color?.usingColorSpace(.deviceRGB) else { return .black }
        return PDFTextColorOption.allCases.min { lhs, rhs in
            let lc = lhs.nsColor.usingColorSpace(.deviceRGB) ?? lhs.nsColor
            let rc = rhs.nsColor.usingColorSpace(.deviceRGB) ?? rhs.nsColor
            let lDist = pow(rgb.redComponent - lc.redComponent, 2) + pow(rgb.greenComponent - lc.greenComponent, 2) + pow(rgb.blueComponent - lc.blueComponent, 2)
            let rDist = pow(rgb.redComponent - rc.redComponent, 2) + pow(rgb.greenComponent - rc.greenComponent, 2) + pow(rgb.blueComponent - rc.blueComponent, 2)
            return lDist < rDist
        } ?? .black
    }

    private static func closestBackgroundColorOption(to color: NSColor) -> PDFTextColorOption? {
        guard let target = color.usingColorSpace(.deviceRGB) else { return nil }
        return PDFTextColorOption.allCases.min { lhs, rhs in
            let leftColor = lhs.nsColor.blended(withFraction: 0.83, of: .white) ?? lhs.nsColor
            let rightColor = rhs.nsColor.blended(withFraction: 0.83, of: .white) ?? rhs.nsColor
            let left = leftColor.usingColorSpace(.deviceRGB) ?? leftColor
            let right = rightColor.usingColorSpace(.deviceRGB) ?? rightColor
            let leftDistance = pow(target.redComponent - left.redComponent, 2)
                + pow(target.greenComponent - left.greenComponent, 2)
                + pow(target.blueComponent - left.blueComponent, 2)
            let rightDistance = pow(target.redComponent - right.redComponent, 2)
                + pow(target.greenComponent - right.greenComponent, 2)
                + pow(target.blueComponent - right.blueComponent, 2)
            return leftDistance < rightDistance
        }
    }

    /// Cycles the active annotation tool's color when Option+Up / Option+Down is pressed.
    @discardableResult
    public func cycleActiveAnnotationColor(by delta: Int) -> Bool {
        guard activeTab?.kind == .pdf, pdfInteractionMode != .browse else { return false }
        switch pdfInteractionMode {
        case .browse, .placeSignature, .placeImage, .eraseInk, .redact:
            return false
        case .freeText:
            let all = PDFTextColorOption.allCases
            let current = activeFreeTextSession?.style.textColor ?? pdfFreeTextColor
            let idx = all.firstIndex(of: current) ?? 0
            let next = all[((idx + delta) % all.count + all.count) % all.count]
            pdfFreeTextColor = next
            if var fts = activeFreeTextSession {
                fts.style.textColor = next
                fts.style.apply(to: fts.annotation, text: fts.text)
                activeFreeTextSession = fts
                markPDFDirty(fts.tabID)
            }
            showStatus("Text Color: \(next.displayName)")
            return true
        case .highlight, .underline, .strikeOut, .ink, .stickyNote, .rectangle, .ellipse, .line, .arrow:
            pdfHighlightColor = pdfHighlightColor.stepped(by: delta)
            showStatus("\(pdfInteractionMode.displayLabel) • Color: \(pdfHighlightColor.displayName)")
            return true
        }
    }

    public var activeAnnotationCursorColor: NSColor {
        switch pdfInteractionMode {
        case .browse, .eraseInk:
            return .clear
        case .redact:
            return .clear
        case .highlight, .underline, .strikeOut, .ink, .stickyNote, .rectangle, .ellipse, .line, .arrow:
            return pdfHighlightColor.solidNSColor
        case .freeText:
            return (activeFreeTextSession?.style.textColor ?? pdfFreeTextColor).nsColor
        case .placeSignature, .placeImage:
            return .systemBlue
        }
    }

    public func finishFreeTextEditing() {
        guard let session = activeFreeTextSession else { return }
        if session.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if session.isNewAnnotation {
                session.annotation.page?.removeAnnotation(session.annotation)
                activeFreeTextSession = nil
                markPDFDirty(session.tabID)
            } else {
                PDFFreeTextStyle.setManuallySized(session.initialManualSizing, for: session.annotation)
                session.annotation.bounds = session.initialBounds
                session.initialStyle.apply(to: session.annotation, text: session.initialText)
                session.annotation.bounds = session.initialBounds
                session.annotation.removeValue(forAnnotationKey: .appearanceDictionary)
                session.annotation.shouldDisplay = true
                deleteActiveFreeText()
            }
            return
        }
        if session.isNewAnnotation {
            registerAnnotationsUndo([session.annotation], actionName: "Text Box", tabID: session.tabID)
        }
        session.annotation.shouldDisplay = true
        let existingTextChanged = session.text != session.initialText
            || session.style != session.initialStyle
            || session.annotation.bounds != session.initialBounds
            || PDFFreeTextStyle.isManuallySized(session.annotation) != session.initialManualSizing
        if !session.isNewAnnotation, existingTextChanged {
            registerFreeTextEditUndo(
                session.annotation,
                oldText: session.initialText,
                oldStyle: session.initialStyle,
                oldBounds: session.initialBounds,
                oldManual: session.initialManualSizing,
                newText: session.text,
                newStyle: session.style,
                newBounds: session.annotation.bounds,
                newManual: PDFFreeTextStyle.isManuallySized(session.annotation),
                tabID: session.tabID
            )
        }
        activeFreeTextSession = nil
        if session.isNewAnnotation || existingTextChanged {
            markPDFDirty(session.tabID)
        }
    }

    public func updateActiveFreeText(text: String? = nil, style: PDFFreeTextStyle? = nil) {
        guard var session = activeFreeTextSession else { return }
        if let text { session.text = text }
        if let style { session.style = style }
        session.style.apply(to: session.annotation, text: session.text)
        activeFreeTextSession = session
        markPDFDirty(session.tabID)
    }

    public func deleteActiveFreeText() {
        guard let session = activeFreeTextSession,
              let page = session.annotation.page else {
            activeFreeTextSession = nil
            return
        }
        let ann = session.annotation
        page.removeAnnotation(ann)
        registerAnnotationRemovalUndo(ann, on: page, actionName: "Delete Text Box", tabID: session.tabID)
        activeFreeTextSession = nil
        markPDFDirty(session.tabID)
    }

    public func activePDFAnnotations() -> [PDFAnnotationEntry] {
        _ = pdfAnnotationRevisions
        _ = pdfRevisions
        guard let (_, doc) = activePDFDocument() else { return [] }
        return coordinator.pdfEngine.collectAnnotations(in: doc)
    }

    public func deletePDFAnnotation(_ entry: PDFAnnotationEntry) {
        guard let (tab, _) = editablePDFDocument(),
              let page = entry.annotation.page else { return }
        page.removeAnnotation(entry.annotation)
        registerAnnotationRemovalUndo(entry.annotation, on: page, actionName: "Delete \(entry.kindLabel)", tabID: tab.id)
        markPDFDirty(tab.id)
    }

    func resizePDFTextBox(_ annotation: PDFAnnotation, oldBounds: CGRect, wasManual: Bool, manually: Bool, tabID: UUID) {
        guard let page = annotation.page, let doc = pdfDocuments[tabID], page.document === doc,
              !doc.isEncrypted else { return }
        let proposedBounds = annotation.bounds
        let activeSession = activeFreeTextSession.flatMap { $0.annotation === annotation ? $0 : nil }
        let isNewEditingSession = activeSession?.isNewAnnotation == true
        if activeSession != nil, !isNewEditingSession {
            annotation.bounds = oldBounds
            PDFFreeTextStyle.setManuallySized(wasManual, for: annotation)
            finishFreeTextEditing()
            guard annotation.page === page else { return }
            annotation.bounds = proposedBounds
        }
        PDFFreeTextStyle.setManuallySized(manually, for: annotation)
        let font = annotation.font ?? NSFont.systemFont(ofSize: 15)
        PDFFreeTextStyle.sizeAnnotation(annotation, text: annotation.contents ?? "", font: font)
        guard annotation.bounds != oldBounds || manually != wasManual else { return }
        annotation.removeValue(forAnnotationKey: .appearanceDictionary)
        if !isNewEditingSession {
            registerTextBoxResizeUndo(annotation, bounds: oldBounds, manual: wasManual, tabID: tabID)
        }
        markPDFDirty(tabID)
    }

    private func registerTextBoxResizeUndo(_ annotation: PDFAnnotation, bounds: CGRect, manual: Bool, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: "Resize Text Box") { manager in
            manager.registerUndo(withTarget: self) { target in
                let currentBounds = annotation.bounds
                let currentManual = PDFFreeTextStyle.isManuallySized(annotation)
                annotation.bounds = bounds
                annotation.removeValue(forAnnotationKey: .appearanceDictionary)
                PDFFreeTextStyle.setManuallySized(manual, for: annotation)
                target.registerTextBoxResizeUndo(annotation, bounds: currentBounds, manual: currentManual, tabID: tabID)
            }
        }
    }

    public func movePDFAnnotation(
        _ annotation: PDFAnnotation,
        fromPageIndex: Int,
        originalBounds: CGRect,
        toPageIndex: Int,
        finalBounds: CGRect,
        tabID: UUID
    ) {
        guard let doc = pdfDocuments[tabID],
              !doc.isLocked, !doc.isEncrypted,
              let sourcePage = doc.page(at: fromPageIndex),
              let targetPage = doc.page(at: toPageIndex) else { return }
        coordinator.pdfEngine.moveAnnotation(annotation, from: sourcePage, to: targetPage, newBounds: finalBounds)
        registerAnnotationMoveUndo(
            annotation,
            from: sourcePage,
            originalBounds: originalBounds,
            to: targetPage,
            finalBounds: finalBounds,
            tabID: tabID
        )
        markPDFDirty(tabID)
    }

    public func activeMarkdownOutline() -> [MarkdownOutlineEntry] {
        guard let tab = activeTab, tab.kind == .markdown,
              let text = markdownTexts[tab.id] else { return [] }
        var entries: [MarkdownOutlineEntry] = []
        for (idx, line) in text.components(separatedBy: "\n").enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }
                let rest = trimmed.dropFirst(hashes.count).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty && (1...6).contains(hashes.count) {
                    entries.append(MarkdownOutlineEntry(id: "h-\(idx)", level: hashes.count, title: rest))
                }
            } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
                entries.append(MarkdownOutlineEntry(id: "t-\(idx)", level: 0, title: String(trimmed.dropFirst(6)), isTask: true, isCompleted: false))
            } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [x] ") {
                entries.append(MarkdownOutlineEntry(id: "t-\(idx)", level: 0, title: String(trimmed.dropFirst(6)), isTask: true, isCompleted: true))
            }
        }
        return entries
    }

    public func movePDFPage(from sourceIndex: Int, to destinationIndex: Int) {
        guard let (tab, doc) = editablePDFDocument(),
              sourceIndex != destinationIndex,
              sourceIndex >= 0, sourceIndex < doc.pageCount,
              destinationIndex >= 0, destinationIndex < doc.pageCount else { return }
        do {
            try coordinator.pdfEngine.movePage(from: sourceIndex, to: destinationIndex, in: doc)
            coordinator.pdfEngine.clearThumbnailCache()
            registerPageMoveUndo(from: sourceIndex, to: destinationIndex, doc: doc, tabID: tab.id)
            if let idx = activeTabIndex {
                tabs[idx].pdfPageIndex = destinationIndex
            }
            markPDFDirty(tab.id, reloadView: true)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func slideInPDFFromURL(_ sourceURL: URL, at insertionIndex: Int) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        guard DocumentKind.detect(for: sourceURL) == .pdf else {
            showStatus("Drop a PDF file to slide in its pages")
            return
        }
        do {
            let sourceDoc = try coordinator.pdfEngine.openDocument(at: sourceURL)
            let clampedIndex = min(max(0, insertionIndex), doc.pageCount)
            let allIndices = IndexSet(integersIn: 0..<sourceDoc.pageCount)
            let count = coordinator.pdfEngine.slideInPages(from: sourceDoc, pageIndices: allIndices, into: doc, at: clampedIndex)
            let insertedPages = (clampedIndex..<(clampedIndex + count)).compactMap { doc.page(at: $0) }
            if !insertedPages.isEmpty {
                registerPageInsertionUndo(pages: insertedPages, at: clampedIndex, actionName: "Slide In PDF", doc: doc, tabID: tab.id)
            }
            coordinator.pdfEngine.clearThumbnailCache()
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Slid in \(count) page(s) from \(sourceURL.lastPathComponent)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func addFreeText(_ text: String, at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        let bounds = CGRect(x: point.x, y: point.y - 16, width: 220, height: 32)
        do {
            let annotation = try coordinator.pdfEngine.addFreeText(
                text,
                bounds: bounds,
                onPageAt: pageIndex,
                in: doc,
                textColor: pdfFreeTextColor.nsColor
            )
            registerAnnotationsUndo([annotation], actionName: "Text Box", tabID: tab.id)
            markPDFDirty(tab.id)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func addInkStroke(_ points: [CGPoint], onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        do {
            let stroke = try coordinator.pdfEngine.addInkStroke(
                points: points,
                onPageAt: pageIndex,
                in: doc,
                color: pdfHighlightColor.solidNSColor,
                lineWidth: pdfBrushSize
            )
            registerAnnotationsUndo([stroke], actionName: "Ink Stroke", tabID: tab.id)
            markPDFDirty(tab.id)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func addPDFShape(_ shape: PDFShape, from start: CGPoint, to end: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument(), let page = doc.page(at: pageIndex) else { return }
        let annotation = coordinator.pdfEngine.addShape(shape, from: start, to: end, on: page, color: pdfHighlightColor.solidNSColor)
        registerAnnotationsUndo([annotation], actionName: shape.title, tabID: tab.id)
        markPDFDirty(tab.id)
    }

    public func erasePDFAnnotation(at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument(), let page = doc.page(at: pageIndex),
              let annotation = PDFDocumentEngine.movableAnnotation(at: point, on: page)
                ?? page.annotation(at: point) else { return }
        page.removeAnnotation(annotation)
        registerAnnotationRemovalUndo(annotation, on: page, actionName: "Erase Annotation", tabID: tab.id)
        markPDFDirty(tab.id)
    }

    public func markPDFRedaction(_ redaction: PDFRedaction) {
        guard let (tab, document) = editablePDFDocument(),
              redaction.page.document === document else { return }
        pdfRedactions[tab.id, default: []].append(redaction)
    }

    public func removeLastPDFRedaction(for tabID: UUID) {
        guard pdfRedactions[tabID]?.isEmpty == false else { return }
        pdfRedactions[tabID]?.removeLast()
    }

    public func clearPDFRedactions(for tabID: UUID) {
        pdfRedactions.removeValue(forKey: tabID)
    }

    public func exportRedactedPDF(for tabID: UUID) {
        guard !isExportingRedactedCopy, let tab = tabs.first(where: { $0.id == tabID }),
              let document = pdfDocuments[tabID], let marks = pdfRedactions[tabID], !marks.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = tab.fileURL.deletingLastPathComponent()
        panel.nameFieldStringValue = tab.fileURL.deletingPathExtension().lastPathComponent + "-redacted.pdf"
        panel.message = "Every page in the redacted copy becomes an image. Selectable text, annotations, and original metadata are omitted."
        guard panel.runModal() == .OK, let destination = panel.url?.resolvingSymlinksInPath() else { return }
        guard destination.path != tab.fileURL.resolvingSymlinksInPath().path else {
            showStatus("Choose a different file for the redacted copy.", duration: 6)
            return
        }
        let regions = marks.map { (index: document.index(for: $0.page), bounds: $0.bounds) }
        guard regions.allSatisfy({ $0.index >= 0 && $0.index < document.pageCount }),
              let snapshot = document.dataRepresentation() else {
            showStatus("Could not export. A marked page may have been removed.", duration: 6)
            return
        }
        let originalPageCount = document.pageCount
        isExportingRedactedCopy = true
        showStatus("Exporting redacted PDF…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isExportingRedactedCopy = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    guard let copy = PDFDocument(data: snapshot), copy.pageCount == originalPageCount else {
                        throw PDFRedactionError.unsupportedDocument
                    }
                    let pending = try regions.map { region in
                        guard let page = copy.page(at: region.index) else { throw PDFRedactionError.invalidRegion }
                        return PDFRedaction(page: page, bounds: region.bounds)
                    }
                    try PDFDocumentEngine().exportRedactedCopy(of: copy, redactions: pending, to: destination)
                }.value
                self.refreshFileTree()
                self.showStatus("Exported \(destination.lastPathComponent)", duration: 6)
            } catch {
                self.showStatus(error.localizedDescription, duration: 8)
            }
        }
    }

    public func addStyledPage(_ style: PDFBlankPageStyle) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        let insertionIndex = min(doc.pageCount, tab.pdfPageIndex + 1)
        do {
            let page = try coordinator.pdfEngine.addPage(style: style, at: insertionIndex, in: doc)
            registerPageInsertionUndo(pages: [page], at: insertionIndex, actionName: "Add \(style.displayName)", doc: doc, tabID: tab.id)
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
        guard let (tab, doc) = editablePDFDocument() else { return }
        let pageIndex = tab.pdfPageIndex
        do {
            try coordinator.pdfEngine.rotatePage(at: pageIndex, by: degrees, in: doc)
            registerPageRotationUndo(pageIndex: pageIndex, deltaDegrees: degrees, doc: doc, tabID: tab.id)
            markPDFDirty(tab.id, reloadView: true)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func deleteCurrentPDFPage() {
        guard let (tab, doc) = editablePDFDocument(), doc.pageCount > 1 else {
            showStatus("Cannot delete the only page in a PDF")
            return
        }
        let pageToDelete = tab.pdfPageIndex
        guard let removedPage = doc.page(at: pageToDelete) else { return }
        do {
            try coordinator.pdfEngine.deletePage(at: pageToDelete, in: doc)
            registerPageDeletionUndo(page: removedPage, at: pageToDelete, doc: doc, tabID: tab.id)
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
        guard let (tab, doc) = editablePDFDocument(),
              let previousPage = doc.page(at: pageIndex) else { return }
        do {
            let newPage = try coordinator.pdfEngine.embedImage(image, onPageAt: pageIndex, pageRect: rect, in: doc)
            registerPageReplacementUndo(oldPage: previousPage, newPage: newPage, at: pageIndex, actionName: "Embed Image", doc: doc, tabID: tab.id)
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Embedded image on page \(pageIndex + 1)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func pickAndEmbedImageOnCurrentPage() {
        guard editablePDFDocument() != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url) else { return }
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        pendingImageForPlacement = image
        pendingSignatureForPlacement = nil
        pdfInteractionMode = .placeImage
        showStatus("Click on PDF page to place image (Esc to cancel)")
    }

    public func placePendingImage(at point: CGPoint, onPageAt pageIndex: Int) {
        guard let image = pendingImageForPlacement else { return }
        let width: CGFloat = min(220, max(80, image.size.width))
        let aspect = image.size.width > 0 ? image.size.height / image.size.width : 1
        let height = width * aspect
        let rect = CGRect(
            x: point.x - width / 2,
            y: point.y - height / 2,
            width: width,
            height: height
        )
        embedImage(image, onPageAt: pageIndex, rect: rect)
    }

    public func placeSignature(_ signature: SavedSignature, at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument(),
              let previousPage = doc.page(at: pageIndex) else { return }
        let rect = CGRect(x: point.x - 90, y: point.y - 35, width: 180, height: 70)
        do {
            let newPage = try coordinator.pdfEngine.embedSignature(signature, onPageAt: pageIndex, pageRect: rect, in: doc)
            registerPageReplacementUndo(oldPage: previousPage, newPage: newPage, at: pageIndex, actionName: "Sign PDF", doc: doc, tabID: tab.id)
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Signed page \(pageIndex + 1) (Esc to exit)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func mergePDFPanel() {
        guard let (tab, doc) = editablePDFDocument() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.pdf]
        panel.message = "Choose a PDF to append to \(tab.title)"
        guard panel.runModal() == .OK, let sourceURL = panel.url else { return }
        do {
            let sourceDoc = try coordinator.pdfEngine.openDocument(at: sourceURL)
            let startIndex = doc.pageCount
            let count = coordinator.pdfEngine.merge(document: sourceDoc, into: doc)
            let insertedPages = (startIndex..<doc.pageCount).compactMap { doc.page(at: $0) }
            if !insertedPages.isEmpty {
                registerPageInsertionUndo(pages: insertedPages, at: startIndex, actionName: "Merge PDF", doc: doc, tabID: tab.id)
            }
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Merged \(count) page(s) from \(sourceURL.lastPathComponent)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func slideInPages(from sourceDoc: PDFDocument, indices: IndexSet, afterCurrentPage: Bool = true) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        let insertIndex = afterCurrentPage ? min(doc.pageCount, tab.pdfPageIndex + 1) : doc.pageCount
        let count = coordinator.pdfEngine.slideInPages(from: sourceDoc, pageIndices: indices, into: doc, at: insertIndex)
        let insertedPages = (insertIndex..<(insertIndex + count)).compactMap { doc.page(at: $0) }
        if !insertedPages.isEmpty {
            registerPageInsertionUndo(pages: insertedPages, at: insertIndex, actionName: "Slide In Pages", doc: doc, tabID: tab.id)
        }
        markPDFDirty(tab.id, reloadView: true)
        showStatus("Slid in \(count) page(s)")
    }


    // MARK: - Helpers & Undo Registration

    private func undoManager(for tabID: UUID) -> UndoManager {
        if let existing = pdfUndoManagers[tabID] {
            return existing
        }
        let created = UndoManager()
        created.groupsByEvent = false
        created.levelsOfUndo = 40
        pdfUndoManagers[tabID] = created
        return created
    }

    private func registerUndoStep(
        in tabID: UUID,
        actionName: String,
        _ block: (UndoManager) -> Void
    ) {
        let manager = undoManager(for: tabID)
        manager.beginUndoGrouping()
        manager.setActionName(actionName)
        block(manager)
        manager.endUndoGrouping()
        undoStateVersion += 1
    }

    private func registerAnnotationsUndo(_ annotations: [PDFAnnotation], actionName: String, tabID: UUID) {
        let entries: [(PDFPage, PDFAnnotation)] = annotations.compactMap { ann in
            guard let page = ann.page else { return nil }
            return (page, ann)
        }
        guard !entries.isEmpty else { return }
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                for (page, ann) in entries {
                    page.removeAnnotation(ann)
                }
                target.registerAnnotationsRedo(entries, actionName: actionName, tabID: tabID)
            }
        }
    }

    private func registerAnnotationsRedo(_ entries: [(PDFPage, PDFAnnotation)], actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                for (page, ann) in entries {
                    page.addAnnotation(ann)
                }
                target.registerAnnotationsUndo(entries.map(\.1), actionName: actionName, tabID: tabID)
            }
        }
    }

    private func registerPageRotationUndo(pageIndex: Int, deltaDegrees: Int, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: "Rotate Page") { manager in
            manager.registerUndo(withTarget: self) { target in
                try? target.coordinator.pdfEngine.rotatePage(at: pageIndex, by: -deltaDegrees, in: doc)
                target.registerPageRotationUndo(pageIndex: pageIndex, deltaDegrees: -deltaDegrees, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func registerPageInsertionUndo(pages: [PDFPage], at index: Int, actionName: String, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                for _ in 0..<pages.count where index < doc.pageCount {
                    doc.removePage(at: index)
                }
                target.registerPageDeletionBatchRedo(pages: pages, at: index, actionName: actionName, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func registerPageDeletionBatchRedo(pages: [PDFPage], at index: Int, actionName: String, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                for (offset, page) in pages.enumerated() {
                    doc.insert(page, at: min(index + offset, doc.pageCount))
                }
                target.registerPageInsertionUndo(pages: pages, at: index, actionName: actionName, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func registerPageDeletionUndo(page: PDFPage, at index: Int, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: "Delete Page") { manager in
            manager.registerUndo(withTarget: self) { target in
                doc.insert(page, at: min(index, doc.pageCount))
                target.registerPageInsertionUndo(pages: [page], at: index, actionName: "Delete Page", doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func registerPageReplacementUndo(oldPage: PDFPage, newPage: PDFPage, at index: Int, actionName: String, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                if index < doc.pageCount {
                    doc.removePage(at: index)
                }
                doc.insert(oldPage, at: min(index, doc.pageCount))
                target.registerPageReplacementUndo(oldPage: newPage, newPage: oldPage, at: index, actionName: actionName, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func registerFreeTextEditUndo(
        _ annotation: PDFAnnotation,
        oldText: String,
        oldStyle: PDFFreeTextStyle,
        oldBounds: CGRect,
        oldManual: Bool,
        newText: String,
        newStyle: PDFFreeTextStyle,
        newBounds: CGRect,
        newManual: Bool,
        tabID: UUID
    ) {
        registerUndoStep(in: tabID, actionName: "Edit Text Box") { manager in
            manager.registerUndo(withTarget: self) { target in
                PDFFreeTextStyle.setManuallySized(oldManual, for: annotation)
                oldStyle.apply(to: annotation, text: oldText)
                annotation.bounds = oldBounds
                annotation.removeValue(forAnnotationKey: .appearanceDictionary)
                target.registerFreeTextEditUndo(
                    annotation,
                    oldText: newText,
                    oldStyle: newStyle,
                    oldBounds: newBounds,
                    oldManual: newManual,
                    newText: oldText,
                    newStyle: oldStyle,
                    newBounds: oldBounds,
                    newManual: oldManual,
                    tabID: tabID
                )
                target.markPDFDirty(tabID)
            }
        }
    }

    private func registerAnnotationRemovalUndo(_ annotation: PDFAnnotation, on page: PDFPage, actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                page.addAnnotation(annotation)
                target.registerAnnotationsUndo([annotation], actionName: actionName, tabID: tabID)
            }
        }
    }

    private func registerAnnotationMoveUndo(
        _ annotation: PDFAnnotation,
        from sourcePage: PDFPage,
        originalBounds: CGRect,
        to targetPage: PDFPage,
        finalBounds: CGRect,
        tabID: UUID
    ) {
        registerUndoStep(in: tabID, actionName: "Move Annotation") { manager in
            manager.registerUndo(withTarget: self) { target in
                target.coordinator.pdfEngine.moveAnnotation(annotation, from: targetPage, to: sourcePage, newBounds: originalBounds)
                target.registerAnnotationMoveUndo(
                    annotation,
                    from: targetPage,
                    originalBounds: finalBounds,
                    to: sourcePage,
                    finalBounds: originalBounds,
                    tabID: tabID
                )
                target.markPDFDirty(tabID)
            }
        }
    }

    private func registerPageMoveUndo(from sourceIndex: Int, to destinationIndex: Int, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: "Reorder Page") { manager in
            manager.registerUndo(withTarget: self) { target in
                try? target.coordinator.pdfEngine.movePage(from: destinationIndex, to: sourceIndex, in: doc)
                target.coordinator.pdfEngine.clearThumbnailCache()
                target.registerPageMoveUndo(from: destinationIndex, to: sourceIndex, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func markPDFDirty(_ tabID: UUID, reloadView: Bool = false) {
        pdfDirtyTabs.insert(tabID)
        scheduleAutosave(tabID)
        pdfAnnotationRevisions[tabID, default: 0] += 1
        if reloadView {
            pdfRevisions[tabID, default: 0] += 1
        }
    }

    private func restoreTabSelection() {
        lastActiveSplitGroupID = nil
        let groupIDs = Set(tabs.compactMap(\.splitGroupID))
        for groupID in groupIDs {
            clearSingleMemberSplit(groupID)
        }
        let selected = tabs.first(where: { $0.id == uiState.activeTabID }) ?? tabs.first
        setActiveTab(selected?.id)
    }

    func updateTabOrder() {
        for index in tabs.indices {
            tabs[index].orderIndex = index
        }
    }

    public func recordRecentTab(_ tabID: UUID?) {
        let validIDs = Set(tabs.map(\.id))
        recentTabIDs = recentTabIDs.filter { validIDs.contains($0) }
        if let tabID, validIDs.contains(tabID) {
            recentTabIDs.removeAll { $0 == tabID }
            recentTabIDs.insert(tabID, at: 0)
        }
        for tab in tabs where !recentTabIDs.contains(tab.id) {
            recentTabIDs.append(tab.id)
        }
    }

    public var orderedTabsForSwitcher: [TabState] {
        let byID = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        var ordered: [TabState] = []
        var seen: Set<UUID> = []
        for id in recentTabIDs {
            if let tab = byID[id], seen.insert(id).inserted {
                ordered.append(tab)
            }
        }
        for tab in tabs where seen.insert(tab.id).inserted {
            ordered.append(tab)
        }
        return ordered
    }

    public func stepTabSwitcher(backward: Bool) {
        let ordered = orderedTabsForSwitcher
        guard ordered.count >= 2 else { return }
        if !isTabSwitcherPresented {
            isTabSwitcherPresented = true
            let initialIdx = backward ? (ordered.count - 1) : 1
            tabSwitcherSelectedID = ordered[initialIdx].id
        } else {
            let currentIdx = ordered.firstIndex(where: { $0.id == tabSwitcherSelectedID }) ?? 0
            let nextIdx = (currentIdx + (backward ? -1 : 1) + ordered.count) % ordered.count
            tabSwitcherSelectedID = ordered[nextIdx].id
        }
    }

    public func commitTabSwitcherSelection() {
        guard isTabSwitcherPresented else { return }
        let targetID = tabSwitcherSelectedID
        isTabSwitcherPresented = false
        tabSwitcherSelectedID = nil
        if let targetID {
            selectTab(targetID)
        }
    }

    public func cancelTabSwitcher() {
        isTabSwitcherPresented = false
        tabSwitcherSelectedID = nil
    }

    public func markdownExcerpt(for tab: TabState) -> String {
        if let cached = markdownTexts[tab.id], !cached.isEmpty {
            return String(cached.prefix(2400))
        }
        if let disk = try? String(contentsOf: tab.fileURL, encoding: .utf8) {
            return String(disk.prefix(2400))
        }
        return ""
    }

    public func requestNewGroup() {
        guard !tabs.isEmpty else {
            showStatus("Tabs require atleast 1 tab", duration: 3.0)
            return
        }
        isNewGroupSheetPresented = true
    }

    public func updateLeftSidebarScrollOffset(_ offsetY: Double) {
        let clamped = max(0, offsetY)
        guard abs(uiState.leftScrollOffsetY - clamped) > 1.0 else { return }
        uiState.leftScrollOffsetY = clamped
        scheduleUIStateSave()
    }

    public func updateRightInspectorScrollOffset(_ offsetY: Double) {
        let clamped = max(0, offsetY)
        guard abs(uiState.rightScrollOffsetY - clamped) > 1.0 else { return }
        uiState.rightScrollOffsetY = clamped
        scheduleUIStateSave()
    }

    private func scheduleUIStateSave() {
        scrollSaveTask?.cancel()
        scrollSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.saveUIState()
        }
    }

    private func loadDocumentsForPanes() {
        for pane in panes {
            if let tabID = pane.tabID {
                loadDocumentIfNeeded(for: tabID)
            }
        }
    }

    private func setActiveTab(_ tabID: UUID?) {
        uiState.activeTabID = tabID
        uiState.focusedPaneID = tabID ?? workspace.id
        preferredLeadingPaneID = nil
        if let groupID = activeTab?.splitGroupID {
            lastActiveSplitGroupID = groupID
        }
        recordRecentTab(tabID)
        if let tabID {
            ensureHistoryInitialized(for: tabID)
        }
    }

    func activateTab(_ tabID: UUID?) {
        if let previousID = activeTab?.id, previousID != tabID {
            if activeFreeTextSession?.tabID == previousID { finishFreeTextEditing() }
            if isDocumentDirty(previousID) { saveDocument(previousID) }
        }
        if activeTab?.id != tabID { findMatchIndex = 0 }
        setActiveTab(tabID)
        activePDFSelection = nil
        loadDocumentsForPanes()
        if let tabID { checkForExternalDocumentChange(tabID) }
    }

    private func persistedUIState() -> WorkspaceUIState {
        var state = uiState
        state.focusedPaneID = state.activeTabID
        return state
    }

    func persistTabsAndUI() {
        guard !isTemporaryWindow else { return }
        var persistedTabs = tabs
        let groups = Dictionary(grouping: persistedTabs.compactMap(\.splitGroupID)) { $0 }
        for index in persistedTabs.indices {
            if let groupID = persistedTabs[index].splitGroupID, groups[groupID]?.count == 1 {
                persistedTabs[index].splitGroupID = nil
                persistedTabs[index].splitWeight = nil
            }
        }
        let state = persistedUIState()
        do {
            if let group = activeGroup {
                guard coordinator.groups.contains(where: { $0.id == group.id }) else { return }
                try coordinator.store.saveGroupTabs(persistedTabs, for: group.id, uiState: state)
            } else {
                guard coordinator.isPersistedWorkspace(workspace.id) else { return }
                try coordinator.store.saveTabs(persistedTabs, for: workspace.id, uiState: state)
            }
        } catch {
            showStatus("Couldn’t save open tabs: \(error.localizedDescription)")
        }
    }

    private func saveUIState() {
        guard !isTemporaryWindow else { return }
        let state = persistedUIState()
        if let group = activeGroup {
            guard coordinator.groups.contains(where: { $0.id == group.id }) else { return }
            try? coordinator.store.saveGroupUIState(state, for: group.id)
        } else {
            guard coordinator.isPersistedWorkspace(workspace.id) else { return }
            try? coordinator.store.saveUIState(state)
        }
    }

    public static func mapPDFDisplayMode(_ mode: DefaultPDFDisplayMode) -> PDFDisplayMode {
        switch mode {
        case .singlePage: return .singlePage
        case .singlePageContinuous: return .singlePageContinuous
        case .twoUp: return .twoUp
        case .twoUpContinuous: return .twoUpContinuous
        }
    }

    public func applySettingsDefaults(_ settings: AppSettings) {
        defaultMarkdownViewMode = settings.defaultMarkdownViewMode
        defaultPDFDisplayMode = settings.defaultPDFDisplayMode
        for index in tabs.indices {
            tabs[index].pdfLayout = nil
            tabs[index].markdownLayout = nil
        }
        persistTabsAndUI()
        isPDFThumbnailsVisible = settings.defaultShowPDFThumbnails
        uiState.isLeftSidebarVisible = settings.defaultShowLeftSidebar
        uiState.isRightInspectorVisible = settings.defaultShowRightInspector
        sidebarSpace = isTemporaryWindow
            ? settings.defaultIndependentSidebarSpace
            : settings.defaultWorkspaceSidebarSpace
        saveUIState()
    }

    public func showStatus(_ message: String, duration: TimeInterval = 2.8) {
        statusMessage = message
        statusTask?.cancel()
        statusTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            if self.statusMessage == message {
                self.statusMessage = nil
            }
        }
    }
}
