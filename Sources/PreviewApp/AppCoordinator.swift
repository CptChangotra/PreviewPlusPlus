import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

/// Application-wide state coordinator managing SQLite persistence, workspaces, signatures, and the AI kill-switch.
@MainActor
@Observable
public final class AppCoordinator {
    public let store: WorkspaceStore
    public let fileSystem = FileSystemService()
    public let pdfEngine = PDFDocumentEngine()
    public let epubEngine = EPUBDocumentEngine()
    public let aiGatekeeper: AIGatekeeper
    let usesPersistentAppServices: Bool
    /// Why the saved library could not be opened. When set, this run uses a temporary store that is gone on quit.
    let libraryError: (any Error)?

    /// True on a new install until the tour has been skipped or left.
    var isOnboardingPending = false

    public var workspaces: [Workspace] = []
    public var groups: [WorkspaceGroup] = []
    /// Every workspace's Pods, so all windows showing a workspace agree on which folders it trusts.
    var pods: [WorkspacePod] = []
    public var appSettings: AppSettings
    /// The theme of books that have none of their own, shared by every window.
    public var epubGlobalAppearance: EPUBAppearanceSettings = .default
    public var savedSignatures: [SavedSignature] = []
    public var defaultWorkspaceID: UUID
    public var closedRestoreHistory: [ClosedRestoreEntry] = []
    public var recentIndependentFiles: [RecentIndependentFile] = []
    /// Every file opened lately, in any window, newest first. macOS keeps the list, and shows it in the Dock menu too.
    private(set) var recentDocuments: [URL] = []
    public var recentEPUBBooks: [RecentEPUBBook] = []
    public weak var focusedSession: WorkspaceSessionController?
    public var onRequestOpenWindow: ((UUID) -> Void)?
    public var onCLICommandHandled: (() -> Void)?

    var sessions: [UUID: WorkspaceSessionController] = [:]
    /// Where a window that is about to open should go, for a tab pulled out of another one.
    @ObservationIgnored var pendingWindowFrames: [UUID: CGRect] = [:]
    var openWindowsBySessionID: [UUID: WeakWindowBox] = [:]
    // Sessions own their active index. Share it across windows without retaining closed workspaces.
    private let linkIndicesByRootPath = NSMapTable<NSString, WorkspaceLinkIndex>.strongToWeakObjects()
    /// Renames whose links are still being updated. See `AppCoordinator+LinkUpdates.swift`.
    @ObservationIgnored var pendingMoves = WorkspaceMoveHistory()
    @ObservationIgnored var pendingMoveIndices: [WorkspaceLinkIndex] = []
    @ObservationIgnored var linkUpdateTask: Task<Void, Never>?
    weak var aboutWindow: NSWindow?
    @ObservationIgnored var shortcutGuideWindow: NSPanel?
    @ObservationIgnored lazy var recorder = NoteRecorder(coordinator: self)
    /// The Picture in Picture window that has the keyboard, if one does.
    var keyPictureID: UUID?
    var pendingFrontWindowID: UUID?
    var initialLaunchWindowID: UUID?
    var recentFinderOpenTimestamps: [String: Date] = [:]
    public let cliQueue = CLICommandQueue()
    public let foreignFileCache: ForeignFileCacheService
    @ObservationIgnored nonisolated(unsafe) private var cliObserver: NSObjectProtocol?

    public var hasOpenWorkspaceWindows: Bool {
        openWindowsBySessionID.values.contains { $0.window != nil }
    }

    func confirmQuit() -> Bool {
        for session in Array(sessions.values) where session.hasDirtyDocuments {
            guard session.flushAutosaves() else { return false }
        }
        prepareForTermination()
        return true
    }

    final class WeakWindowBox {
        weak var window: NSWindow?
        init(_ window: NSWindow) {
            self.window = window
        }
    }

    deinit {
        if let cliObserver {
            DistributedNotificationCenter.default().removeObserver(cliObserver)
        }
    }

    public convenience init(store: WorkspaceStore? = nil, foreignFileCache: ForeignFileCacheService? = nil) {
        self.init(
            usesPersistentAppServices: store == nil,
            foreignFileCache: foreignFileCache,
            openStore: { try store ?? WorkspaceStore() }
        )
    }

