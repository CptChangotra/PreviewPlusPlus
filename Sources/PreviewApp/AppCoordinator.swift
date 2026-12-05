import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewPDF
import SwiftUI

/// Application-wide state coordinator managing SQLite persistence, workspaces, signatures, and the AI kill-switch.
@MainActor
@Observable
public final class AppCoordinator {
    public let store: WorkspaceStore
    public let fileSystem = FileSystemService()
    public let pdfEngine = PDFDocumentEngine()
    public let aiGatekeeper: AIGatekeeper

    public var workspaces: [Workspace] = []
    public var groups: [WorkspaceGroup] = []
    public var appSettings: AppSettings
    public var savedSignatures: [SavedSignature] = []
    public var defaultWorkspaceID: UUID

    private var sessions: [UUID: WorkspaceSessionController] = [:]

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
    }

    public var activeSession: WorkspaceSessionController? {
        sessions[defaultWorkspaceID] ?? sessions.values.first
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

    public func markWorkspaceActive(_ id: UUID) {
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
}
