import AppKit
import PDFKit
@testable import PreviewApp
import PreviewCore
import PreviewMarkdown
import XCTest

/// Save, Open Recent, Go to Page, Replace and files of code.
@MainActor
final class EverydayCommandsTests: XCTestCase {
    private var root: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!

    override func setUp() async throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Everyday-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = root.resolvingSymlinksInPath()
        coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        session = WorkspaceSessionController(
            workspace: Workspace(name: "Lab", rootPath: root.path), coordinator: coordinator, isTemporaryWindow: true
        )
    }

    override func tearDown() async throws {
        session = nil
        coordinator = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ name: String, _ text: String = "text") throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    @discardableResult
    private func open(_ url: URL) throws -> TabState {
        session.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
        return try XCTUnwrap(session.activeTab)
    }

    // MARK: - Save

    func testSaveWritesAnEditedNoteAndLeavesASavedOneAlone() throws {
        let url = try file("Note.md", "old")
        let tab = try open(url)
        XCTAssertTrue(session.canSaveActiveDocument)
        let before = try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int
        session.saveActiveDocument()
        XCTAssertEqual(session.statusMessage, "Saved")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int, before, "not written again")

        session.updateMarkdownText("new", for: tab.id)
        XCTAssertTrue(session.isDocumentDirty(tab.id))
        session.saveActiveDocument()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "new")
        XCTAssertFalse(session.isDocumentDirty(tab.id))
        XCTAssertEqual(session.statusMessage, "Saved")
    }

    func testSaveDoesNotSaySavedWhenItCouldNotSave() throws {
        let url = try file("Note.md", "old")
        let tab = try open(url)
        session.updateMarkdownText("mine", for: tab.id)
        try Data("theirs".utf8).write(to: url)
        session.saveActiveDocument()
        XCTAssertNotEqual(session.statusMessage, "Saved")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "theirs")
    }

    // MARK: - Code

    func testCodeOpensAndSavesAsText() throws {
        let url = try file("main.py", "print(1)\n")
        let tab = try open(url)
        XCTAssertEqual(tab.kind, .text)
        XCTAssertEqual(session.markdownTexts[tab.id], "print(1)\n")
        session.updateMarkdownText("print(2)\n", for: tab.id)
        XCTAssertTrue(session.saveDocument(tab.id))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "print(2)\n")
    }

    func testCodeDroppedFromAnotherFolderIsCopied() async throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent("Project-\(UUID())").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project) }
        let source = project.appendingPathComponent("main.py")
        try Data("print(1)".utf8).write(to: source)
        session.receiveDroppedFile(source, openInTab: true)
        for _ in 0..<200 where session.activeTab == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "the project keeps its file")
        XCTAssertEqual(session.activeTab?.fileURL, root.appendingPathComponent("main.py"))
    }

    // MARK: - Open Recent

    func testRecentDocumentsAreNewestFirstAndForgetMissingFiles() throws {
        let first = try file("One.md"), second = try file("Two.txt")
        try open(first)
        try open(second)
        try open(first)
        XCTAssertEqual(coordinator.recentDocuments, [first, second])
        session.openFile(root.appendingPathComponent("Movie.mov"), allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(coordinator.recentDocuments.count, 2, "what could not be opened is not listed")

        try FileManager.default.removeItem(at: second)
        session.openRecentDocument(second)
        XCTAssertEqual(coordinator.recentDocuments, [first])
        coordinator.clearRecentDocuments()
        XCTAssertTrue(coordinator.recentDocuments.isEmpty)
    }

    func testRecentFilesWithOneNameShowTheirFolders() {
        let urls = ["/a/Maths/Notes.md", "/a/Physics/Notes.md", "/a/Plan.pdf"].map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(AppCoordinator.recentDocumentTitles(for: urls), ["Notes.md — Maths", "Notes.md — Physics", "Plan.pdf"])
    }

    // MARK: - Go to Page

    func testGoingToAPageByItsNumber() throws {
        let document = PDFDocument()
        for index in 0..<12 { document.insert(PDFPage(), at: index) }
        let url = root.appendingPathComponent("Book.pdf")
        XCTAssertTrue(document.write(to: url))
        try open(url)
        XCTAssertTrue(session.goToPDFPage(named: " 7 "))
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 6)
        for name in ["0", "13", "-1", "", "xx"] { XCTAssertFalse(session.goToPDFPage(named: name), name) }
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 6)
    }

    // MARK: - Replace

    func testReplaceGoesOnToTheNextMatchAndPastItsOwnText() throws {
        let tab = try open(try file("Note.md", "a b a b a"))
        let view = NSTextView()
        view.string = "a b a b a"
        view.allowsUndo = true
        session.markdownController(for: tab.id).textView = view
        session.isFindPresented = true
        session.findQuery = "a"
        session.replacementText = "aa"
        XCTAssertTrue(session.canReplaceInActiveDocument)

        session.replaceMatches(all: false)
        XCTAssertEqual(view.string, "aa b a b a")
        XCTAssertEqual(session.findMatchIndex, 2, "the next match, not the text just put in")
        session.replaceMatches(all: false)
        XCTAssertEqual(view.string, "aa b aa b a")

        session.replacementText = ""
        session.findQuery = "b"
        session.replaceMatches(all: true)
        XCTAssertEqual(view.string, "aa  aa  a")
        XCTAssertEqual(session.statusMessage, "Replaced 2 matches")
    }

    func testReplaceIsOnlyForTextThatCanBeEdited() throws {
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let url = root.appendingPathComponent("Book.pdf")
        XCTAssertTrue(document.write(to: url))
        try open(url)
        XCTAssertFalse(session.canReplaceInActiveDocument)
        session.openReplace()
        XCTAssertFalse(session.isReplacePresented)
    }
}
