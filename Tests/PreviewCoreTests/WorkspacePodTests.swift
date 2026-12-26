import Foundation
@testable import PreviewCore
import XCTest

@MainActor
final class WorkspacePodTests: XCTestCase {
    private var base: URL!
    private var root: URL!
    private var books: URL!
    private var pod: WorkspacePod!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("Pods-\(UUID().uuidString)")
        root = base.appendingPathComponent("Notes")
        books = base.appendingPathComponent("Books")
        for folder in [root!, books.appendingPathComponent("Fiction"), books.appendingPathComponent("Folder.epub"),
                       base.appendingPathComponent("Books 2")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for path in ["Books/Fiction/Dune #1 é.pdf", "Books/run.command", "Books 2/Other.pdf", "Private.pdf", "Private.md"] {
            try Data("x".utf8).write(to: base.appendingPathComponent(path))
        }
        try FileManager.default.createSymbolicLink(
            at: books.appendingPathComponent("Alias.pdf"), withDestinationURL: base.appendingPathComponent("Private.pdf")
        )
        for (link, target) in [("Alias.md", "Private.md"), ("Renamed.pdf", "Private.md"), ("Shelf", "Books 2")] {
            try FileManager.default.createSymbolicLink(
                at: books.appendingPathComponent(link), withDestinationURL: base.appendingPathComponent(target)
            )
        }
        pod = WorkspacePod(workspaceID: UUID(), name: "Books", folderPath: books.path)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: base)
    }

    func testPodPathFindsOnlyDocumentsInsideThePod() throws {
        let dune = books.appendingPathComponent("Fiction/Dune #1 é.pdf")
        XCTAssertEqual(pod.path(for: dune), "Books/Fiction/Dune #1 é.pdf")
        for path in ["Books/Fiction/Dune #1 é.pdf", "books/Fiction/Dune #1 e\u{301}.pdf", "Books/Folder.epub"] {
            XCTAssertNotNil(WorkspacePod.file(at: path, in: [pod]), path)
        }
        // A symlink to a book opens as the file in the Pod. Nothing else leads out.
        let alias = books.appendingPathComponent("Alias.pdf")
        try FileManager.default.createSymbolicLink(
            at: books.appendingPathComponent("Broken.pdf"), withDestinationURL: base.appendingPathComponent("Gone.pdf")
        )
        XCTAssertEqual(pod.path(for: alias), "Books/Alias.pdf")
        XCTAssertEqual(WorkspacePod.file(at: "Books/Alias.pdf", in: [pod])?.path, alias.path)
        for path in [
            "Books", "Books/", "Books/Fiction", "Books/Missing.pdf", "Books/Dune #1 é.pdf", "Books/run.command",
            "Books/Alias.md", "Books/Renamed.pdf", "Books/Broken.pdf", "Books/Shelf/Other.pdf", "Books/../Private.pdf", "Books/../Books 2/Other.pdf", "Books 2/Other.pdf",
            "Films/Fiction/Dune #1 é.pdf", ""
        ] {
            XCTAssertNil(WorkspacePod.file(at: path, in: [pod]), path)
        }
        for outside in ["Books 2/Other.pdf", "Private.pdf", "Books/Alias.md", "Books/Renamed.pdf", "Books/Shelf/Other.pdf"] {
            XCTAssertNil(pod.path(for: base.appendingPathComponent(outside)), outside)
        }
    }

    func testNamesAndOverlaps() {
        XCTAssertEqual(WorkspacePod.availableName(for: books, taken: ["Films"]), "Books")
        XCTAssertEqual(WorkspacePod.availableName(for: books, taken: ["BOOKS", "Books 2"]), "Books 3")
        XCTAssertTrue(WorkspacePod.overlap(books, books))
        XCTAssertTrue(WorkspacePod.overlap(books, base))
        XCTAssertTrue(WorkspacePod.overlap(base, books))
        XCTAssertFalse(WorkspacePod.overlap(books, base.appendingPathComponent("Books 2")))
    }

    func testLinksReachAPodOnlyByItsNameAndTheWorkspaceFileWins() throws {
        let note = root.appendingPathComponent("Note.md")
        try "[a](/Books/Fiction/Dune%20%231%20%C3%A9.pdf#page=2) [b](/Books/Missing.pdf)"
            .write(to: note, atomically: true, encoding: .utf8)
        let index = WorkspaceLinkIndex(workspaceID: UUID(), rootURL: root)
        defer { index.stop() }
        index.rebuildSynchronously()
        var resolver = index.resolverSnapshot()
        let target = "/Books/Fiction/Dune%20%231%20%C3%A9.pdf#page=2"
        func resolve(_ link: String, isWikilink: Bool = false) -> URL? {
            if case .resolved(let url, _, _, _) = resolver.resolveLink(rawTarget: link, isWikilink: isWikilink, from: note) {
                return url
            }
            return nil
        }
        XCTAssertNil(resolve(target), "blocked until the folder is a Pod")
        resolver.pods = [pod]
        XCTAssertEqual(resolve(target)?.lastPathComponent.precomposedStringWithCanonicalMapping, "Dune #1 é.pdf")
        XCTAssertEqual(resolver.relativePath(for: books.appendingPathComponent("Fiction/Dune #1 é.pdf")), "Books/Fiction/Dune #1 é.pdf")
        for blocked in ["/Books/../Private.pdf", "/Books/%2E%2E/Private.pdf", "/Books/Alias.md", "/Books/Shelf/Other.pdf", "../Books/Fiction/Dune%20%231%20%C3%A9.pdf",
                        books.appendingPathComponent("Fiction/Dune #1 é.pdf").absoluteString] {
            XCTAssertNil(resolve(blocked), blocked)
        }
        XCTAssertNil(resolve("Dune #1 é", isWikilink: true))

        // Only the link that really is missing gets a placeholder in the graph.
        func missing(_ pods: [WorkspacePod]) -> Int {
            GraphLayoutEngine.buildSnapshot(index: index, pods: pods, filters: GraphFilterOptions(), localCenterURL: nil, savedPositions: [:])
                .nodes.count(where: \.isUnresolved)
        }
        XCTAssertEqual(missing([]), 2)
        XCTAssertEqual(missing([pod]), 1)

        let own = root.appendingPathComponent("Books/Fiction/Dune #1 é.pdf")
        try FileManager.default.createDirectory(at: own.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("own".utf8).write(to: own)
        index.rebuildSynchronously()
        resolver = index.resolverSnapshot()
        resolver.pods = [pod]
        XCTAssertEqual(resolve(target)?.resolvingSymlinksInPath(), own.resolvingSymlinksInPath())
    }

    func testSearchListsPodFilesOnceUnderThePodName() {
        let results = FileSystemService().searchWorkspaceFiles(
            query: "", in: root, additionalURLs: [books.appendingPathComponent("Fiction/Dune #1 é.pdf")], pods: [pod], limit: .max
        )
        XCTAssertEqual(results.filter { $0.kind == .pdf }.map { $0.relativePath.precomposedStringWithCanonicalMapping },
                       ["Books/Fiction/Dune #1 é.pdf"])
    }

    func testPodsSurviveReopenUpgradeFolderMoveAndWorkspaceDeletion() throws {
        let database = base.appendingPathComponent("v20.sqlite")
        let workspace = Workspace(name: "Notes", rootPath: root.path)
        do {
            let store = try WorkspaceStore(databaseURL: database)
            try store.saveWorkspace(workspace)
            try store.db.execute("DROP TABLE workspace_pods;")
            try store.db.execute("DELETE FROM schema_version WHERE version >= 20;")
        }
        let saved = WorkspacePod(workspaceID: workspace.id, name: "Books", folderPath: "/Old/Library/Books")
        let sibling = WorkspacePod(workspaceID: workspace.id, name: "Films", folderPath: "/Old/Library 2/Films")
        do {
            let upgraded = try WorkspaceStore(databaseURL: database)
            XCTAssertEqual(try upgraded.fetchPods(), [])
            try upgraded.savePod(saved)
            try upgraded.savePod(sibling)
            try upgraded.saveWorkspace(workspace)
        }
        let store = try WorkspaceStore(databaseURL: database)
        XCTAssertEqual(try store.fetchPods(), [saved, sibling])
        try store.replaceFolderPathPrefix(URL(fileURLWithPath: "/Old/Library"), with: URL(fileURLWithPath: "/Old/Shelf"))
        XCTAssertEqual(try store.fetchPods().map(\.folderPath), ["/Old/Shelf/Books", "/Old/Library 2/Films"])
        try store.savePod(WorkspacePod(workspaceID: workspace.id, name: "Books", folderPath: "/New"))
        XCTAssertEqual(try store.fetchPods().map(\.folderPath), ["/New", "/Old/Library 2/Films"])
        try store.removePod(sibling)
        XCTAssertEqual(try store.fetchPods().map(\.name), ["Books"])
        try store.deleteWorkspace(id: workspace.id)
        XCTAssertEqual(try store.fetchPods(), [])
    }

    func testWatcherReportsChangesInEveryFolder() async throws {
        for folder in [root!, books!] {
            let changed = expectation(description: folder.lastPathComponent)
            changed.assertForOverFulfill = false
            let watcher = WorkspaceFileWatcher { changed.fulfill() }
            watcher.watch(directoryURLs: [root, books])
            try await Task.sleep(for: .milliseconds(300))
            try Data("new".utf8).write(to: folder.appendingPathComponent("New.md"))
            await fulfillment(of: [changed], timeout: 10)
            watcher.stop()
        }
    }
}