    init(
        usesPersistentAppServices: Bool,
        foreignFileCache: ForeignFileCacheService?,
        openStore: () throws -> WorkspaceStore
    ) {
        self.usesPersistentAppServices = usesPersistentAppServices
        self.foreignFileCache = foreignFileCache ?? ForeignFileCacheService()
        var isNewLibrary = false
        do {
            let loadedStore = try openStore()
            let settings = (try? loadedStore.fetchSettings()) ?? AppSettings()
            var loadedWorkspaces = (try? loadedStore.fetchWorkspaces()) ?? []
            isNewLibrary = loadedWorkspaces.isEmpty
            if loadedWorkspaces.isEmpty {
                let created = try loadedStore.ensureDefaultWorkspace()
                loadedWorkspaces = [created]
            }
            let signatures = (try? loadedStore.fetchSignatures()) ?? []
            let loadedGroups = (try? loadedStore.fetchGroups()) ?? []
            let resolvedDefaultID: UUID
            if let lastID = settings.lastActiveWorkspaceID,
               loadedWorkspaces.contains(where: { $0.id == lastID }) {
                resolvedDefaultID = lastID
            } else {
                resolvedDefaultID = loadedWorkspaces[0].id
            }

            self.store = loadedStore
            self.libraryError = nil
            self.appSettings = settings
            self.epubGlobalAppearance = (try? loadedStore.fetchEPUBGlobalAppearance()) ?? .default
            self.aiGatekeeper = AIGatekeeper(isAIEnabled: settings.isAIEnabled)
            self.workspaces = loadedWorkspaces
            self.groups = loadedGroups
            self.pods = (try? loadedStore.fetchPods()) ?? []
            self.savedSignatures = signatures
            self.defaultWorkspaceID = resolvedDefaultID
            self.closedRestoreHistory = (try? loadedStore.fetchClosedRestoreHistory()) ?? []
            self.recentIndependentFiles = (try? loadedStore.fetchRecentIndependentFiles()) ?? []
            self.recentEPUBBooks = (try? loadedStore.fetchRecentEPUBBooks()) ?? []
        } catch {
            // Keep files readable without the library. The app delegate tells the user nothing will be remembered.
            self.libraryError = error
            let fallbackStore = try! WorkspaceStore(inMemory: true)
            let fallbackWS = try! fallbackStore.ensureDefaultWorkspace()
            self.store = fallbackStore
            self.appSettings = AppSettings()
            self.aiGatekeeper = AIGatekeeper(isAIEnabled: false)
            self.workspaces = [fallbackWS]
            self.defaultWorkspaceID = fallbackWS.id
        }

        guard usesPersistentAppServices else {
            self.foreignFileCache.sweepOrphans(retaining: Set(sessions.keys))
            return
        }
        self.foreignFileCache.sweepOrphans(retaining: Set(sessions.keys))
        LocationPermissionPrompter.shared.restoreSavedBookmarks()

        if libraryError == nil {
            let onboarding = OnboardingState(defaults: .standard)
            onboarding.noteLaunch(isNewLibrary: isNewLibrary)
            isOnboardingPending = onboarding.isPending
        }

        self.cliObserver = DistributedNotificationCenter.default().addObserver(
            forName: CLICommandQueue.notificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                _ = self?.processPendingCLICommands()
            }
        }
    }

    public var activeSession: WorkspaceSessionController? {
        focusedSession ?? sessions[defaultWorkspaceID] ?? sessions.values.first
    }

    public var previousUsedWorkspace: Workspace? {
        workspaces.first(where: { $0.id == defaultWorkspaceID }) ?? workspaces.first
    }

    public func isPersistedWorkspace(_ id: UUID) -> Bool {
        workspaces.contains(where: { $0.id == id })
    }

    public func linkIndex(for workspace: Workspace) -> WorkspaceLinkIndex? {
        guard let rootURL = workspace.rootURL else { return nil }
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(rootURL)
        if let existing = linkIndicesByRootPath.object(forKey: canonical.path as NSString) {
            return existing
        }
        let cacheDir = usesPersistentAppServices
            ? nil
            : FileManager.default.temporaryDirectory
                .appendingPathComponent("preview-linkindex-\(workspace.id.uuidString)", isDirectory: true)
        let index = WorkspaceLinkIndex(workspaceID: workspace.id, rootURL: canonical, cacheDirectoryURL: cacheDir)
        index.scheduleRebuild()
        linkIndicesByRootPath.setObject(index, forKey: canonical.path as NSString)
        return index
    }

    public func workspaceNumber(for id: UUID) -> Int? {
        workspaces.first(where: { $0.id == id })?.number
    }

    @ObservationIgnored var recentWindowIDs: [UUID] = []
    @ObservationIgnored var windowCycleOrder: [UUID] = []
    @ObservationIgnored var windowCycleIndex = 0
    @ObservationIgnored var isTerminating = false

    func persistOpenWorkspaceWindows() {
        guard usesPersistentAppServices, !isTerminating else { return }
        let orderedKeys = NSApp.orderedWindows.compactMap { win in
            openWindowsBySessionID.first(where: { $0.value.window === win })?.key
        }
        let allKeys = orderedKeys + openWindowsBySessionID.keys.filter { !orderedKeys.contains($0) }
        var seen = Set<UUID>()
        let persistedWorkspaceIDs = allKeys.compactMap { key -> UUID? in
            guard let session = sessions[key],
                  !session.isTemporaryWindow,
                  session.activeGroup == nil,
                  isPersistedWorkspace(session.workspace.id),
                  seen.insert(session.workspace.id).inserted else {
                return nil
            }
            return session.workspace.id
        }
        try? store.saveOpenWorkspaceWindowIDs(persistedWorkspaceIDs)
    }

    func prepareForTermination() {
        for (key, box) in openWindowsBySessionID {
            if let win = box.window, let sess = sessions[key] {
                sess.flushWindowGeometrySave(for: win)
                sess.flushPendingEPUBStateSaves()
            }
        }
        persistOpenWorkspaceWindows()
        isTerminating = true
    }

    func finishOnboarding() {
        isOnboardingPending = false
        if usesPersistentAppServices { OnboardingState(defaults: .standard).finish() }
    }

    public func refreshRecentWelcomeLists() {
        recentIndependentFiles = (try? store.fetchRecentIndependentFiles()) ?? []
        recentEPUBBooks = (try? store.fetchRecentEPUBBooks()) ?? []
    }

    func loadRecentDocuments() {
        guard usesPersistentAppServices else { return }
        recentDocuments = NSDocumentController.shared.recentDocumentURLs
    }

    func noteRecentDocument(_ url: URL) {
        if usesPersistentAppServices { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
        guard recentDocuments.first != url else { return }
        recentDocuments = Array(([url] + recentDocuments.filter { $0 != url }).prefix(10))
    }

    /// macOS can only clear its whole list, so the other files are added again, oldest first.
    func forgetRecentDocument(_ url: URL) {
        recentDocuments.removeAll { $0 == url }
        guard usesPersistentAppServices else { return }
        NSDocumentController.shared.clearRecentDocuments(nil)
        for url in recentDocuments.reversed() { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
    }

    func clearRecentDocuments() {
        recentDocuments = []
        if usesPersistentAppServices { NSDocumentController.shared.clearRecentDocuments(nil) }
    }

    /// The names for the Open Recent menu. Files with the same name also show their folder.
    static func recentDocumentTitles(for urls: [URL]) -> [String] {
        let names = Dictionary(grouping: urls, by: \.lastPathComponent)
        return urls.map { url in
            names[url.lastPathComponent, default: []].count > 1
                ? "\(url.lastPathComponent) — \(url.deletingLastPathComponent().lastPathComponent)" : url.lastPathComponent
        }
    }

    public func recordRecentIndependentFile(at url: URL, kind: DocumentKind) {
        guard kind.isFile, kind != .unsupported, kind != .epub else { return }
        try? store.recordRecentIndependentFile(at: url, kind: kind)
        refreshRecentWelcomeLists()
    }

    public func removeRecentIndependentFile(_ item: RecentIndependentFile) {
        try? store.removeRecentIndependentFile(atFilePath: item.filePath)
        refreshRecentWelcomeLists()
    }

    public func removeRecentEPUBBook(_ book: RecentEPUBBook) {
        try? store.removeEPUBBookHistory(forFilePath: book.filePath)
        refreshRecentWelcomeLists()
    }
}
