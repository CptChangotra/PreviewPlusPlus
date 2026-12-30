import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

extension AppCoordinator {
    public func createWorkspace(name: String, color: WorkspaceColor, rootURL: URL?) -> Workspace {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let workspace = Workspace(
            name: NamePolicy.available(trimmed.isEmpty ? "Workspace" : trimmed, existing: names()),
            rootPath: rootURL?.standardizedFileURL.path,
            color: color
        )
        do {
            try store.saveWorkspace(workspace)
            try reloadWorkspaces()
        } catch {
            activeSession?.showStatus(error.localizedDescription)
            return workspace
        }
        markWorkspaceActive(workspace.id)
        return workspaces.first { $0.id == workspace.id } ?? workspace
    }

    @discardableResult
    func moveWorkspaceFile(
        _ source: URL, into folder: URL, root: URL, importingInto workspaceID: UUID? = nil
    ) throws -> URL {
        let source = source.standardizedFileURL
        let destination = try fileSystem.workspaceMoveDestination(
            for: source, into: folder, root: root, allowExternalSource: workspaceID != nil
        )
        if destination.path == source.path {
            if let workspaceID {
                try store.removeExternalFilePath(source.path, from: workspaceID)
                for session in sessions.values where session.workspace.id == workspaceID {
                    session.externalFilePaths.removeAll { $0 == source.path }
                    session.refreshFileTree()
                }
            }
            return destination
        }
        let sourceVersion = try openDocumentVersion(at: source)
        try FileManager.default.moveItem(at: source, to: destination)
        do {
            try store.replaceFilePath(source, with: destination, importedInto: workspaceID)
        } catch {
            try FileManager.default.moveItem(at: destination, to: source)
            throw error
        }
        groups = (try? store.fetchGroups()) ?? groups
        refreshRecentWelcomeLists()
        rememberWorkspaceFile(destination)
        for session in sessions.values {
            session.didMoveWorkspaceFile(
                from: source, to: destination, sourceVersion: sourceVersion,
                importedIntoCurrentWorkspace: session.workspace.id == workspaceID
            )
        }
        updateLinks(afterMoving: source, to: destination)
        return destination
    }

    // Only open documents need conflict tracking. Avoid hashing large archives on the main thread.
    private func openDocumentVersion(at source: URL) throws -> DocumentFileVersion? {
        guard sessions.values.contains(where: { session in
            session.tabs.contains { $0.filePath == source.path }
        }) else { return nil }
        return try DocumentFileVersion.read(at: source)
    }

    func renameWorkspaceItem(_ source: URL, to newName: String) throws -> URL {
        let stdSource = source.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: stdSource.path, isDirectory: &isDir) else {
            throw FileOperationError.sourceMissing
        }
        let sourceVersion: DocumentFileVersion? = isDir.boolValue ? nil : (try? openDocumentVersion(at: stdSource))
        let result = FileOperationsService().renameItem(at: stdSource, to: newName)
        let destination = try result.get()
        guard destination.path != stdSource.path else { return destination }

        do {
            if isDir.boolValue {
                try store.replaceFolderPathPrefix(stdSource, with: destination)
            } else {
                try store.replaceFilePath(stdSource, with: destination)
            }
        } catch {
            try? FileManager.default.moveItem(at: destination, to: stdSource)
            throw error
        }

