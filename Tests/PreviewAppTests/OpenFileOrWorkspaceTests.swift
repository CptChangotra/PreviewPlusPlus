import AppKit
@testable import PreviewApp
import PreviewCore
import XCTest

/// ⇧⌘O: files open in Solo windows, a folder opens as a workspace.
@MainActor
final class OpenFileOrWorkspaceTests: XCTestCase {
    private var base: URL!
    private var app: AppCoordinator!
    private var opened: [UUID] = []

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("Open-\(UUID().uuidString)").resolvingSymlinksInPath()
        for folder in ["Notes", "Books"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for file in ["a.md", "b.md", "Notes/c.md"] { try Data(file.utf8).write(to: base.appendingPathComponent(file)) }
        app = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        app.onRequestOpenWindow = { [weak self] in self?.opened.append($0) }
    }

    override func tearDown() async throws {
        for session in app.sessions.values { session.activeLinkIndex?.stop() }
        try? FileManager.default.removeItem(at: base)
    }

    private func url(_ name: String) -> URL { base.appendingPathComponent(name) }
    private func names(_ session: WorkspaceSessionController) -> [String] { session.tabs.map(\.title) }

    func testEveryFileGetsItsOwnSoloWindowEvenFromItsWorkspace() throws {
        let workspace = app.createWorkspace(name: "Notes", color: .sage, rootURL: url("Notes"))
        let session = app.session(for: workspace.id)
        app.openFilesOrWorkspaces([url("a.md"), url("b.md"), url("Notes/c.md")], from: session)
        XCTAssertEqual(opened.count, 3)
        let sessions = opened.map { app.session(for: $0) }
        XCTAssertEqual(sessions.map(names), [["a.md"], ["b.md"], ["c.md"]])
        XCTAssertTrue(sessions.allSatisfy(\.isTemporaryWindow))
        XCTAssertTrue(session.tabs.isEmpty)
    }

    func testAnEmptyWindowTakesTheFirstFile() {
        let empty = app.session(for: app.createTemporaryWindowID())
        app.openFilesOrWorkspaces([url("a.md"), url("b.md")], from: empty)
        XCTAssertEqual(names(empty), ["a.md"])
        XCTAssertEqual(opened.map { names(app.session(for: $0)) }, [["b.md"]])
    }

    func testAFolderOpensAsAWorkspaceAndLeavesTheCurrentOneAlone() throws {
        let workspace = app.createWorkspace(name: "Notes", color: .sage, rootURL: url("Notes"))
        let session = app.session(for: workspace.id)
        app.openFilesOrWorkspaces([url("Books")], from: session)
        XCTAssertEqual(session.workspace.rootURL?.path, url("Notes").path)
        XCTAssertEqual(app.session(for: try XCTUnwrap(opened.last)).workspace.rootURL?.path, url("Books").path)
        XCTAssertEqual(app.workspaces.filter { $0.rootURL?.path == url("Books").path }.count, 1)

        app.openFilesOrWorkspaces([url("Books")], from: session)
        XCTAssertEqual(app.workspaces.filter { $0.rootURL?.path == url("Books").path }.count, 1, "the same folder is the same workspace")
    }

    func testAnEmptyWindowBecomesTheWorkspace() {
        let empty = app.session(for: app.createTemporaryWindowID())
        app.openFilesOrWorkspaces([url("Books")], from: empty)
        XCTAssertEqual(empty.workspace.rootURL?.path, url("Books").path)
        XCTAssertFalse(empty.isTemporaryWindow)
        XCTAssertEqual(opened, [])
    }
}
