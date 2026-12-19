import Foundation
@testable import PreviewApp
import PreviewCore
import XCTest

final class WorkspaceContentSearchTests: XCTestCase {
    func testProgressiveMatchesUseLiveTextAndRespectFileType() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let note = root.appendingPathComponent("Needle.md")
        let pdf = root.appendingPathComponent("Needle.pdf")
        try Data("needle on disk".utf8).write(to: note)
        let text = "😀\r\nMy needle\nNeedle again"
        var batches: [[WorkspaceContentMatch]] = []
        let matches = try WorkspaceContentSearch.search(
            "needle", options: .init(), root: root, additionalFiles: [note, pdf],
            openMarkdown: [note: text], kind: .markdown
        ) { batches.append($0) }
        XCTAssertEqual(batches.flatMap { $0 }.map(\.id), matches.map(\.id))
        XCTAssertGreaterThanOrEqual(batches.count, 2)
        XCTAssertEqual(matches.map(\.line), [nil, 2, 3])
        XCTAssertTrue(matches.allSatisfy { $0.file.url == note })
        let match = try XCTUnwrap(matches.first { $0.line == 2 })
        guard case .markdown(let range) = match.location else { return XCTFail("Missing text range") }
        XCTAssertEqual((text as NSString).substring(with: range), "needle")
        XCTAssertTrue(match.markdown(root: root).contains("#line=2"))
    }

    @MainActor
    func testUntitledMatchSelectsExistingTabWithoutCreatingFile() throws {
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(workspace: Workspace(name: "Read"), coordinator: coordinator, isTemporaryWindow: true)
        let note = session.openUntitledMarkdownTab(title: "Draft.md", initialText: "unique phrase")
        _ = session.openUntitledMarkdownTab()
        let (root, files, buffers) = session.workspaceContentSearchScope()
        let matches = try WorkspaceContentSearch.search(
            "unique phrase", options: .init(), root: root, additionalFiles: files, openMarkdown: buffers,
            untitledTitles: [note.fileURL: note.title]
        )
        let match = try XCTUnwrap(matches.first)
        XCTAssertEqual(match.file.relativePath, "Draft.md")
        XCTAssertFalse(match.canCopy)
        session.openWorkspaceContentMatch(match, query: "unique phrase")
        XCTAssertEqual(session.activeTab?.id, note.id)
        XCTAssertEqual(session.tabs.count, 2)
        XCTAssertTrue(session.tabs.allSatisfy(\.isUntitled))
    }

    func testMatchBudgetAndInvalidPattern() throws {
        let note = URL(fileURLWithPath: "/sample.md")
        let hits = try WorkspaceContentSearch.search(
            "hit", options: .init(), root: nil, additionalFiles: [note],
            openMarkdown: [note: String(repeating: "hit\n", count: 10_000)]
        )
        XCTAssertEqual(hits.count, WorkspaceContentSearch.limit)
        var options = DocumentFindOptions()
        options.regularExpression = true
        XCTAssertThrowsError(try WorkspaceContentSearch.search(
            "[", options: options, root: nil, additionalFiles: [], openMarkdown: [:]
        ))
    }

    func testCancellingAfterFirstBatchStopsSearch() async throws {
        let task = Task.detached {
            let note = URL(fileURLWithPath: "/match.md")
            return try WorkspaceContentSearch.search(
                "match", options: .init(), root: nil, additionalFiles: [note], openMarkdown: [note: "match"]
            ) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled search should not return stale matches")
        } catch is CancellationError {}
    }
}