        groups = (try? store.fetchGroups()) ?? groups
        refreshRecentWelcomeLists()
        let oldPods = Set(pods)
        pods = (try? store.fetchPods()) ?? pods
        if !isDir.boolValue {
            rememberWorkspaceFile(destination)
        }
        for session in sessions.values {
            if isDir.boolValue {
                session.didRenameWorkspaceFolder(from: stdSource, to: destination)
            } else {
                session.didMoveWorkspaceFile(from: stdSource, to: destination, sourceVersion: sourceVersion)
            }
        }
        for id in Set(pods.filter { !oldPods.contains($0) }.map(\.workspaceID)) { reloadPods(in: id) }
        updateLinks(afterMoving: stdSource, to: destination)
        return destination
    }

    func rememberWorkspaceFile(_ file: URL) {
        if usesPersistentAppServices { LocationPermissionPrompter.shared.saveBookmark(for: file) }
    }

    /// Every workspace and group name, leaving out the item being named.
    func names(excluding id: UUID? = nil) -> [String] {
        workspaces.filter { $0.id != id }.map(\.name) + groups.filter { $0.id != id }.map(\.name)
    }

    public func nameProblem(_ name: String, excluding id: UUID? = nil) -> NamePolicy.Problem? {
        NamePolicy.problem(with: name, existing: names(excluding: id))
    }

    @discardableResult
    public func updateWorkspace(_ workspace: Workspace) -> Bool {
        var workspace = workspace
        // Only a changed name is checked, so older duplicates can still be edited.
        if workspace.name != workspaces.first(where: { $0.id == workspace.id })?.name {
            workspace.name = NamePolicy.available(workspace.name, existing: names(excluding: workspace.id))
        }
        // A file must be in the workspace or in a Pod, never both.
        if let root = workspace.rootURL, workspace.rootPath != workspaces.first(where: { $0.id == workspace.id })?.rootPath,
           let pod = pods.first(where: { $0.workspaceID == workspace.id && WorkspacePod.overlap($0.folderURL, root) }) {
            let reason = "This folder overlaps the Pod “\(pod.name)”. Remove the Pod first."
            activeSession?.presentFileOperationError(
                CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: reason]),
                title: "Could Not Use “\(root.lastPathComponent)”"
            )
            return false
        }
        do {
            try store.saveWorkspace(workspace)
            try reloadWorkspaces()
        } catch {
            activeSession?.showStatus(error.localizedDescription)
            return false
        }
        for session in sessions.values where session.workspace.id == workspace.id {
            session.refreshFileTree()
        }
        return true
    }

    public func moveWorkspace(id: UUID, by offset: Int) {
        do {
            try store.moveWorkspace(id: id, by: offset)
            try reloadWorkspaces()
        } catch {
            activeSession?.showStatus(error.localizedDescription)
        }
    }

    private func reloadWorkspaces() throws {
        workspaces = try store.fetchWorkspaces()
        for session in sessions.values {
            if let workspace = workspaces.first(where: { $0.id == session.workspace.id }),
               workspace != session.workspace {
                session.workspace = workspace
            }
        }
    }

    public func confirmAndDeleteWorkspace(_ workspace: Workspace) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete workspace “\(workspace.name)”?"
        let groupCount = groups(in: workspace.id).count
        let groupHint = groupCount > 0
            ? " This will also remove its \(groupCount) workspace \(groupCount == 1 ? "group" : "groups")."
            : ""
        alert.informativeText = "Your files and folders on disk will not be deleted.\(groupHint)"
        alert.alertStyle = .warning
        let deleteBtn = alert.addButton(withTitle: "Delete Workspace")
        deleteBtn.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        deleteWorkspace(id: workspace.id)
        return true
    }

    public func deleteWorkspace(id: UUID) {
        do {
            try store.deleteWorkspace(id: id)
            try reloadWorkspaces()
        } catch {
            activeSession?.showStatus(error.localizedDescription)
            return
        }
        groups.removeAll { $0.workspaceID == id }
        pods.removeAll { $0.workspaceID == id }

        appSettings.dockWorkspaceIDs.remove(id)
        if appSettings.lastActiveWorkspaceID == id {
            appSettings.lastActiveWorkspaceID = workspaces.first?.id
        }
        if let lastGroupID = appSettings.lastActiveGroupID,
           !groups.contains(where: { $0.id == lastGroupID }) {
            appSettings.lastActiveGroupID = nil
        }
        if let first = workspaces.first {
            defaultWorkspaceID = first.id
        }
        saveOrWarn("Could not save your settings.") { try store.saveSettings(appSettings) }

        for session in sessions.values where session.workspace.id == id {
            if let fallback = workspaces.first {
                session.switchWorkspace(to: fallback)
            } else {
                session.becomeIndependentWindow()
            }
        }
    }

    /// The workspaces chosen for the Dock icon's right-click menu, in their numbered order.
    var dockWorkspaces: [Workspace] {
        workspaces.filter { appSettings.dockWorkspaceIDs.contains($0.id) }
    }

    func setShowsInDock(_ shows: Bool, workspaceID: UUID) {
        updateAppSettings {
            if shows {
                $0.dockWorkspaceIDs.insert(workspaceID)
            } else {
                $0.dockWorkspaceIDs.remove(workspaceID)
            }
        }
    }

    var groupsByName: [WorkspaceGroup] {
        groups.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public var independentGroups: [WorkspaceGroup] {
        groupsByName.filter { $0.isIndependent }
    }

    public func groups(in workspaceID: UUID) -> [WorkspaceGroup] {
        groupsByName.filter { $0.workspaceID == workspaceID }
    }

    public func createGroup(
        name: String,
        workspaceID: UUID?,
        color: WorkspaceColor,
        filePaths: [String] = []
    ) -> WorkspaceGroup {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = WorkspaceGroup(
            name: NamePolicy.available(trimmed.isEmpty ? "Group" : trimmed, existing: names()),
            workspaceID: workspaceID,
            color: color,
            filePaths: filePaths,
            sortOrder: groups.count
        )
        saveOrWarn("Could not save group “\(group.name)”.") { try store.saveGroup(group) }
        groups.append(group)
        return group
    }

    @discardableResult
    public func updateGroup(_ group: WorkspaceGroup) -> Bool {
        var group = group
        if group.name != groups.first(where: { $0.id == group.id })?.name {
            group.name = NamePolicy.available(group.name, existing: names(excluding: group.id))
        }
        let saved = saveOrWarn("Could not save group “\(group.name)”.") { try store.saveGroup(group) }
        if let idx = groups.firstIndex(where: { $0.id == group.id }) {
            groups[idx] = group
        }
        for session in sessions.values where session.activeGroup?.id == group.id {
            session.activeGroup = group
            session.refreshFileTree()
        }
        return saved
    }

    @discardableResult
    func assignGroup(_ groupID: UUID, to workspaceID: UUID) throws -> Bool {
        guard let index = groups.firstIndex(where: { $0.id == groupID }),
              let workspace = workspaces.first(where: { $0.id == workspaceID }),
              groups[index].workspaceID != workspaceID else { return false }

        var group = groups[index]
        group.workspaceID = workspaceID
        try store.saveGroup(group)
        groups[index] = group
        for session in sessions.values where session.activeGroup?.id == groupID {
            session.didAssignActiveGroup(group, to: workspace)
        }
        return true
    }

    public func deleteGroup(id: UUID) {
        saveOrWarn("Could not delete the group. It will be back next time.") { try store.deleteGroup(id: id) }
        groups.removeAll { $0.id == id }
        for session in sessions.values where session.activeGroup?.id == id {
            session.exitGroup()
        }
    }

    public func markWorkspaceActive(_ id: UUID) {
        guard isPersistedWorkspace(id) else { return }
        markActiveContext(workspaceID: id, groupID: appSettings.lastActiveGroupID)
    }

    public func markGroupActive(_ groupID: UUID?) {
        markActiveContext(workspaceID: nil, groupID: groupID)
    }

    func markActiveContext(workspaceID: UUID?, groupID: UUID?) {
        var settings = appSettings
        if let workspaceID, isPersistedWorkspace(workspaceID) {
            if defaultWorkspaceID != workspaceID { defaultWorkspaceID = workspaceID }
            settings.lastActiveWorkspaceID = workspaceID
        }
        guard settings.lastActiveWorkspaceID != appSettings.lastActiveWorkspaceID ||
                groupID != settings.lastActiveGroupID else { return }
        settings.lastActiveGroupID = groupID
        appSettings = settings
        try? store.saveActiveContext(workspaceID: settings.lastActiveWorkspaceID, groupID: groupID)
    }
}
