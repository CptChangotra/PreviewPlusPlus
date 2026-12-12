import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

extension AppCoordinator {
    // MARK: - Deep Links & ID-Based Opening (Raycast / Tinycast)

    public func handleDeepLinkURL(_ url: URL) {
        guard url.scheme?.lowercased() == "previewplusplus",
              let parsed = parseDeepLink(url) else {
            return
        }
        switch parsed {
        case .workspace(let id, let newWindow):
            openWorkspaceByID(id, newWindow: newWindow)
        case .group(let id, let newWindow):
            openGroupByID(id, newWindow: newWindow)
        }
    }

    private enum DeepLinkTarget {
        case workspace(UUID, newWindow: Bool)
        case group(UUID, newWindow: Bool)
    }

    private func parseDeepLink(_ url: URL) -> DeepLinkTarget? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let action = (components.host ?? "").lowercased()
        let pathTrimmed = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let route = action.isEmpty ? pathTrimmed : action
        let queryItems = components.queryItems ?? []
        let idValue = queryItems.first(where: { $0.name == "id" })?.value
        let newWindowFlag = queryItems.first(where: { $0.name == "newWindow" })?.value
        let newWindow = (newWindowFlag == "1" || newWindowFlag?.lowercased() == "true")

        guard let idString = idValue, let uuid = UUID(uuidString: idString) else {
            return nil
        }
        switch route {
        case "open-workspace", "workspace":
            return .workspace(uuid, newWindow: newWindow)
        case "open-group", "group":
            return .group(uuid, newWindow: newWindow)
        default:
            return nil
        }
    }

    func createSessionForDeepLink(_ url: URL) -> UUID? {
        guard let parsed = parseDeepLink(url) else { return nil }
        switch parsed {
        case .workspace(let id, _):
            guard let ws = resolveWorkspace(id: id) else { return nil }
            let winID = createStartupWindowID(startWorkspaceCountdown: false)
            let target = session(for: winID)
            target.switchWorkspace(to: ws)
            focusedSession = target
            pendingFrontWindowID = winID
            return winID
        case .group(let id, _):
            guard let group = resolveGroup(id: id) else { return nil }
            let winID = createStartupWindowID(startWorkspaceCountdown: false)
            let target = session(for: winID)
            target.switchToGroup(group)
            focusedSession = target
            pendingFrontWindowID = winID
            return winID
        }
    }

    func resolveWorkspace(id: UUID) -> Workspace? {
        if let existing = workspaces.first(where: { $0.id == id }) {
            return existing
        }
        if let reloaded = try? store.fetchWorkspaces() {
            workspaces = reloaded
            return reloaded.first(where: { $0.id == id })
        }
        return nil
    }

    private func resolveGroup(id: UUID) -> WorkspaceGroup? {
        if let existing = groups.first(where: { $0.id == id }) {
            return existing
        }
        if let reloaded = try? store.fetchGroups() {
            groups = reloaded
            return reloaded.first(where: { $0.id == id })
        }
        return nil
    }

    private func firstOpenNonTemporarySession() -> (key: UUID, session: WorkspaceSessionController)? {
        if let focused = focusedSession {
            let key = windowKey(for: focused)
            if openWindowsBySessionID[key]?.window != nil, !focused.isTemporaryWindow {
                return (key, focused)
            }
        }
        for (key, candidate) in sessions where openWindowsBySessionID[key]?.window != nil && !candidate.isTemporaryWindow {
            return (key, candidate)
        }
        return nil
    }

    public func openWorkspaceByID(_ workspaceID: UUID, newWindow: Bool = false) {
        guard let ws = resolveWorkspace(id: workspaceID) else { return }

        if !newWindow {
            // Focus an existing window already showing this workspace if one is open.
            for (key, existing) in sessions where openWindowsBySessionID[key]?.window != nil
                && existing.workspace.id == ws.id
                && !existing.isTemporaryWindow {
                if existing.activeGroup != nil {
                    existing.exitGroup()
                }
                focusedSession = existing
                bringWindowToFront(key)
                return
            }

            if let openHost = firstOpenNonTemporarySession() {
                openHost.session.switchWorkspace(to: ws)
                focusedSession = openHost.session
                bringWindowToFront(openHost.key)
                return
            }
        }

        let winID = createStartupWindowID(startWorkspaceCountdown: false)
        let newSession = session(for: winID)
        newSession.switchWorkspace(to: ws)
        focusedSession = newSession
        bringWindowToFront(winID)
        requestOpenWindow(winID)
    }

    public func openGroupByID(_ groupID: UUID, newWindow: Bool = false) {
        guard let group = resolveGroup(id: groupID) else { return }

        if !newWindow {
            for (key, existing) in sessions where openWindowsBySessionID[key]?.window != nil
                && existing.activeGroup?.id == group.id {
                focusedSession = existing
                bringWindowToFront(key)
                return
            }

            if let openHost = firstOpenNonTemporarySession() {
                openHost.session.switchToGroup(group)
                focusedSession = openHost.session
                bringWindowToFront(openHost.key)
                return
            }
        }

        let winID = createStartupWindowID(startWorkspaceCountdown: false)
        let newSession = session(for: winID)
        newSession.switchToGroup(group)
        focusedSession = newSession
        bringWindowToFront(winID)
        requestOpenWindow(winID)
    }
}
