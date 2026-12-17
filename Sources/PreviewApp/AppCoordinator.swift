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

    public var workspaces: [Workspace] = []
    public var groups: [WorkspaceGroup] = []
    public var appSettings: AppSettings
    public var savedSignatures: [SavedSignature] = []
    public var defaultWorkspaceID: UUID
    public var closedRestoreHistory: [ClosedRestoreEntry] = []
    public var recentIndependentFiles: [RecentIndependentFile] = []
    public var recentEPUBBooks: [RecentEPUBBook] = []
    public weak var focusedSession: WorkspaceSessionController?
    public var onRequestOpenWindow: ((UUID) -> Void)?
    public var onCLICommandHandled: (() -> Void)?

    var sessions: [UUID: WorkspaceSessionController] = [:]
    var openWindowsBySessionID: [UUID: WeakWindowBox] = [:]
    private var linkIndicesByRootPath: [String: WorkspaceLinkIndex] = [:]
    weak var aboutWindow: NSWindow?
    @ObservationIgnored var shortcutGuideWindow: NSPanel?
    var pendingFrontWindowID: UUID?
    var initialLaunchWindowID: UUID?
    var pendingWindowIDsToOpen: [UUID] = []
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

    public init(store: WorkspaceStore? = nil, foreignFileCache: ForeignFileCacheService? = nil) {
        usesPersistentAppServices = store == nil
        self.foreignFileCache = foreignFileCache ?? ForeignFileCacheService()
        do {
            let loadedStore = try store ?? WorkspaceStore()
            let settings = (try? loadedStore.fetchSettings()) ?? AppSettings()
            var loadedWorkspaces = (try? loadedStore.fetchWorkspaces()) ?? []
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
            self.appSettings = settings
            self.aiGatekeeper = AIGatekeeper(isAIEnabled: settings.isAIEnabled)
            self.workspaces = loadedWorkspaces
            self.groups = loadedGroups
            self.savedSignatures = signatures
            self.defaultWorkspaceID = resolvedDefaultID
            self.closedRestoreHistory = (try? loadedStore.fetchClosedRestoreHistory()) ?? []
            self.recentIndependentFiles = Self.filteringExisting(
                (try? loadedStore.fetchRecentIndependentFiles()) ?? [],
                path: \.filePath
            )
            self.recentEPUBBooks = Self.filteringExisting(
                (try? loadedStore.fetchRecentEPUBBooks()) ?? [],
                path: \.filePath
            )
        } catch {
            // Fallback to in-memory store if disk Application Support is unavailable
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
        if let existing = linkIndicesByRootPath[canonical.path] {
            return existing
        }
        let cacheDir = usesPersistentAppServices
            ? nil
            : FileManager.default.temporaryDirectory
                .appendingPathComponent("preview-linkindex-\(workspace.id.uuidString)", isDirectory: true)
        let index = WorkspaceLinkIndex(workspaceID: workspace.id, rootURL: canonical, cacheDirectoryURL: cacheDir)
        index.scheduleRebuild()
        linkIndicesByRootPath[canonical.path] = index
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

    private static func filteringExisting<T>(_ items: [T], path: KeyPath<T, String>) -> [T] {
        let fm = FileManager.default
        return items.filter { fm.fileExists(atPath: $0[keyPath: path]) }
    }

    public func refreshRecentWelcomeLists() {
        recentIndependentFiles = Self.filteringExisting(
            (try? store.fetchRecentIndependentFiles()) ?? [],
            path: \.filePath
        )
        recentEPUBBooks = Self.filteringExisting(
            (try? store.fetchRecentEPUBBooks()) ?? [],
            path: \.filePath
        )
    }

    public func recordRecentIndependentFile(at url: URL, kind: DocumentKind) {
        guard kind != .unsupported, kind != .graph, kind != .epub else { return }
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
