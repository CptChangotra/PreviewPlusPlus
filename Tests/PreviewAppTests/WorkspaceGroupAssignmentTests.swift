import Foundation
import PreviewCore
@testable import PreviewApp
import XCTest

final class WorkspaceGroupAssignmentTests: XCTestCase {
    @MainActor
    func testAssignmentRetainsOpenGroupTabsAndPersistsWorkspaceOwnership() throws {
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Lectures")
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: coordinator.createTemporaryWindowID())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).md")
        try Data("original".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let group = coordinator.createGroup(name: "Reading", workspaceID: nil, color: .sage, filePaths: [file.path])
        session.switchToGroup(group)
        session.openFile(file)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        session.updateMarkdownText("unsaved", for: tabID)

        XCTAssertTrue(try coordinator.assignGroup(group.id, to: workspace.id))

        XCTAssertTrue(coordinator.independentGroups.isEmpty)
        XCTAssertEqual(coordinator.groups(in: workspace.id).map(\.id), [group.id])
        XCTAssertEqual(try store.fetchGroups().first?.workspaceID, workspace.id)
        XCTAssertEqual(try store.fetchGroups().first?.filePaths, [file.path])
        XCTAssertEqual(try store.fetchGroupTabs(for: group.id).first?.id, tabID)
        XCTAssertEqual(session.workspace.id, workspace.id)
        XCTAssertEqual(session.activeGroup?.workspaceID, workspace.id)
        XCTAssertEqual(session.markdownTexts[tabID], "unsaved")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
}
