import PDFKit
@testable import PreviewApp
@testable import PreviewCore
import PreviewPDF
import XCTest

@MainActor
final class WorkspacePodSessionTests: XCTestCase {
    private var base: URL!
    private var root: URL!
    private var books: URL!
    private var book: URL!
    private var note: URL!
    private var workspace: Workspace!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("PodSession-\(UUID().uuidString)").resolvingSymlinksInPath()
        root = base.appendingPathComponent("Notes")
        books = base.appendingPathComponent("Books")
        book = books.appendingPathComponent("Fiction/Dune.pdf")
        note = root.appendingPathComponent("Note.md")
        for folder in [root!, book.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let pdf = PDFDocument()
        for _ in 0..<3 { try PDFDocumentEngine().addPage(style: .blank, in: pdf) }
        XCTAssertTrue(pdf.write(to: book))
        try "[Dune](/Books/Fiction/Dune.pdf#page=2)".write(to: note, atomically: true, encoding: .utf8)
        workspace = Workspace(name: "Notes", rootPath: root.path)
        let store = try WorkspaceStore(inMemory: true)
        try store.saveWorkspace(workspace)
        coordinator = AppCoordinator(store: store)
        session = coordinator.session(for: workspace.id)
        session.activeLinkIndex?.rebuildSynchronously()
    }

    override func tearDown() async throws {
        session.activeLinkIndex?.stop()
        try? FileManager.default.removeItem(at: base)
    }

    /// Follows the note's link and returns the file and page on screen.
    private func followLink() throws -> (URL, Int) {
        session.openFile(note, inNewTab: true)
        let tab = try XCTUnwrap(session.tabs.first { $0.fileURL.lastPathComponent == "Note.md" })
        session.selectTab(tab.id)
        session.openMarkdownLink(.init(target: "/Books/Fiction/Dune.pdf#page=2", isWikilink: false, openInNewTab: true), from: tab)
        let active = try XCTUnwrap(session.activeTab)
        return (active.fileURL.resolvingSymlinksInPath(), active.pdfPageIndex)
    }

