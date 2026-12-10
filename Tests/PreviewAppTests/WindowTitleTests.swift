import PreviewCore
@testable import PreviewApp
import XCTest

final class WindowTitleTests: XCTestCase {
    @MainActor
    func testDockWindowTitleFollowsWindowContextAndActiveSplitPane() throws {
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Lab", rootPath: "/tmp/Lab")
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator)
        let tabID = UUID()
        session.tabs = [
            TabState(id: tabID, workspaceID: workspace.id, filePath: "/tmp/Notes.md", title: "Custom Title")
        ]
        session.uiState.activeTabID = tabID

        XCTAssertEqual(session.dockWindowTitle, "Lab - Notes.md")

        session.isTemporaryWindow = true
        XCTAssertEqual(session.dockWindowTitle, "Notes.md")

        session.activeGroup = WorkspaceGroup(name: "Reading")
        XCTAssertEqual(session.dockWindowTitle, "Reading - Notes.md")

        session.activeGroup = WorkspaceGroup(name: "Research", workspaceID: workspace.id)
        XCTAssertEqual(session.dockWindowTitle, "Lab - Notes.md")

        session.tabs[0].splitGroupID = UUID()
        XCTAssertEqual(session.dockWindowTitle, "Notes.md")
    }
}
