import PreviewCore
import XCTest

@testable import PreviewApp

@MainActor
final class NameUniquenessTests: XCTestCase {
    private func makeCoordinator() throws -> AppCoordinator {
        AppCoordinator(store: try WorkspaceStore(inMemory: true))
    }

    func testWorkspacesAndGroupsShareOneNamespace() throws {
        let coordinator = try makeCoordinator()
        let workspace = coordinator.createWorkspace(name: "Thesis", color: .sage, rootURL: nil)
        let group = coordinator.createGroup(name: "thesis", workspaceID: workspace.id, color: .ocean)
        let again = coordinator.createWorkspace(name: "Thesis", color: .sage, rootURL: nil)

        XCTAssertEqual(group.name, "thesis 2")
        XCTAssertEqual(again.name, "Thesis 3")
        XCTAssertEqual(coordinator.nameProblem("THESIS"), .taken)
        XCTAssertNil(coordinator.nameProblem("THESIS", excluding: workspace.id))
        XCTAssertEqual(coordinator.createGroup(name: "Solo", workspaceID: nil, color: .ocean).name, "Solo 2")
    }

    func testRenamingOntoATakenNameIsNumberedButRecoloringKeepsTheName() throws {
        let coordinator = try makeCoordinator()
        _ = coordinator.createWorkspace(name: "Thesis", color: .sage, rootURL: nil)
        var other = coordinator.createWorkspace(name: "Reading", color: .sage, rootURL: nil)
        other.name = "thesis"
        coordinator.updateWorkspace(other)
        XCTAssertEqual(coordinator.workspaces.first { $0.id == other.id }?.name, "thesis 2")

        // A duplicate saved before this rule existed is left alone.
        let old = WorkspaceGroup(name: "Thesis")
        try coordinator.store.saveGroup(old)
        coordinator.groups.append(old)
        var recolored = old
        recolored.color = .rose
        coordinator.updateGroup(recolored)
        XCTAssertEqual(coordinator.groups.first { $0.id == old.id }?.name, "Thesis")
    }
}
