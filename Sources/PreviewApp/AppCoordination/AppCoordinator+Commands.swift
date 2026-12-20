import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

extension AppCoordinator {
    // MARK: - CLI Command Processing

    @discardableResult
    public func processPendingCLICommands() -> Bool {
        let envelopes = cliQueue.dequeueAll()
        guard !envelopes.isEmpty else { return false }
        for envelope in envelopes {
            handleCLICommand(envelope.command)
        }
        onCLICommandHandled?()
        return true
    }

    public func handleCLICommand(_ command: CLICommand) {
        switch command {
        case .showHelp:
            NSApp.activate(ignoringOtherApps: true)

        case .openApp:
            let id = createStartupWindowID()
            bringWindowToFront(id)
            requestOpenWindow(id)

        case .openFiles(let paths):
            let urls = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
            openFilesInIndependentWindowOrFreshStartup(urls)

        case .openWorkspaceByID(let workspaceID, let newWindow):
            openWorkspaceByID(workspaceID, newWindow: newWindow)

        case .openGroupByID(let groupID, let newWindow):
            openGroupByID(groupID, newWindow: newWindow)

        case .openWorkspace(let directoryPath, let temporary):
            let rawDirURL = URL(fileURLWithPath: directoryPath, isDirectory: true).standardizedFileURL
            let dirURL = LocationPermissionPrompter.shared.requestAccessIfNeeded(
                for: rawDirURL,
                isDirectory: true,
                reason: "Opening workspace folder via ppp CLI.",
                forcePrompt: true
            ) ?? rawDirURL
            if temporary {
                openDirectoryInNewIndependentWindow(dirURL)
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
                    name: NamePolicy.available(groupName, existing: names()),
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
            let targetKey = windowKey(for: targetSession)
            bringWindowToFront(targetKey)
            requestOpenWindow(targetKey)

        case .newDocument(let kind, let directoryPath, let fileName):
            let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true).standardizedFileURL
            let targetWS = workspaces.first(where: { $0.rootURL?.standardizedFileURL.path == dirURL.path })
            let targetSession = targetWS.map { session(for: $0.id) } ?? activeSession ?? session(for: defaultWorkspaceID)

            switch kind {
            case .pdf:
                targetSession.presentNewDocumentPanel(.pdf, named: fileName ?? "", in: dirURL)
            case .rtf:
                targetSession.pendingNewDocumentDirectory = dirURL
                targetSession.createNewRTFDocument(named: fileName ?? "Untitled")
            case .markdown:
                do {
                    let created = try fileSystem.createMarkdownNote(named: fileName ?? "Untitled", in: dirURL)
                    targetSession.refreshFileTree()
                    targetSession.openFile(created)
                } catch {
                    targetSession.showStatus("Failed to create note: \(error.localizedDescription)", duration: 6)
                }
            }
            let targetKey = windowKey(for: targetSession)
            bringWindowToFront(targetKey)
            requestOpenWindow(targetKey)
        }
    }
}
