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

    public var workspaces: [Workspace] = []
    public var groups: [WorkspaceGroup] = []
    public var appSettings: AppSettings
    public var savedSignatures: [SavedSignature] = []
    public var defaultWorkspaceID: UUID
    public weak var focusedSession: WorkspaceSessionController?
    public var onRequestOpenWindow: ((UUID) -> Void)?

    private var sessions: [UUID: WorkspaceSessionController] = [:]
    private var initialLaunchWindowID: UUID?
    private var pendingWindowIDsToOpen: [UUID] = []
    private var recentFinderOpenTimestamps: [String: Date] = [:]
    private let cliQueue = CLICommandQueue()
    @ObservationIgnored nonisolated(unsafe) private var cliObserver: NSObjectProtocol?

    deinit {
        if let cliObserver {
            DistributedNotificationCenter.default().removeObserver(cliObserver)
        }
    }

    public init() {
        do {
            let loadedStore = try WorkspaceStore()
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

        LocationPermissionPrompter.shared.restoreSavedBookmarks()

        self.cliObserver = DistributedNotificationCenter.default().addObserver(
            forName: CLICommandQueue.notificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.processPendingCLICommands()
            }
        }
    }

    public var activeSession: WorkspaceSessionController? {
        focusedSession ?? sessions[defaultWorkspaceID] ?? sessions.values.first
    }

    public var previousUsedWorkspace: Workspace? {
        workspaces.first(where: { $0.id == defaultWorkspaceID }) ?? workspaces.first
    }

    /// Lists saved workspaces with the most recently used workspace placed first.
    public var previousWorkspacesForSelection: [Workspace] {
        guard let preferred = previousUsedWorkspace else { return workspaces }
        return [preferred] + workspaces.filter { $0.id != preferred.id }
    }

    public func isPersistedWorkspace(_ id: UUID) -> Bool {
        workspaces.contains(where: { $0.id == id })
    }

    public func workspaceNumber(for id: UUID) -> Int? {
        guard let idx = workspaces.firstIndex(where: { $0.id == id }) else { return nil }
        return idx + 1
    }

    /// Window ID used when launching Preview++ without an explicit Finder document.
    public func startupDefaultWindowID() -> UUID {
        if let initialLaunchWindowID, sessions[initialLaunchWindowID] != nil {
            return initialLaunchWindowID
        }
        let id = createStartupWindowID()
        initialLaunchWindowID = id
        return id
    }

    /// Opens a fresh independent window that counts down 5 seconds before defaulting to the previous workspace.
    public func createEmptyWindowID(startWorkspaceCountdown: Bool = true) -> UUID {
        createStartupWindowID(startWorkspaceCountdown: startWorkspaceCountdown)
    }

    public func createStartupWindowID(startWorkspaceCountdown: Bool = true) -> UUID {
        let id = UUID()
        let ws = Workspace(id: id, name: "Independent", rootPath: nil, color: .slate, sortOrder: workspaces.count)
        let session = WorkspaceSessionController(
            workspace: ws,
            coordinator: self,
            isTemporaryWindow: false,
            startWorkspaceCountdown: startWorkspaceCountdown && (!workspaces.isEmpty || !independentGroups.isEmpty)
        )
        sessions[id] = session
        focusedSession = session
        return id
    }

    public func session(for workspaceID: UUID) -> WorkspaceSessionController {
        if let existing = sessions[workspaceID] {
            return existing
        }
        let workspace = workspaces.first(where: { $0.id == workspaceID })
            ?? workspaces.first
            ?? Workspace(id: workspaceID, name: "Study Space")
        let session = WorkspaceSessionController(workspace: workspace, coordinator: self)
        sessions[workspaceID] = session
        return session
    }

    public func createTemporaryWindowID() -> UUID {
        let id = UUID()
        let ws = Workspace(id: id, name: "Independent", rootPath: nil, color: .amber, sortOrder: workspaces.count)
        let session = WorkspaceSessionController(workspace: ws, coordinator: self, isTemporaryWindow: true)
        sessions[id] = session
        return id
    }

    public func requestOpenWindow(_ id: UUID) {
        if let onRequestOpenWindow {
            onRequestOpenWindow(id)
        } else if !pendingWindowIDsToOpen.contains(id) {
            pendingWindowIDsToOpen.append(id)
        }
    }

    public func registerWindowOpener(_ opener: @escaping (UUID) -> Void) {
        onRequestOpenWindow = opener
        let queued = pendingWindowIDsToOpen
        pendingWindowIDsToOpen.removeAll()
        for id in queued {
            opener(id)
        }
    }

    /// Handles a file opened from Finder: always opens in its own independent window.
    /// If Preview++ just cold-launched with an untouched countdown window, converts that window directly
    /// so Finder double-click doesn't leave an extra startup window behind.
    public func openFileFromFinder(_ url: URL, now: Date = Date()) {
        let standardized = url.standardizedFileURL
        guard standardized.isFileURL else { return }

        // SwiftUI WindowGroup may invoke .onOpenURL across multiple scene listeners; deduplicate rapid repeats.
        if let last = recentFinderOpenTimestamps[standardized.path],
           now.timeIntervalSince(last) < 0.5 {
            return
        }
        recentFinderOpenTimestamps[standardized.path] = now

        if let startupID = initialLaunchWindowID,
           let startupSession = sessions[startupID],
           startupSession.tabs.isEmpty,
           startupSession.isWorkspaceAutoOpenActive,
           now.timeIntervalSince(startupSession.createdAt) < 2.5 {
            startupSession.becomeIndependentWindow()
            startupSession.openFile(standardized, inNewTab: false, allowOutsideWorkspacePrompt: false)
            focusedSession = startupSession
            return
        }

        openFileIndependently(standardized)
    }

    /// Leaves the active workspace and opens a single file in a new independent window.
    public func openFileIndependently(_ url: URL) {
        let id = createTemporaryWindowID()
        let independentSession = session(for: id)
        independentSession.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
        focusedSession = independentSession
        requestOpenWindow(id)
    }

    public func createWorkspace(name: String, color: WorkspaceColor, rootURL: URL?) -> Workspace {
        let workspace = Workspace(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Workspace" : name,
            rootPath: rootURL?.standardizedFileURL.path,
            color: color,
            sortOrder: workspaces.count
        )
        try? store.saveWorkspace(workspace)
        workspaces.append(workspace)
        markWorkspaceActive(workspace.id)
        return workspace
    }

    public func updateWorkspace(_ workspace: Workspace) {
        try? store.saveWorkspace(workspace)
        if let idx = workspaces.firstIndex(where: { $0.id == workspace.id }) {
            workspaces[idx] = workspace
        }
        if let session = sessions[workspace.id] {
            session.workspace = workspace
            session.refreshFileTree()
        }
    }

    public var independentGroups: [WorkspaceGroup] {
        groups.filter { $0.isIndependent }
    }

    public func groups(in workspaceID: UUID) -> [WorkspaceGroup] {
        groups.filter { $0.workspaceID == workspaceID }
    }

    public func createGroup(
        name: String,
        workspaceID: UUID?,
        color: WorkspaceColor,
        filePaths: [String] = []
    ) -> WorkspaceGroup {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = WorkspaceGroup(
            name: trimmed.isEmpty ? "Group" : trimmed,
            workspaceID: workspaceID,
            color: color,
            filePaths: filePaths,
            sortOrder: groups.count
        )
        try? store.saveGroup(group)
        groups.append(group)
        return group
    }

    public func updateGroup(_ group: WorkspaceGroup) {
        try? store.saveGroup(group)
        if let idx = groups.firstIndex(where: { $0.id == group.id }) {
            groups[idx] = group
        }
        for session in sessions.values where session.activeGroup?.id == group.id {
            session.activeGroup = group
            session.refreshFileTree()
        }
    }

    public func deleteGroup(id: UUID) {
        try? store.deleteGroup(id: id)
        groups.removeAll { $0.id == id }
        for session in sessions.values where session.activeGroup?.id == id {
            session.exitGroup()
        }
    }

    public func markSessionFocused(_ session: WorkspaceSessionController) {
        focusedSession = session
        if !session.isTemporaryWindow && isPersistedWorkspace(session.workspace.id) {
            markWorkspaceActive(session.workspace.id)
        }
    }

    public func markWorkspaceActive(_ id: UUID) {
        guard isPersistedWorkspace(id) else { return }
        defaultWorkspaceID = id
        appSettings.lastActiveWorkspaceID = id
        try? store.saveSettings(appSettings)
    }

    public func markGroupActive(_ groupID: UUID?) {
        appSettings.lastActiveGroupID = groupID
        try? store.saveSettings(appSettings)
    }

    public func toggleAIEnabled() {
        setAIEnabled(!appSettings.isAIEnabled)
    }

    public func disableAllAI() {
        setAIEnabled(false)
    }

    public func setAIEnabled(_ enabled: Bool) {
        appSettings.isAIEnabled = enabled
        aiGatekeeper.setAIEnabled(enabled)
        try? store.saveSettings(appSettings)
    }

    public func saveNewSignature(name: String, pngData: Data) {
        let signature = SavedSignature(name: name, pngData: pngData)
        try? store.saveSignature(signature)
        savedSignatures.insert(signature, at: 0)
    }

    public func deleteSignature(_ signature: SavedSignature) {
        try? store.deleteSignature(id: signature.id)
        savedSignatures.removeAll { $0.id == signature.id }
    }

    // MARK: - CLI Command Processing

    public func processPendingCLICommands() {
        let envelopes = cliQueue.dequeueAll()
        guard !envelopes.isEmpty else { return }
        for envelope in envelopes {
            handleCLICommand(envelope.command)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    public func handleCLICommand(_ command: CLICommand) {
        switch command {
        case .showHelp, .openApp:
            NSApp.activate(ignoringOtherApps: true)

        case .openFiles(let paths):
            let targetSession = activeSession ?? session(for: defaultWorkspaceID)
            for (idx, path) in paths.enumerated() {
                targetSession.openFile(URL(fileURLWithPath: path), inNewTab: idx > 0)
            }
            requestOpenWindow(targetSession.workspace.id)

        case .openWorkspace(let directoryPath, let temporary):
            let rawDirURL = URL(fileURLWithPath: directoryPath, isDirectory: true).standardizedFileURL
            let dirURL = LocationPermissionPrompter.shared.requestAccessIfNeeded(
                for: rawDirURL,
                isDirectory: true,
                reason: "Opening workspace folder via ppp CLI.",
                forcePrompt: true
            ) ?? rawDirURL
            if temporary {
                let id = UUID()
                let tempWS = Workspace(
                    id: id,
                    name: dirURL.lastPathComponent,
                    rootPath: dirURL.path,
                    color: .amber,
                    sortOrder: workspaces.count
                )
                let tempSession = WorkspaceSessionController(workspace: tempWS, coordinator: self, isTemporaryWindow: true)
                sessions[id] = tempSession
                requestOpenWindow(id)
            } else {
                if let existing = workspaces.first(where: { $0.rootURL?.standardizedFileURL.path == dirURL.path }) {
                    markWorkspaceActive(existing.id)
                    requestOpenWindow(existing.id)
                } else {
                    let created = createWorkspace(name: dirURL.lastPathComponent, color: .sage, rootURL: dirURL)
                    requestOpenWindow(created.id)
                }
            }

        case .openGroup(let paths, let workspaceName, let temporary):
            let matchedWorkspace: Workspace?
            if let workspaceName {
                matchedWorkspace = CLIArgumentParser.matchWorkspace(named: workspaceName, in: workspaces)
                guard matchedWorkspace != nil else {
                    activeSession?.showStatus("Workspace '\(workspaceName)' not found")
                    return
                }
            } else {
                matchedWorkspace = nil
            }

            let firstName = URL(fileURLWithPath: paths[0]).deletingPathExtension().lastPathComponent
            let groupName = paths.count == 1 ? firstName : "\(firstName) +\(paths.count - 1)"

            let group: WorkspaceGroup
            if temporary {
                group = WorkspaceGroup(
                    name: groupName,
                    workspaceID: matchedWorkspace?.id,
                    color: matchedWorkspace?.color ?? .amber,
                    filePaths: paths,
                    sortOrder: groups.count
                )
            } else {
                group = createGroup(
                    name: groupName,
                    workspaceID: matchedWorkspace?.id,
                    color: matchedWorkspace?.color ?? .lavender,
                    filePaths: paths
                )
            }

            let targetSession: WorkspaceSessionController
            if let ws = matchedWorkspace {
                targetSession = session(for: ws.id)
                targetSession.switchToGroup(group, isTemporary: temporary)
            } else if temporary {
                let tempID = createTemporaryWindowID()
                targetSession = session(for: tempID)
                targetSession.switchToGroup(group, isTemporary: true)
            } else {
                targetSession = activeSession ?? session(for: defaultWorkspaceID)
                targetSession.switchToGroup(group, isTemporary: false)
            }

            for path in paths {
                targetSession.openFile(URL(fileURLWithPath: path), inNewTab: true, allowOutsideWorkspacePrompt: false)
            }
            requestOpenWindow(targetSession.workspace.id)

        case .newDocument(let kind, let directoryPath, let fileName):
            let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true).standardizedFileURL
            let targetWS = workspaces.first(where: { $0.rootURL?.standardizedFileURL.path == dirURL.path })
            let targetSession = targetWS.map { session(for: $0.id) } ?? activeSession ?? session(for: defaultWorkspaceID)

            switch kind {
            case .pdf:
                targetSession.pendingNewDocumentDirectory = dirURL
                targetSession.preferredNewDocumentType = .pdf
                targetSession.pendingNewDocumentName = fileName ?? ""
                targetSession.isNewDocumentSheetPresented = true
            case .markdown:
                if let created = try? fileSystem.createMarkdownNote(named: fileName ?? "Untitled", in: dirURL) {
                    targetSession.refreshFileTree()
                    targetSession.openFile(created)
                }
            }
            requestOpenWindow(targetSession.workspace.id)
        }
    }
}
