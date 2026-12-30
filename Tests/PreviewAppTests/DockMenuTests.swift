import AppKit
import PreviewCore
@testable import PreviewApp
@testable import PreviewDockTile
import XCTest

final class DockMenuTests: XCTestCase {
    @MainActor
    private func makeCoordinator(_ workspaces: [Workspace]) throws -> AppCoordinator {
        let store = try WorkspaceStore(inMemory: true)
        for workspace in workspaces { try store.saveWorkspace(workspace) }
        let coordinator = AppCoordinator(store: store)
        coordinator.onRequestOpenWindow = { _ in }
        // Not attachCoordinator: it also registers the app's Markdown preview, which stays for every later test.
        PreviewAppDelegate.coordinator = coordinator
        return coordinator
    }

    @MainActor
    private func clickInDockMenu(_ title: String) throws {
        let delegate = PreviewAppDelegate()
        let item = try XCTUnwrap(delegate.applicationDockMenu(.shared)?.item(withTitle: title))
        // The item only holds its target weakly.
        withExtendedLifetime(delegate) {
            XCTAssertTrue(NSApplication.shared.sendAction(item.action!, to: item.target, from: item))
        }
    }

    @MainActor
    private func openWindow(for session: WorkspaceSessionController, in coordinator: AppCoordinator) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: [.titled, .closable],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        coordinator.registerWindow(window, forSession: session)
        return window
    }

    @MainActor
    func testDockMenuListsOnlyChosenWorkspacesInTheirOrder() throws {
        let algebra = Workspace(name: "Algebra"), biology = Workspace(name: "Biology"), chemistry = Workspace(name: "Chemistry")
        let coordinator = try makeCoordinator([algebra, biology, chemistry])
        let delegate = PreviewAppDelegate()
        XCTAssertNil(delegate.applicationDockMenu(.shared), "Nothing is listed until a workspace is chosen")

        coordinator.setShowsInDock(true, workspaceID: chemistry.id)
        coordinator.setShowsInDock(true, workspaceID: algebra.id)
        XCTAssertEqual(delegate.applicationDockMenu(.shared)?.items.map(\.title), ["Algebra", "Chemistry"])

        var renamed = try XCTUnwrap(coordinator.workspaces.first { $0.id == algebra.id })
        renamed.name = "Linear Algebra"
        coordinator.updateWorkspace(renamed)
        coordinator.moveWorkspace(id: chemistry.id, by: -2)
        XCTAssertEqual(delegate.applicationDockMenu(.shared)?.items.map(\.title), ["Chemistry", "Linear Algebra"])

        coordinator.setShowsInDock(false, workspaceID: chemistry.id)
        XCTAssertEqual(delegate.applicationDockMenu(.shared)?.items.map(\.title), ["Linear Algebra"])
    }

    @MainActor
    func testClickingAWorkspaceOpensItInTheOpenWorkspaceWindow() throws {
        let algebra = Workspace(name: "Algebra"), biology = Workspace(name: "Biology")
        let coordinator = try makeCoordinator([algebra, biology])
        coordinator.setShowsInDock(true, workspaceID: biology.id)
        let session = coordinator.session(for: algebra.id)
        let window = openWindow(for: session, in: coordinator)
        defer { window.close() }

        try clickInDockMenu("Biology")
        XCTAssertEqual(session.workspace.id, biology.id)
        XCTAssertTrue(coordinator.focusedSession === session)
    }

    @MainActor
    func testClickingAWorkspaceLeavesASoloWindowAlone() throws {
        let algebra = Workspace(name: "Algebra")
        let coordinator = try makeCoordinator([algebra])
        coordinator.setShowsInDock(true, workspaceID: algebra.id)
        let solo = coordinator.session(for: coordinator.createTemporaryWindowID())
        let window = openWindow(for: solo, in: coordinator)
        defer { window.close() }
        var opened: [UUID] = []
        coordinator.onRequestOpenWindow = { opened.append($0) }

        try clickInDockMenu("Algebra")
        XCTAssertTrue(solo.isTemporaryWindow)
        let id = try XCTUnwrap(opened.first)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(coordinator.session(for: id).workspace.id, algebra.id)
    }

    @MainActor
    func testDeletingAWorkspaceRemovesItFromTheDockMenu() throws {
        let algebra = Workspace(name: "Algebra"), biology = Workspace(name: "Biology")
        let coordinator = try makeCoordinator([algebra, biology])
        coordinator.setShowsInDock(true, workspaceID: algebra.id)
        coordinator.setShowsInDock(true, workspaceID: biology.id)

        coordinator.deleteWorkspace(id: algebra.id)
        XCTAssertEqual(PreviewAppDelegate().applicationDockMenu(.shared)?.items.map(\.title), ["Biology"])
        XCTAssertEqual(try coordinator.store.fetchSettings().dockWorkspaceIDs, [biology.id])
    }

    @MainActor
    func testDockChoiceSurvivesRelaunch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let algebra = Workspace(name: "Algebra"), biology = Workspace(name: "Biology")
        do {
            let store = try WorkspaceStore(databaseURL: url)
            try store.saveWorkspace(algebra)
            try store.saveWorkspace(biology)
            XCTAssertEqual(try store.fetchSettings().dockWorkspaceIDs, [])
            let coordinator = AppCoordinator(store: store)
            coordinator.setShowsInDock(true, workspaceID: algebra.id)
            coordinator.setShowsInDock(true, workspaceID: biology.id)
            coordinator.markWorkspaceActive(biology.id)
        }
        let reopened = AppCoordinator(store: try WorkspaceStore(databaseURL: url))
        XCTAssertEqual(reopened.dockWorkspaces.map(\.name), ["Algebra", "Biology"])
    }

    // MARK: - While the app is closed

    @MainActor
    func testClosedAppMenuMatchesTheOpenAppsMenu() throws {
        XCTAssertEqual(DockTilePlugIn.libraryURL.path, WorkspaceStore.defaultDatabaseURL().path)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("library.sqlite")
        let plugIn = DockTilePlugIn()
        XCTAssertNil(plugIn.makeMenu(libraryURL: url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Looking must not create a library")

        let algebra = Workspace(name: "Algebra"), biology = Workspace(name: "Biology"), chemie = Workspace(name: "Übung 1")
        do {
            let store = try WorkspaceStore(databaseURL: url)
            for workspace in [algebra, biology, chemie] { try store.saveWorkspace(workspace) }
            XCTAssertNil(plugIn.makeMenu(libraryURL: url), "A library from before this setting lists nothing")
            let coordinator = AppCoordinator(store: store)
            coordinator.setShowsInDock(true, workspaceID: algebra.id)
            coordinator.setShowsInDock(true, workspaceID: chemie.id)
            coordinator.moveWorkspace(id: chemie.id, by: -2)
            XCTAssertEqual(coordinator.dockWorkspaces.map(\.name), ["Übung 1", "Algebra"])
        }
        let menu = try XCTUnwrap(plugIn.makeMenu(libraryURL: url))
        XCTAssertEqual(menu.items.map(\.title), ["Übung 1", "Algebra"])
        XCTAssertTrue(menu.items.allSatisfy { $0.target === plugIn && $0.action != nil })
    }

    @MainActor
    func testClosedAppMenuLinkOpensTheWorkspace() throws {
        let algebra = Workspace(name: "Algebra"), biology = Workspace(name: "Biology")
        let coordinator = try makeCoordinator([algebra, biology])
        var opened: [UUID] = []
        coordinator.onRequestOpenWindow = { opened.append($0) }

        coordinator.handleDeepLinkURL(try XCTUnwrap(DockTilePlugIn.link(to: biology.id.uuidString)))
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(coordinator.session(for: try XCTUnwrap(opened.first)).workspace.id, biology.id)
    }
}
