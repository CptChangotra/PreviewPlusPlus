import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

extension AppCoordinator {
    public func openInNewIndependentWindow(_ url: URL, from sourceSession: WorkspaceSessionController? = nil) {
        let standardized = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory), isDirectory.boolValue {
            openDirectoryInNewIndependentWindow(standardized)
            return
        }
        guard DocumentKind.detect(for: standardized) != .unsupported else {
            sourceSession?.showStatus("Unsupported file type: \(standardized.lastPathComponent)")
            return
        }
        let id = createTemporaryWindowID()
        let independentSession = session(for: id)
        independentSession.openFile(standardized, inNewTab: false, allowOutsideWorkspacePrompt: false)
        focusedSession = independentSession
        pendingFrontWindowID = id
        requestOpenWindow(id)
    }

    public func openDirectoryInNewIndependentWindow(_ directoryURL: URL) {
        let dirURL = directoryURL.standardizedFileURL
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
        focusedSession = tempSession
        pendingFrontWindowID = id
        requestOpenWindow(id)
    }

    public func openGroupInNewIndependentWindow(_ group: WorkspaceGroup) {
        let id = createTemporaryWindowID()
        let independentSession = session(for: id)
        independentSession.switchToGroup(group, isTemporary: true)
        focusedSession = independentSession
        pendingFrontWindowID = id
        requestOpenWindow(id)
    }

    /// Handles files opened externally (Finder Open With or `ppp <files>`), reusing an untouched startup
    /// countdown window when fresh, or opening all files together in one clean independent window.
    public func openFilesFromFinder(_ urls: [URL], now: Date = Date()) {
        let freshURLs: [URL] = urls.compactMap { raw in
            let standardized = raw.standardizedFileURL
            guard standardized.isFileURL else { return nil }
            if let last = recentFinderOpenTimestamps[standardized.path],
               now.timeIntervalSince(last) < 0.5 {
                return nil
            }
            recentFinderOpenTimestamps[standardized.path] = now
            return standardized
        }
        openFilesInIndependentWindowOrFreshStartup(freshURLs, now: now)
    }

    func openFilesInIndependentWindowOrFreshStartup(_ urls: [URL], now: Date = Date()) {
        let validURLs = urls.map(\.standardizedFileURL).filter(\.isFileURL)
        guard !validURLs.isEmpty else { return }

        let candidates = candidateWorkspaces(for: validURLs)
        if !candidates.isEmpty {
            let startupID = initialLaunchWindowID.flatMap { id -> UUID? in
                guard let session = sessions[id], session.tabs.isEmpty, session.isWorkspaceAutoOpenActive else { return nil }
                return id
            }
            let id = startupID ?? createStartupWindowID(startWorkspaceCountdown: false)
            let promptSession = session(for: id)
            promptSession.promptForWorkspace(candidates, opening: validURLs)
            focusedSession = promptSession
            pendingFrontWindowID = id
            requestOpenWindow(id)
            return
        }

        if let startupID = initialLaunchWindowID,
           openWindowsBySessionID[startupID]?.window != nil,
           let startupSession = sessions[startupID],
           startupSession.tabs.isEmpty,
           !isPersistedWorkspace(startupSession.workspace.id),
           now.timeIntervalSince(startupSession.createdAt) < 6.0 {
            startupSession.becomeIndependentWindow()
            for (idx, fileURL) in validURLs.enumerated() {
                startupSession.openFile(fileURL, inNewTab: idx > 0, allowOutsideWorkspacePrompt: false)
            }
            focusedSession = startupSession
            bringWindowToFront(startupID)
            return
        }

        openFilesIndependently(validURLs)
    }

    func candidateWorkspaces(for urls: [URL]) -> [Workspace] {
        guard !urls.isEmpty else { return [] }
        return workspaces.filter { workspace in
            let external = Set((try? store.fetchExternalFilePaths(for: workspace.id)) ?? [])
            return urls.allSatisfy { url in
                if external.contains(url.standardizedFileURL.path) { return true }
                if pods.contains(where: { $0.workspaceID == workspace.id && $0.contains(url) }) { return true }
                guard let root = workspace.rootURL else { return false }
                return WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: root)
            }
        }
    }

    func openFilesWithWorkspaceChoice(_ urls: [URL], from session: WorkspaceSessionController) -> Bool {
        guard !candidateWorkspaces(for: urls).isEmpty,
              session.isTemporaryWindow || !candidateWorkspaces(for: urls).contains(where: { $0.id == session.workspace.id })
        else { return false }
        openFilesInIndependentWindowOrFreshStartup(urls)
        return true
    }

    /// Leaves the active workspace and opens a single file in a new independent window.
    public func openFileIndependently(_ url: URL) {
        openFilesIndependently([url])
    }

    /// Leaves the active workspace and opens one or more files in a single new independent window.
    public func openFilesIndependently(_ urls: [URL]) {
        let validURLs = urls.map(\.standardizedFileURL).filter(\.isFileURL)
        guard !validURLs.isEmpty else { return }
        let id = createTemporaryWindowID()
        let independentSession = session(for: id)
        for (idx, fileURL) in validURLs.enumerated() {
            independentSession.openFile(fileURL, inNewTab: idx > 0, allowOutsideWorkspacePrompt: false)
        }
        focusedSession = independentSession
        pendingFrontWindowID = id
        requestOpenWindow(id)
    }

    /// One panel for both: files open in Solo windows, a folder opens as a workspace.
    func openFileOrWorkspacePanel(from session: WorkspaceSessionController?) {
        session?.cancelWorkspaceAutoOpen()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Open"
        panel.message = "Files open in Solo windows. A folder opens as a workspace."
        panel.allowedContentTypes = WorkspaceSessionController.openableTypes + [.folder]
        panel.directoryURL = session?.workspace.rootURL
        if panel.runModal() == .OK { openFilesOrWorkspaces(panel.urls, from: session) }
    }

    func openFilesOrWorkspaces(_ urls: [URL], from session: WorkspaceSessionController?) {
        // An empty window is used first, so that it isn't left behind.
        var empty = session.flatMap { $0.tabs.isEmpty && !isPersistedWorkspace($0.workspace.id) && $0.workspace.rootURL == nil ? $0 : nil }
        for url in urls.map(\.standardizedFileURL) where url.isFileURL {
            // A book can be a folder on disk.
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true && DocumentKind.detect(for: url) == .unsupported
            defer { empty = nil }
            if isFolder {
                openWorkspace(at: url, in: empty)
            } else if let empty {
                empty.becomeIndependentWindow()
                empty.openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
            } else {
                openInNewIndependentWindow(url, from: session)
            }
        }
    }

    /// Never changes which folder an existing workspace belongs to.
    private func openWorkspace(at folder: URL, in empty: WorkspaceSessionController?) {
        let known = workspaces.first { $0.rootURL?.standardizedFileURL.path == folder.path }
        let isOpen = known.map { known in
            sessions.contains { openWindowsBySessionID[$0.key]?.window != nil && $0.value.workspace.id == known.id && !$0.value.isTemporaryWindow }
        } ?? false
        if let empty, !isOpen {
            empty.setWorkspaceFolder(folder)
            return
        }
        let granted = LocationPermissionPrompter.shared.requestAccessIfNeeded(
            for: folder, isDirectory: true, reason: "Opening workspace folder.", forcePrompt: true
        ) ?? folder
        LocationPermissionPrompter.shared.saveBookmark(for: granted)
        let workspace = known ?? createWorkspace(name: granted.lastPathComponent, color: .sage, rootURL: granted)
        openWorkspaceByID(workspace.id, newWindow: !isOpen)
    }
}