    func testLinkOpensOnlyWhileTheFolderIsAPodAndSurvivesAFolderMove() throws {
        XCTAssertEqual(try followLink().0, note)

        session.setPodFolder(books)
        let pod = try XCTUnwrap(session.pods.first)
        var opened = try followLink()
        XCTAssertEqual(opened.0, book)
        XCTAssertEqual(opened.1, 1)
        XCTAssertEqual(session.relativePath(for: book), "Books/Fiction/Dune.pdf")
        let copied = SourceLocation.page(1).markdown("Spice", source: session.citationSource(for: book))
        XCTAssertTrue(copied.contains("/Books/Fiction/Dune.pdf#page=2"), copied)
        XCTAssertFalse(copied.contains(base.path))

        // Moved in Finder: the old link works again once the Pod points at the new place.
        session.closeTab(try XCTUnwrap(session.activeTab).id)
        let moved = base.appendingPathComponent("Library")
        try FileManager.default.moveItem(at: books, to: moved)
        XCTAssertEqual(try followLink().0, note)
        session.setPodFolder(moved, for: pod)
        XCTAssertEqual(session.pods.map(\.name), ["Books"])
        opened = try followLink()
        XCTAssertEqual(opened.0, moved.appendingPathComponent("Fiction/Dune.pdf"))

        session.closeTab(try XCTUnwrap(session.activeTab).id)
        session.removePod(try XCTUnwrap(session.pods.first))
        XCTAssertEqual(try followLink().0, note)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.appendingPathComponent("Fiction/Dune.pdf").path))
    }

    func testCopyWithSourceGivesNoLinkThatWouldOpenAnotherFile() throws {
        session.setPodFolder(books)
        let own = root.appendingPathComponent("Books/Fiction/Dune.pdf")
        try FileManager.default.createDirectory(at: own.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: book, to: own)
        let copied = SourceLocation.page(1).markdown("Spice", source: session.citationSource(for: book))
        XCTAssertFalse(copied.contains("]("), copied)
    }

    func testOverlappingFoldersAreRefused() throws {
        XCTAssertNil(session.podProblem(with: books))
        XCTAssertNotNil(session.podProblem(with: root))
        XCTAssertNotNil(session.podProblem(with: base))
        let inside = root.appendingPathComponent("Sub")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        XCTAssertNotNil(session.podProblem(with: inside))
        let alias = base.appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        XCTAssertNotNil(session.podProblem(with: alias))

        session.setPodFolder(books)
        let pod = try XCTUnwrap(session.pods.first)
        XCTAssertNotNil(session.podProblem(with: books))
        XCTAssertNotNil(session.podProblem(with: book.deletingLastPathComponent()))
        XCTAssertNil(session.podProblem(with: book.deletingLastPathComponent(), replacing: pod))

        // The workspace can't move onto a Pod later either.
        XCTAssertFalse(session.setWorkspaceFolder(base))
        XCTAssertEqual(coordinator.workspaces.first { $0.id == workspace.id }?.rootPath, root.path)
    }

    func testFilesInAPodCanOnlyLinkInsideIt() throws {
        let inside = books.appendingPathComponent("Fiction/Index.md")
        try "x".write(to: inside, atomically: true, encoding: .utf8)
        let secret = base.appendingPathComponent("Secret.md")
        try "x".write(to: secret, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: books.appendingPathComponent("Alias.md"), withDestinationURL: secret)
        session.setPodFolder(books)
        session.openFile(inside, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        for blocked in ["../../Secret.md", secret.path, "../Alias.md", "../../Notes/Note.md", note.path, "/Books/../Notes/Note.md"] {
            session.openMarkdownLink(.init(target: blocked, isWikilink: false, openInNewTab: true), from: tab)
            XCTAssertEqual(session.tabs.count, 1, blocked)
        }
        session.openMarkdownLink(.init(target: "Note", isWikilink: true, openInNewTab: true), from: tab)
        XCTAssertEqual(session.tabs.count, 1)
        session.openMarkdownLink(.init(target: "Dune.pdf", isWikilink: false, openInNewTab: true), from: tab)
        XCTAssertEqual(session.activeTab?.fileURL.resolvingSymlinksInPath(), book)
    }

    func testDroppingAPodFileNeverMovesIt() async throws {
        session.setPodFolder(books)
        for name in ["Page.md", "Page.txt", "Page.rtf", "Page.png", "Page.zip"] {
            let file = books.appendingPathComponent(name)
            try Data("{\\rtf1 x}".utf8).write(to: file)
            session.receiveDroppedFile(file, openInTab: true)
            session.receiveDroppedFile(file)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), name)
        }
        session.receiveDroppedFile(book, openInTab: true)
        XCTAssertEqual(session.activeTab?.fileURL.resolvingSymlinksInPath(), book)
        XCTAssertEqual(session.activeTab?.isForeignFile, false)

        session.switchToGroup(coordinator.createGroup(name: "Reading", workspaceID: workspace.id, color: .ocean))
        let file = books.appendingPathComponent("Page.md")
        session.receiveDroppedFile(file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testRenamingAPodFolderInAnotherWorkspaceUpdatesThePod() throws {
        session.setPodFolder(books)
        XCTAssertTrue(session.searchCurrentWorkspaceFiles(query: "dune").contains { $0.relativePath == "Books/Fiction/Dune.pdf" })
        let revision = session.markdownAssetRevision
        let renamed = try coordinator.renameWorkspaceItem(books, to: "Shelf")
        XCTAssertEqual(session.pods.map(\.name), ["Books"])
        XCTAssertEqual(session.pods.map(\.folderURL.path), [renamed.path])
        XCTAssertGreaterThan(session.markdownAssetRevision, revision)
        XCTAssertEqual(try followLink().0, renamed.appendingPathComponent("Fiction/Dune.pdf"))
        XCTAssertTrue(session.searchCurrentWorkspaceFiles(query: "dune").contains { $0.url.path.contains("/Shelf/") })
    }

    func testPodCanBeRepairedAfterTheWorkspaceFolderIsUnlinked() throws {
        session.setPodFolder(books)
        var unlinked = session.workspace
        unlinked.rootPath = nil
        XCTAssertTrue(coordinator.updateWorkspace(unlinked))
        XCTAssertFalse(session.canAddPod)
        session.setPodFolder(book.deletingLastPathComponent(), for: try XCTUnwrap(session.pods.first))
        XCTAssertEqual(session.pods.map(\.folderURL.lastPathComponent), ["Fiction"])
    }

    func testPodNameAvoidsAWorkspaceFolderWithTheSameName() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("books"), withIntermediateDirectories: true)
        session.setPodFolder(books)
        XCTAssertEqual(session.pods.map(\.name), ["Books 2"])
    }

    func testPodsAreSharedByWindowsKeptOnRelaunchAndHiddenInGroups() throws {
        let second = WorkspaceSessionController(workspace: workspace, coordinator: coordinator)
        coordinator.sessions[UUID()] = second
        session.setPodFolder(books)
        XCTAssertEqual(second.pods, session.pods)
        XCTAssertEqual(AppCoordinator(store: coordinator.store).pods, session.pods)

        let group = coordinator.createGroup(name: "Reading", workspaceID: workspace.id, color: .ocean)
        second.switchToGroup(group)
        XCTAssertEqual(second.pods, [])
        XCTAssertFalse(second.canAddPod)
        second.revealPod(try XCTUnwrap(session.pods.first))
        XCTAssertNil(second.activeGroup)
        XCTAssertEqual(second.pods, session.pods)

        coordinator.deleteWorkspace(id: workspace.id)
        XCTAssertEqual(coordinator.pods, [])
        XCTAssertEqual(try coordinator.store.fetchPods(), [])
    }

    func testAnotherWorkspaceOnTheSameFolderGetsNoAccess() throws {
        session.setPodFolder(books)
        let other = Workspace(name: "Other", rootPath: root.path)
        coordinator.workspaces.append(other)
        try coordinator.store.saveWorkspace(other)
        let otherSession = coordinator.session(for: other.id)
        XCTAssertEqual(otherSession.pods, [])
        XCTAssertEqual(otherSession.activeLinkResolver?.pods, [])
        XCTAssertEqual(session.activeLinkResolver?.pods, session.pods)
    }

    func testTreeShowsPodsAndKeepsAMissingOne() throws {
        let pod = WorkspacePod(workspaceID: workspace.id, name: "Shelf", folderPath: books.path)
        let gone = WorkspacePod(workspaceID: workspace.id, name: "Gone", folderPath: base.appendingPathComponent("Gone").path)
        let service = FileSystemService()
        var result = WorkspaceSessionController.podNodes([pod, gone], fileSystem: service, tagMap: [:], filterTag: nil)
        XCTAssertEqual(result.nodes.map(\.name), ["Gone", "Shelf"])
        XCTAssertEqual(result.nodes.last?.children.map(\.name), ["Fiction"])
        XCTAssertEqual(result.unavailable, [gone.folderURL.path])
        result = WorkspaceSessionController.podNodes([pod, gone], fileSystem: service, tagMap: [:], filterTag: .todo)
        XCTAssertEqual(result.nodes.map(\.name), [])
    }

    func testPodFolderCannotBeTrashedOrReceiveDrops() async throws {
        session.setPodFolder(books)
        session.trashSidebarItems([books])
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.path))
        let dropped = await session.receiveDirectoryDrop(note, into: books)
        XCTAssertNil(dropped)
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: books.appendingPathComponent("Note.md").path))
    }
}
