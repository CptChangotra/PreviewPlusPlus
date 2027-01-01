import AppKit
import Observation
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewMarkdown
import PreviewPDF

/// Per-window session controller managing tabs, folder tree, tags, and active document state.
@MainActor
@Observable
public final class WorkspaceSessionController {
    public unowned let coordinator: AppCoordinator
    public var workspace: Workspace {
        didSet {
            if workspace.rootPath != oldValue.rootPath {
                retainedLinkIndex = nil
                workspaceFileNames = []
            }
        }
    }
    public var activeGroup: WorkspaceGroup? {
        didSet { if activeGroup != nil { retainedLinkIndex = nil } }
    }
    @ObservationIgnored var retainedLinkIndex: WorkspaceLinkIndex?
    public internal(set) var workspaceFileNames: [String] = []

    // MARK: - Tabs and Split Panes

    public var tabs: [TabState] = []
    let tabDragSessionID = UUID()
    let tabDragController = TabStripDragController()
    var lastActiveSplitGroupID: UUID?
    var preferredLeadingPaneID: UUID?
    @ObservationIgnored public var availableCanvasWidth: CGFloat = 960
    public let minimumPaneWidth: CGFloat = SplitPaneLayoutCalculator.defaultMinimumPaneWidth
    public let layoutCalculator = SplitPaneLayoutCalculator()
    public var recentTabIDs: [UUID] = []
    public var isTabSwitcherPresented = false
    let terminalPanel = TerminalPanelModel()
    let workspaceHighlights = WorkspaceHighlightsModel()
    var pictures: [PictureInPicture] = []
    public var tabSwitcherSelectedID: UUID? = nil

    // MARK: - Workspace and Window State

    // Scroll offsets are restoration data, not inputs to window layout. Updating
    // them must not invalidate every observer of the active tab and pane sizes.
    @ObservationIgnored private var windowState: WorkspaceUIState
    public var uiState: WorkspaceUIState {
        get {
            access(keyPath: \.uiState)
            return windowState
        }
        set {
            withMutation(keyPath: \.uiState) { windowState = newValue }
        }
    }

    func recordScrollOffset(_ offset: Double, at key: WritableKeyPath<WorkspaceUIState, Double>) -> Bool {
        guard offset.isFinite else { return false }
        let value = max(0, offset)
        guard abs(windowState[keyPath: key] - value) > 1 else { return false }
        windowState[keyPath: key] = value
        return true
    }

    public var fileTree: [FileTreeNode] = []
    public var tagsByPath: [String: DocumentTag] = [:]
    public var expandedFolderPaths: Set<String> = []
    public var externalFilePaths: [String] = []
    /// Pods whose folder is missing or can't be read, by path.
    var unavailablePodPaths: Set<String> = []
    /// Listed with the file tree, so Quick Open doesn't read every Pod from disk on each keystroke.
    var podFiles: [WorkspaceSearchResult] = []

    public var sidebarSpace: SidebarSpace = .directory

