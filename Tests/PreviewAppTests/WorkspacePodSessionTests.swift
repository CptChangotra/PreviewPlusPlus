import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewMarkdown
import PreviewPDF
import SwiftUI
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

    func testPodFilesStayLimitedInGroupsSoloWindowsAndOtherWorkspaces() throws {
        let inside = books.appendingPathComponent("Fiction/Index.md")
        try "x".write(to: inside, atomically: true, encoding: .utf8)
        let secret = base.appendingPathComponent("Secret.md")
        try "x".write(to: secret, atomically: true, encoding: .utf8)
        session.setPodFolder(books)

        let other = try addWorkspace(at: "Other")
        let inGroup = WorkspaceSessionController(workspace: workspace, coordinator: coordinator)
        inGroup.switchToGroup(coordinator.createGroup(name: "Reading", workspaceID: workspace.id, color: .ocean))
        let solo = WorkspaceSessionController(workspace: Workspace(name: "Solo", rootPath: nil), coordinator: coordinator)
        for window in [inGroup, solo, coordinator.session(for: other.id)] {
            window.openFile(inside, inNewTab: true, allowOutsideWorkspacePrompt: false)
            let tab = try XCTUnwrap(window.activeTab)
            let count = window.tabs.count
            window.openMarkdownLink(.init(target: "../../Secret.md", isWikilink: false, openInNewTab: true), from: tab)
            XCTAssertEqual(window.tabs.count, count)
            window.openMarkdownLink(.init(target: "Dune.pdf", isWikilink: false, openInNewTab: true), from: tab)
            XCTAssertEqual(window.activeTab?.fileURL.resolvingSymlinksInPath(), book)
        }

        // A file that isn't in any Pod keeps working as before.
        solo.openFile(secret, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let own = try XCTUnwrap(solo.activeTab)
        XCTAssertNil(solo.contentRoot(for: own))
        solo.openMarkdownLink(.init(target: "Notes/Note.md", isWikilink: false, openInNewTab: true), from: own)
        XCTAssertEqual(solo.activeTab?.fileURL.resolvingSymlinksInPath(), note)
    }

    func testAPodNoteOnlyShowsEmbeddedPDFsFromItsPod() throws {
        let inside = books.appendingPathComponent("Fiction/Index.md")
        try "x".write(to: inside, atomically: true, encoding: .utf8)
        try FileManager.default.copyItem(at: book, to: base.appendingPathComponent("Private.pdf"))
        session.setPodFolder(books)
        session.openFile(inside, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        let resolver = MarkdownPDFResolver()
        resolver.configure(base: tab.fileURL.deletingLastPathComponent(), workspace: session.contentRoot(for: tab), revision: 0)
        XCTAssertNil(resolver.resolve(try XCTUnwrap(MarkdownPDFEmbed.parse("![x](../../Private.pdf)").first)))
        let own = resolver.resolve(try XCTUnwrap(MarkdownPDFEmbed.parse("![x](Dune.pdf)").first))
        XCTAssertEqual(own?.resolvingSymlinksInPath(), book)
    }

    func testDroppingAPodFileOnAnotherWorkspaceNeverMovesIt() async throws {
        session.setPodFolder(books)
        let other = coordinator.session(for: try addWorkspace(at: "Other").id)
        for name in ["Page.md", "Page.txt", "Page.png"] {
            let file = books.appendingPathComponent(name)
            try Data("x".utf8).write(to: file)
            other.receiveDroppedFile(file, openInTab: true)
            other.receiveDroppedFile(file)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), name)
        }
    }

    func testCopyWithSourceLinkWorksInANoteKeptBesideTheBook() throws {
        let copy = books.appendingPathComponent("Fiction/Dune - Frank Herbert.pdf")
        try FileManager.default.copyItem(at: book, to: copy)
        let beside = books.appendingPathComponent("Fiction/My notes.md")
        try "x".write(to: beside, atomically: true, encoding: .utf8)
        let papers = base.appendingPathComponent("Papers")
        try FileManager.default.createDirectory(at: papers, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: book, to: papers.appendingPathComponent("Paper.pdf"))
        session.setPodFolder(books)
        session.setPodFolder(papers)

        session.openFile(beside, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        let destination = try XCTUnwrap(session.citationSource(for: copy).destination)
        session.openMarkdownLink(.init(target: destination + "#page=2", isWikilink: false, openInNewTab: true), from: tab)
        XCTAssertEqual(session.activeTab?.fileURL.resolvingSymlinksInPath(), copy)
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 1)

        // Another Pod is still out of reach.
        let count = session.tabs.count
        session.openMarkdownLink(.init(target: "/Papers/Paper.pdf", isWikilink: false, openInNewTab: true), from: tab)
        XCTAssertEqual(session.tabs.count, count)
    }

    func testASymlinkOutOfAPodKeepsItsRowAndOpensWhereItIs() throws {
        let elsewhere = base.appendingPathComponent("Elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let real = elsewhere.appendingPathComponent("Real.md")
        try "[Secret](Secret.md)".write(to: real, atomically: true, encoding: .utf8)
        try "x".write(to: elsewhere.appendingPathComponent("Secret.md"), atomically: true, encoding: .utf8)
        let shortcut = books.appendingPathComponent("Fiction/Shortcut.md")
        try FileManager.default.createSymbolicLink(at: shortcut, withDestinationURL: real)
        session.setPodFolder(books)
        session.setFolderExpanded(true, at: shortcut.deletingLastPathComponent())
        // Saved by an earlier "Add this persistently to workspace".
        session.externalFilePaths = [shortcut.path]
        session.refreshFileTree()
        XCTAssertEqual(session.visibleSidebarRows().filter { $0.id == shortcut.path }.map(\.depth), [2])

        // The prompt to add it to the workspace is for files outside every Pod.
        XCTAssertNotNil(session.pod(listing: shortcut))
        XCTAssertNil(session.pod(listing: real))
        session.receiveDroppedFile(shortcut, openInTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(tab.filePath, shortcut.path)
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: shortcut.path))

        // Links still can't use it to leave the Pod.
        XCTAssertNil(WorkspacePod.file(at: "Books/Fiction/Shortcut.md", in: session.pods))
        XCTAssertEqual(session.contentRoot(for: tab), session.pods.first?.folderURL)
        let count = session.tabs.count
        session.openMarkdownLink(.init(target: "Secret.md", isWikilink: false, openInNewTab: true), from: tab)
        XCTAssertEqual(session.tabs.count, count)
        XCTAssertNil(session.citationSource(for: shortcut).destination)
        let pasteboard = NSPasteboard(name: .init("PodSession-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        session.copyMarkdown("x", from: shortcut, to: pasteboard)
        XCTAssertEqual(session.statusMessage, "Copied without a link. This is a shortcut to a file outside the Pod.")
        session.copyMarkdown("x", from: book, to: pasteboard)
        XCTAssertEqual(session.statusMessage, "Copied as Markdown")

        // Once the real file's folder is a Pod too, its link works.
        session.setPodFolder(elsewhere)
        XCTAssertEqual(session.citationSource(for: shortcut).destination, "/Elsewhere/Real.md")
        XCTAssertEqual(WorkspacePod.file(at: "Elsewhere/Real.md", in: session.pods), real)
        XCTAssertEqual(session.visibleSidebarRows().filter { $0.id == shortcut.path }.map(\.depth), [2])
    }

    func testRightClickingEmptySidebarSpaceOffersAddPod() async throws {
        session.refreshFileTree()
        let size = NSSize(width: 260, height: 600)
        let sidebar = LeftSidebarView(session: session, dropTargetFrames: DropTargetFramesBox()).environment(coordinator)
        let host = NSHostingView(rootView: sidebar.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))

        let point = NSPoint(x: 60, y: 200)
        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let clicked = sequence(first: host.hitTest(host.convert(point, from: nil))) { $0?.superview }.prefix { $0 != nil }
        let menu = clicked.lazy.compactMap { $0?.menu(for: click) }.first
        XCTAssertEqual(menu?.items.contains { $0.title == "Add Pod…" }, true)
    }

    private func addWorkspace(at name: String) throws -> Workspace {
        let folder = base.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let other = Workspace(name: name, rootPath: folder.path)
        coordinator.workspaces.append(other)
        try coordinator.store.saveWorkspace(other)
        return other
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
