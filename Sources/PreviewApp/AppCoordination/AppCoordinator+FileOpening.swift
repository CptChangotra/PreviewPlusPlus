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

    /// Handles a file opened from Finder: always opens in its own independent window.
    /// If Preview++ just cold-launched with an untouched countdown window, converts that window directly
    /// so Finder double-click doesn't leave an extra startup window behind.
    public func openFileFromFinder(_ url: URL, now: Date = Date()) {
        openFilesFromFinder([url], now: now)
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
}