    public let createdAt = Date()
    public var isWorkspaceAutoOpenActive: Bool = false
    public var isWorkspaceAutoOpenBooksMode: Bool = false
    public var workspaceAutoOpenSecondsRemaining: Int = 5
    public var workspaceAutoOpenStartedAt: Date?
    public var workspaceAutoOpenDuration: TimeInterval = 5.0
    var workspaceOpenCandidates: [Workspace]?
    var workspaceChoiceFiles: [URL] = []
    @ObservationIgnored var workspaceAutoOpenTask: Task<Void, Never>?
    @ObservationIgnored var scrollSaveTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) var windowFrameSaveTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) var epubStateSaveTask: Task<Void, Never>?

    public var isTemporaryWindow: Bool
    public var isIndependentWelcomeContext: Bool {
        isTemporaryWindow
            || !coordinator.isPersistedWorkspace(workspace.id)
            || activeGroup?.isIndependent == true
    }
    public var isFullScreen = false {
        didSet {
            guard isFullScreen != oldValue else { return }
            leftSidebarOverlay = .hidden
            rightInspectorOverlay = .hidden
        }
    }
    public var fullScreenTopInset: CGFloat = 0
    /// The window shows only its document. Tabs, side panes and window buttons slide in from the edges.
    private(set) var isFocusMode = false {
        didSet {
            guard isFocusMode != oldValue else { return }
            leftSidebarOverlay = .hidden
            rightInspectorOverlay = .hidden
        }
    }
    /// Nothing but the document is docked: full screen or Focus Mode.
    var hidesChrome: Bool { isFullScreen || isFocusMode }
    /// When Focus Mode's tab strip is open. Only `FocusBarView` and event handlers read it,
    /// so opening the strip does not redraw the document.
    let focusBar = FullScreenNavigationModel()
    var showsFocusBar: Bool {
        focusBar.isOpen || isWorkspaceSwitcherPresented
            || tabDragController.isDragging || tabDragController.isSettling
    }
    var leftSidebarOverlay: SideIslandOverlay = .hidden
    var rightInspectorOverlay: SideIslandOverlay = .hidden
    public var permissionDeniedFolderURL: URL?
    @ObservationIgnored let titleBarRegionsBox = TitleBarRegionsBox()

    public var isNewGroupSheetPresented = false
    public var isMarkdownPrintSheetPresented = false
    public var isQuickOpenPresented = false
    var quickOpenFocusRequest = 0
    var shortcutGuideEntries: [ShortcutGuideEntry]?
    /// The step of the tour this window is on. `nil` when no tour is running.
    var tutorialStep: TutorialStep?
    @ObservationIgnored var slidesWindow: SlidesWindow?
    public var isWorkspaceSwitcherPresented = false
    public var workspacePillFrame: CGRect = .zero

    public var statusMessage: String?

    public var selectedSidebarPaths: Set<String> = []
    public var lastSelectedSidebarPath: String?
    public var renamingSidebarPath: String?
    public var pendingSidebarDraft: SidebarDraftRequest?
    public var revealScrollTargetPath: String?
    public var renamingTab: TabState?
    public var isSidebarInteractionActive = false
    /// Vim's keys move through the left pane instead of the document.
    var isSidebarFocused = false
    var sidebarKeyPress: SidebarKeyPress?
    /// The first key of a Vim command of two, such as ⌃W.
    @ObservationIgnored var pendingVimPrefix: String?

    let fileOps = FileOperationsService()
    @ObservationIgnored var fileWatcher: WorkspaceFileWatcher?
    @ObservationIgnored var fileTreeRefreshGeneration = 0
    @ObservationIgnored nonisolated(unsafe) var fileTreeRefreshTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) var epubLoadTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored nonisolated(unsafe) var digestTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored nonisolated(unsafe) var pdfSnapshotTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored nonisolated(unsafe) var appActiveObserver: NSObjectProtocol?
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored var trashedUndoStack: [(records: [TrashedFileRecord], closedTabs: [ClosedTabSnapshot], editCount: Int)] = []
    /// Goes up with every change to a document, so Undo knows whether moving a file to the Trash came after it.
    @ObservationIgnored var documentEditCount = 0

    // MARK: - Open Documents

    public var pdfDocuments: [UUID: PDFDocument] = [:]
    public var epubDocuments: [UUID: EPUBDocument] = [:]
    public var epubChapterIndices: [UUID: Int] = [:]
    public var epubBookStates: [UUID: EPUBBookState] = [:]
    @ObservationIgnored public var epubLiveCFIs: [UUID: String] = [:]
    @ObservationIgnored public var epubLiveScrollOffsets: [UUID: Double] = [:]
    @ObservationIgnored public var epubLiveScrollRatios: [UUID: Double] = [:]
    public var epubGlobalAppearance: EPUBAppearanceSettings {
        get { coordinator.epubGlobalAppearance }
        set { coordinator.epubGlobalAppearance = newValue }
    }
    public var epubAnnotationsByTab: [UUID: [EPUBAnnotation]] = [:]
    @ObservationIgnored var epubSelectionStates: [UUID: Bool] = [:]
    @ObservationIgnored var epubSelectedTexts: [UUID: String] = [:]
    @ObservationIgnored var epubSelectionReaders: [UUID: EPUBSelectionReader] = [:]
    public var epubApplyAnnotationRequest: EPUBAnnotationApplyRequest?
    public var epubRevealAnnotationRequest: EPUBAnnotationRevealRequest?
    var epubSpotRequests: [UUID: EPUBSpotRequest] = [:]
    /// Tabs showing a page of the book that is in no chapter, such as its notes.
    var epubTabsOutsideChapters: Set<UUID> = []
    public var pdfRevisions: [UUID: Int] = [:]
    public internal(set) var pdfRedactions: [UUID: [PDFRedaction]] = [:]
    public internal(set) var isExportingRedactedCopy = false
    public var pdfAnnotationRevisions: [UUID: Int] = [:]
    public internal(set) var newPDFTabIDs: Set<UUID> = []
    public var pdfZoomRevisions: [UUID: Int] = [:]
    /// Goes up when the reader switches a tab's dark pages, so its canvas plays the wave.
    public var pdfDarkPagesRevisions: [UUID: Int] = [:]
    public var pdfFitRevisions: [UUID: Int] = [:]
    public var pdfFitWidthRevisions: [UUID: Int] = [:]
    public var pdfFitHeightRevisions: [UUID: Int] = [:]
    public var pdfFitMetricsByTab: [UUID: PDFZoomFitMetrics] = [:]
    public var pdfDirtyTabs: Set<UUID> = []
    var defaultPDFDisplayMode: DefaultPDFDisplayMode

    public var isPDFThumbnailsVisible = false

    public internal(set) var tabHistories: [UUID: NavigationHistoryStack] = [:]
    @ObservationIgnored var isNavigatingHistory = false

    var pdfUndoManagers: [UUID: TabUndoManager] = [:]
    public var undoStateVersion = 0
    @ObservationIgnored private var livePDFViewsByTabID: [UUID: WeakInteractivePDFView] = [:]

    private struct WeakInteractivePDFView {
        weak var view: InteractivePDFView?
    }

    func registerPDFView(_ view: InteractivePDFView?, for tabID: UUID) {
        if let view {
            livePDFViewsByTabID[tabID] = WeakInteractivePDFView(view: view)
        } else {
            livePDFViewsByTabID.removeValue(forKey: tabID)
        }
    }

    func registeredPDFView(for tabID: UUID) -> InteractivePDFView? {
        livePDFViewsByTabID[tabID]?.view
    }

    func hideDocumentViewsImmediately(for tabID: UUID) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if let pdfView = livePDFViewsByTabID[tabID]?.view {
            pdfView.isHidden = true
        }
        if let controller = markdownControllers[tabID] {
            controller.textView?.enclosingScrollView?.isHidden = true
            controller.textView?.isHidden = true
            controller.webView?.isHidden = true
        }
    }

    var rtfDocuments: [UUID: RTFDocument] = [:]
    @ObservationIgnored nonisolated(unsafe) var rtfLoadTasks: [UUID: Task<Void, Never>] = [:]
    public var markdownTexts: [UUID: String] = [:]
    public var markdownDirtyTabs: Set<UUID> = []
    @ObservationIgnored var autosaveTasks: [UUID: Task<Void, Never>] = [:]
    var documentVersions: [UUID: DocumentFileVersion] = [:]
    public internal(set) var documentLoadErrors: [UUID: String] = [:]
    public internal(set) var documentSaveErrors: [UUID: String] = [:]
    public internal(set) var documentConflicts: Set<UUID> = []
    var defaultMarkdownViewMode: MarkdownViewMode
    public var markdownContentWidthOverridesByPath: [String: MarkdownContentWidth] = [:]
    public var untitledMarkdownContentWidths: [UUID: MarkdownContentWidth] = [:]
    @ObservationIgnored var markdownControllers: [UUID: MarkdownEditorController] = [:]

    public struct IndependentFileNotice: Identifiable, Equatable {
        public let id = UUID()
        public let noteURL: URL

        public init(noteURL: URL) {
            self.noteURL = noteURL
        }
    }

    public var armedMarkdownFormat: MarkdownArmedFormat?
    public var markdownAssetRevision = 0
    public var remoteContentApprovedTabs: Set<UUID> = []
    public var independentFileNotice: IndependentFileNotice?
    var shownWikilinkNoticePaths: Set<String> = []
    @ObservationIgnored var pendingUploadTokens: [String: UUID] = [:]
    @ObservationIgnored var untitledAssetFolders: [UUID: URL] = [:]
    @ObservationIgnored var untitledPastedImages: [UUID: [(tempURL: URL, linkTarget: String)]] = [:]
    @ObservationIgnored public var largeImagePasteCompletion: (() -> Void)?

    public var imageRotations: [UUID: Double] = [:]
    /// Goes up whenever the app itself rewrites a picture, so that its views load it again.
    var imageRevisions: [UUID: Int] = [:]
    var croppingImageTabID: UUID?
    @ObservationIgnored var editingImageTabIDs: Set<UUID> = []

    public internal(set) var isNewDocumentPanelPresented = false
    /// A panel with a text field is open over the document, which must leave clicks and keys to it.
    var isEntryPanelOpen: Bool { isQuickOpenPresented || isNewDocumentPanelPresented }
    public var preferredNewDocumentType: CLINewDocumentType = .markdown
    public var pendingNewDocumentDirectory: URL?
    public var pendingNewDocumentName: String = ""

    // MARK: - PDF Tools

    public var activePDFSelection: PDFSelection?
    /// Ask is reading the document, which takes a moment for a scan.
    var isReadingForAsk = false
    @ObservationIgnored var askTask: Task<Void, Never>?
    /// Kept for each translation tab until it closes.
    @ObservationIgnored var translations: [UUID: PDFTranslation] = [:]
    @ObservationIgnored var documentTranslations: [UUID: DocumentTranslation] = [:]
    public var pdfInteractionMode: PDFInteractionMode = .browse
    public var previousPDFInteractionMode: PDFInteractionMode = .browse
    public var pdfHighlightColor: PDFHighlightColor = .yellow
    public var pdfBrushSize: Double = 2.5
    public var pdfEraserMode: PDFEraserMode = .stroke
    public var pdfEraserSize: Double = PDFEraserPreferences.loadSize() {
        didSet {
            let clamped = PDFEraserPreferences.clampedSize(pdfEraserSize)
            if pdfEraserSize != clamped {
                pdfEraserSize = clamped
            }
            PDFEraserPreferences.saveSize(clamped)
        }
    }
    public var pendingSignatureForPlacement: SavedSignature?
    public var pendingImageForPlacement: NSImage?
    public let textBoxController = TextBoxController()
    public var toolTextBoxStyle: TextBoxStyle?
    public var textBoxConflictNotice: String?
    public let imageObjectController = ImageObjectController()
    @ObservationIgnored var cleanPDFSnapshots: [UUID: PDFDocumentContentSnapshot] = [:]
    @ObservationIgnored public var onRequestSaveAsURL: ((TabState) -> URL?)?
    /// Hands a file to another app or shows it in Finder. Tests replace it, so that they open nothing.
    @ObservationIgnored var showOutsidePreview: (URL, OutsideFileAction) -> Void = { $1.perform(on: $0) }
    /// Names from the link index, kept until the index changes.
    @ObservationIgnored var workspaceNames: WorkspaceNames?
    public var selectedGalleryPageIDs: [UUID: Set<ObjectIdentifier>] = [:]
    @ObservationIgnored var lastGalleryAnchorPageID: [UUID: ObjectIdentifier] = [:]
    @ObservationIgnored var textBoxInspectorFrame: CGRect = .zero
    var pdfSearchResult: (request: PDFSearchScan, pages: [Int: [RecognizedTextLine]])?
    var pdfOCRRevisions: [UUID: Int] = [:]

    public var isSlideInSheetPresented = false
    public var isSignaturePadPresented = false

    // MARK: - Search

    public var scopedSearchFolderURL: URL?

    public var findQuery = "" {
        didSet { findMatchIndex = 0 }
    }
    public var findOptions = DocumentFindOptions() {
        didSet { findMatchIndex = 0 }
    }
    public var isFindPresented = false {
        didSet { if !isFindPresented { pdfSearchResult = nil; epubFindResult = nil; vimSearch = nil } }
    }
    /// The find bar was opened with Vim's `/` or `?`, so matches count from the cursor and Enter returns to the text.
    var vimSearch: VimSearch?
    public internal(set) var findFocusRequest = 0
    /// The find bar also shows its Replace row, for text that can be edited.
    var isReplacePresented = false
    var replacementText = ""
    var goToPageRequest = 0
    public var findMatchCount = 0
    public var findMatchIndex = 0

    var epubSearchReveals: [UUID: EPUBTextRevealRequest] = [:]
    var epubFindResult: (scan: EPUBFindScan, matches: [EPUBFindMatch])?
    var isWorkspaceContentSearchPresented = false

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
            self.windowState = (try? coordinator.store.fetchGroupUIState(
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
            self.windowState = (try? coordinator.store.fetchUIState(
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
            self.windowState = WorkspaceUIState(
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
        self.markdownContentWidthOverridesByPath = (try? coordinator.store.fetchAllMarkdownContentWidths()) ?? [:]

        restoreTabSelection()
        refreshFileTree()
        loadDocumentsForPanes()
        setupFileWatcher()

        if coordinator.usesPersistentAppServices {
            appActiveObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reconcileFilesystemAndCachesOnActivate()
                }
            }
        }

        // Read once: switching workspace or group keeps the window's mode.
        self.isFocusMode = windowState.isFocusMode

        if startWorkspaceCountdown {
            // A first launch offers the tour instead of counting down to an empty workspace.
            if coordinator.isOnboardingPending {
                tutorialStep = .welcome
            } else {
                startWorkspaceAutoOpenCountdown()
            }
        }
        imageObjectController.undoRouting = { [weak self] tabID in
            let owner = self?.undoManager(for: tabID).owner
            return { owner?.session?.imageObjectController }
        }
    }

    deinit {
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
        }
        fileTreeRefreshTask?.cancel()
        windowFrameSaveTask?.cancel()
        epubStateSaveTask?.cancel()
        for task in rtfLoadTasks.values { task.cancel() }
        for task in epubLoadTasks.values { task.cancel() }
        for task in digestTasks.values { task.cancel() }
        for task in pdfSnapshotTasks.values { task.cancel() }
        workspaceAutoOpenTask?.cancel()
        scrollSaveTask?.cancel()
        statusTask?.cancel()
    }

    public func applyViewDefaults(_ settings: AppSettings) {
        defaultMarkdownViewMode = settings.defaultMarkdownViewMode
        defaultPDFDisplayMode = settings.defaultPDFDisplayMode
        let isContinuous = Self.mapPDFDisplayMode(defaultPDFDisplayMode).isContinuous
        for index in tabs.indices {
            tabs[index].pdfLayout = nil
            tabs[index].markdownLayout = nil
            tabs[index].pdfDarkPages = nil
            if isContinuous && tabs[index].kind == .pdf && tabs[index].zoomMode == .fitPage {
                tabs[index].zoomMode = .fitHeight
            }
        }
        persistTabsAndUI()
        isPDFThumbnailsVisible = settings.defaultShowPDFThumbnails
        saveUIState()
    }

    public func applyPanelDefaults(_ settings: AppSettings) {
        uiState.isLeftSidebarVisible = settings.defaultShowLeftSidebar
        uiState.isRightInspectorVisible = settings.defaultShowRightInspector
        sidebarSpace = isTemporaryWindow
            ? settings.defaultIndependentSidebarSpace
            : settings.defaultWorkspaceSidebarSpace
        saveUIState()
    }

    static let focusModeMessage = "Focus Mode is on. Point at the top edge for your tabs, or press ⌃⌘B to leave."

    func setFocusMode(_ isOn: Bool) {
        guard isOn != isFocusMode, !(isOn && isWorkspaceAutoOpenActive) else { return }
        NSScrollView.holdScrollPositionThroughInsetChanges()
        isFocusMode = isOn
        saveUIState()
        if isOn {
            showStatus(Self.focusModeMessage, duration: 4)
        } else if statusMessage == Self.focusModeMessage {
            statusMessage = nil
        }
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
