@testable import PreviewApp
@testable import PreviewCore
import XCTest

@MainActor
final class MarkdownViewModeCommandTests: XCTestCase {
    func testCycleMarkdownViewModeForwardAndBackward() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("Note.md")
        try Data("# Hello".utf8).write(to: noteURL)

        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "MDModeWS", rootPath: dir.path)
        try store.saveWorkspace(ws)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: ws.id)
        _ = coordinator

        session.openFile(noteURL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        session.setMarkdownViewMode(.edit, for: tabID)

        // Forward (Cmd+Opt+Right): edit -> split -> preview -> edit
        session.cycleMarkdownViewMode(by: 1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .split)
        session.cycleMarkdownViewMode(by: 1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .preview)
        session.cycleMarkdownViewMode(by: 1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .edit)

        // Backward (Cmd+Opt+Left): edit -> preview -> split -> edit
        session.cycleMarkdownViewMode(by: -1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .preview)
        session.cycleMarkdownViewMode(by: -1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .split)
        session.cycleMarkdownViewMode(by: -1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .edit)
    }
}
