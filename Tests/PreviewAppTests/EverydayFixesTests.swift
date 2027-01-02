import AppKit
import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
@testable import PreviewApp
import XCTest

/// Small things that lost work or did something other than what the app said.
@MainActor
final class EverydayFixesTests: XCTestCase {
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var folder: URL!

    override func setUp() async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("everyday-\(UUID().uuidString)", isDirectory: true)
        folder = base.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        coordinator = AppCoordinator(store: try WorkspaceStore(databaseURL: base.appendingPathComponent("library.sqlite")))
        session = coordinator.session(for: coordinator.createWorkspace(name: "Notes", color: .sage, rootURL: folder).id)
    }

    override func tearDown() async throws {
        while session.undoLastFileOperation() {} // Leaves nothing in the real Trash.
        session = nil
        coordinator = nil
        try FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    private func note(_ name: String, _ text: String = "text") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func pdf(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name), document = PDFDocument()
        try coordinator.pdfEngine.addPage(style: .blank, in: document)
        try coordinator.pdfEngine.save(document, to: url)
        return url
    }

    private func open(_ url: URL) throws -> UUID {
        session.openFile(url, inNewTab: true)
        return try XCTUnwrap(session.activeTab?.id)
    }

    // MARK: - Text still being typed in a text box

    private func typeInTextBox(of url: URL) throws {
        _ = try open(url)
        session.startFreeTextBox(at: CGPoint(x: 60, y: 120), onPageAt: 0)
        session.updateActiveFreeText(text: "Typed")
    }

    private func savedText(in url: URL) -> [String?]? {
        PDFDocument(url: url)?.page(at: 0)?.annotations.map(\.contents)
    }

    func testOpeningAnotherFileKeepsTextBeingTyped() throws {
        let url = try pdf("Slides.pdf")
        try typeInTextBox(of: url)
        session.openFile(try note("A.md"))
        XCTAssertEqual(session.activeTab?.title, "A.md")
        XCTAssertTrue(session.flushAutosaves())
        XCTAssertEqual(savedText(in: url), ["Typed"])
    }

    func testACleanTabIsStillReused() throws {
        _ = try open(try pdf("Slides.pdf"))
        session.openFile(try note("A.md"))
        XCTAssertEqual(session.tabs.map(\.title), ["A.md"])
    }

    func testQuittingKeepsTextBeingTyped() throws {
        let url = try pdf("Slides.pdf")
        try typeInTextBox(of: url)
        XCTAssertTrue(coordinator.confirmQuit())
        XCTAssertEqual(savedText(in: url), ["Typed"])
    }

    func testClosingTheWindowKeepsTextBeingTyped() throws {
        let url = try pdf("Slides.pdf")
        try typeInTextBox(of: url)
        let window = WorkspaceWindow(contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.session = session
        XCTAssertTrue(window.windowShouldClose(window))
        XCTAssertEqual(savedText(in: url), ["Typed"])
    }

    func testMovingAPDFToTheTrashKeepsTextBeingTyped() throws {
        let url = try pdf("Slides.pdf")
        try typeInTextBox(of: url)
        session.trashSidebarItems([url])
        XCTAssertTrue(session.tabs.isEmpty)
        XCTAssertTrue(session.undoLastFileOperation())
        XCTAssertEqual(savedText(in: url), ["Typed"])
    }

    func testAnEmptyTextBoxLeavesNothingBehind() throws {
        let url = try pdf("Slides.pdf")
        let id = try open(url)
        session.startFreeTextBox(at: CGPoint(x: 60, y: 120), onPageAt: 0)
        session.closeTab(id)
        XCTAssertEqual(savedText(in: url), [])
    }

    // MARK: - Saving

    func testSavingKeepsTagsAndCreationDate() async throws {
        let created = Date(timeIntervalSince1970: 1_600_000_000)
        for name in ["A.md", "B.txt", "C.json", "D.rtf"] {
            let url = name == "D.rtf" ? folder.appendingPathComponent(name) : try note(name, "{}")
            if name == "D.rtf" { try RTFDocument.emptyData().write(to: url) }
            try (url as NSURL).setResourceValue(["Thesis"], forKey: .tagNamesKey)
            try FileManager.default.setAttributes(
                [.creationDate: created, .modificationDate: created, .posixPermissions: 0o600], ofItemAtPath: url.path
            )
            let id = try open(url)
            await session.rtfLoadTasks[id]?.value
            if let document = session.rtfDocuments[id] {
                document.storage.append(NSAttributedString(string: "new"))
                session.didEditRTF(document, for: id)
            } else {
                session.updateMarkdownText("new", for: id)
            }
            XCTAssertTrue(session.saveDocument(id), name)

            let saved = URL(fileURLWithPath: url.path)
            XCTAssertEqual(try saved.resourceValues(forKeys: [.tagNamesKey]).tagNames, ["Thesis"], name)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.creationDate] as? Date, created, name)
            XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600, name)
            XCTAssertGreaterThan(try XCTUnwrap(attributes[.modificationDate] as? Date), created, name)
            XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("new"), name)
            XCTAssertNil(session.documentSaveErrors[id])
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["A.md", "B.txt", "C.json", "D.rtf"])
    }

    // MARK: - Undoing a move to the Trash

    func testUndoBringsBackAFileTrashedAfterAnEdit() throws {
        let id = try open(try note("A.md", "one")), other = try note("B.md"), third = try note("C.md")
        session.updateMarkdownText("one two", for: id)
        session.trashSidebarItems([other])
        session.trashSidebarItems([third])

        session.undoActiveDocument()
        XCTAssertTrue(FileManager.default.fileExists(atPath: third.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
        session.undoActiveDocument()
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        XCTAssertEqual(session.markdownTexts[id], "one two")

        session.undoActiveDocument()
        XCTAssertEqual(session.markdownTexts[id], "one")
    }

    func testUndoStartsWithAnEditMadeAfterTrashing() throws {
        let id = try open(try note("A.md", "one")), other = try note("B.md")
        session.trashSidebarItems([other])
        session.updateMarkdownText("one two", for: id)
        session.undoActiveDocument()
        XCTAssertEqual(session.markdownTexts[id], "one")
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
        session.undoActiveDocument()
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    func testUndoBringsBackAFileWhileReading() throws {
        let id = try open(try note("A.md")), other = try note("B.md")
        session.setMarkdownViewMode(.readOnly, for: id)
        XCTAssertFalse(session.canUndoActiveDocument)
        session.trashSidebarItems([other])
        XCTAssertTrue(session.canUndoActiveDocument)
        session.undoActiveDocument()
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    // MARK: - Links to new files

    private func indexedNames() async throws -> Set<String> {
        let index = try XCTUnwrap(session.activeLinkIndex)
        await index.waitUntilIndexed()
        return Set(index.entriesByPath.values.map(\.fileName))
    }

    func testLinksFindDuplicatedAndRestoredNotes() async throws {
        let url = try note("A.md"), inFolder = try note("Week 1/Lecture.md")
        session.activeLinkIndex?.rebuildSynchronously()

        let copies = session.duplicateSidebarItems([url, inFolder.deletingLastPathComponent()])
        XCTAssertEqual(copies.count, 2)
        var names = try await indexedNames()
        XCTAssertTrue(names.contains("A copy.md"))
        let copiedLecture = copies[1].appendingPathComponent("Lecture.md").path
        XCTAssertNotNil(session.activeLinkIndex?.entriesByPath[copiedLecture])

        session.trashSidebarItems([url])
        session.trashSidebarItems([copies[1]])
        names = try await indexedNames()
        XCTAssertFalse(names.contains("A.md"))
        XCTAssertNil(session.activeLinkIndex?.entriesByPath[copiedLecture])

        XCTAssertTrue(session.undoLastFileOperation())
        XCTAssertTrue(session.undoLastFileOperation())
        names = try await indexedNames()
        XCTAssertTrue(names.contains("A.md"))
        XCTAssertNotNil(session.activeLinkIndex?.entriesByPath[copiedLecture])
    }

    // MARK: - Renaming

    func testRenamingKeepsTheExtension() throws {
        func rename(_ old: String, to new: String) throws -> String {
            let renamed = try session.renameSidebarItem(at: try note(old), to: new).get()
            defer { try? FileManager.default.removeItem(at: renamed) }
            return renamed.lastPathComponent
        }
        XCTAssertEqual(try rename("A.md", to: "Summary"), "Summary.md")
        XCTAssertEqual(try rename("A.md", to: "Notes v1.2"), "Notes v1.2.md")
        XCTAssertEqual(try rename("A.md", to: "Dr. Smith"), "Dr. Smith.md")
        XCTAssertEqual(try rename("A.md", to: "Summary.md"), "Summary.md")
        XCTAssertEqual(try rename("A.md", to: "Summary.txt"), "Summary.txt")
        XCTAssertEqual(try rename("A.txt", to: "data.csv"), "data.csv")
        XCTAssertEqual(try rename("LICENSE", to: "COPYING"), "COPYING")
        XCTAssertThrowsError(try session.renameSidebarItem(at: try note("A.md"), to: "").get())

        let week = try note("Week 1.5/A.md").deletingLastPathComponent()
        XCTAssertEqual(try session.renameSidebarItem(at: week, to: "Week 2").get().lastPathComponent, "Week 2")
    }

    // MARK: - Tabs

    func testReopenedTabsStayPinned() throws {
        for name in ["A.md", "B.md", "C.md"] { _ = try open(try note(name)) }
        let first = session.tabs[0].id, second = session.tabs[1].id
        session.togglePinTab(first)
        session.togglePinTab(second)
        session.closeTab(second)
        XCTAssertTrue(coordinator.restoreLastClosed(preferringSession: session))
        XCTAssertEqual(session.tabs.map(\.title), ["A.md", "B.md", "C.md"])
        XCTAssertEqual(session.tabs.map(\.isPinned), [true, true, false])

        // With fewer pinned tabs than before, an ordinary one must not land among them.
        session.closeTab(session.tabs[2].id)
        XCTAssertTrue(coordinator.restoreLastClosed(preferringSession: session))
        XCTAssertEqual(session.tabs.map(\.isPinned), [true, true, false])
    }

    func testAReopenedWindowKeepsPinnedTabs() throws {
        for name in ["A.md", "B.md"] { _ = try open(try note(name)) }
        session.togglePinTab(session.tabs[1].id)
        let snapshot = try XCTUnwrap(coordinator.makeClosedSessionSnapshot(for: session, sessionID: UUID()))
        let decoded = try JSONDecoder().decode(ClosedSessionSnapshot.self, from: JSONEncoder().encode(snapshot))
        session.restoreClosedSessionTabs(decoded.tabs, activeIndex: 0)
        XCTAssertEqual(session.tabs.map(\.title), ["B.md", "A.md"])
        XCTAssertEqual(session.tabs.map(\.isPinned), [true, false])

        session.closeAllTabs()
        _ = try open(folder.appendingPathComponent("A.md"))
        session.restoreMissingClosedTabs(decoded.tabs, activeIndex: nil)
        XCTAssertEqual(session.tabs.map(\.title), ["B.md", "A.md"])
    }

    func testHistoryFromOlderVersionsStillOpens() throws {
        let old = #"{"filePath":"/a.md","title":"a.md","kind":"markdown"}"#
        XCTAssertFalse(try JSONDecoder().decode(ClosedTabSnapshot.self, from: Data(old.utf8)).isPinned)
    }

    /// Every tab whose PDF is loaded at some point, however briefly.
    @MainActor private final class LoadedPDFs {
        var tabIDs: Set<UUID> = []

        func watch(_ session: WorkspaceSessionController) {
            withObservationTracking { _ = session.pdfDocuments } onChange: { [weak self, weak session] in
                MainActor.assumeIsolated {
                    guard let self, let session else { return }
                    self.tabIDs.formUnion(session.pdfDocuments.keys)
                    self.watch(session)
                }
            }
        }
    }

    func testClosingAllTabsOpensNoneOfThem() throws {
        for number in 1...5 { _ = try open(try pdf("\(number).pdf")) }
        let order = session.tabs.map(\.title)
        session.selectTab(session.tabs[1].id)
        let active = try XCTUnwrap(session.activeTab?.id)
        for tab in session.tabs where tab.id != active { session.unloadCachedResources(for: tab.id) }

        let loaded = LoadedPDFs()
        loaded.watch(session)
        session.closeAllTabs()
        XCTAssertTrue(session.tabs.isEmpty)
        XCTAssertEqual(loaded.tabIDs, [active])

        for _ in order { XCTAssertTrue(coordinator.restoreLastClosed(preferringSession: session)) }
        XCTAssertEqual(session.tabs.map(\.title), order)
    }

    // MARK: - Pinned tabs, and files that change or go

    func testAPinnedTabJoinsASplitUnpinned() throws {
        session.availableCanvasWidth = 2400
        let first = try open(try note("A.md")), second = try open(try note("B.md"))
        session.togglePinTab(second)
        session.selectTab(first)
        session.splitFocusedPane(withTabID: second)
        XCTAssertEqual(session.tabs.map(\.title), ["A.md", "B.md"])
        XCTAssertEqual(session.tabs.map(\.isPinned), [false, false])
        XCTAssertEqual(session.panes.count, 2)

        let third = try open(try note("C.md"))
        session.togglePinTab(third)
        session.selectTab(first)
        session.swapSplitPaneTab(atPaneIndex: 1, withTabID: third)
        XCTAssertFalse(session.tabs.contains(where: \.isPinned))
        XCTAssertEqual(session.panes.compactMap(\.tabID), [first, third])
    }

    func testOpeningAFileLeavesAPinnedTabAlone() throws {
        let pinned = try open(try note("A.md"))
        session.togglePinTab(pinned)
        session.openFile(try note("B.md"))
        XCTAssertEqual(session.tabs.map(\.title), ["A.md", "B.md"])
        XCTAssertEqual(session.tabs.map(\.isPinned), [true, false])
        XCTAssertEqual(session.activeTab?.title, "B.md")
    }

    func testALinkInAPinnedTabLeavesItAlone() throws {
        let pinned = try open(try note("A.md"))
        session.togglePinTab(pinned)
        _ = try note("B.md")
        let tab = try XCTUnwrap(session.activeTab)
        session.openMarkdownLink(MarkdownRenderedLinkClick(target: "B.md", isWikilink: false, openInNewTab: false), from: tab)
        XCTAssertEqual(session.tabs.map(\.title), ["A.md", "B.md"])
        XCTAssertEqual(session.tabs.first?.id, pinned)
        XCTAssertEqual(session.activeTab?.title, "B.md")
    }

    func testAnOutsideChangeKeepsTextBeingTyped() throws {
        let url = try pdf("Slides.pdf")
        try typeInTextBox(of: url)
        let id = try XCTUnwrap(session.activeTab?.id)
        let other = try XCTUnwrap(PDFDocument(url: url))
        try coordinator.pdfEngine.addPage(style: .blank, in: other)
        try coordinator.pdfEngine.save(other, to: url)
        session.checkForExternalDocumentChange(id)
        XCTAssertEqual(session.pdfDocuments[id]?.page(at: 0)?.annotations.map(\.contents), ["Typed"])
        XCTAssertTrue(session.documentConflicts.contains(id))
    }

    func testTabsOfATrashedFolderComeBackInOrder() throws {
        for name in ["Old/a.md", "Old/b.md", "x.md", "Old/c.md", "y.md"] { _ = try open(try note(name)) }
        session.trashSidebarItems([folder.appendingPathComponent("Old")])
        XCTAssertEqual(session.tabs.map(\.title), ["x.md", "y.md"])
        XCTAssertTrue(session.undoLastFileOperation())
        XCTAssertEqual(session.tabs.map(\.title), ["a.md", "b.md", "x.md", "c.md", "y.md"])
    }

    func testACopyOfABookFolderIsStillABook() throws {
        for name in ["Book.epub", "v1.2 notes"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let copies = try ["Book.epub", "v1.2 notes"].map {
            try FileOperationsService().duplicateItem(at: folder.appendingPathComponent($0)).get().lastPathComponent
        }
        XCTAssertEqual(copies, ["Book copy.epub", "v1.2 notes copy"])
    }

    func testClickingAMissingNoteWithADotInItsNameCreatesIt() throws {
        let tab = try open(try note("a.md", "[[Release 2.0]] [[script.js]]"))
        session.activeLinkIndex?.rebuildSynchronously()
        let source = try XCTUnwrap(session.tabs.first { $0.id == tab })
        for name in ["script.js", "Release 2.0"] {
            session.openMarkdownLink(MarkdownRenderedLinkClick(target: name, isWikilink: true, openInNewTab: false), from: source)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["Release 2.0.md", "a.md"])
    }

    // MARK: - Deleting a bookmarked page

    func testABookmarkOfADeletedPageIsNotSavedButUndoBringsItBack() throws {
        let url = try pdf("bookmarks.pdf")
        let tab = try open(url)
        let document = try XCTUnwrap(session.pdfDocuments[tab])
        session.addStyledPage(.ruled)
        let page = try XCTUnwrap(document.page(at: 1))
        session.toggleBookmark(on: page, in: tab)
        session.deletePDFPages([page], in: tab)
        XCTAssertTrue(session.saveDocument(tab))
        let saved = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(saved.pageCount, 1)
        XCTAssertTrue(PDFDocumentEngine.bookmarks(in: saved).isEmpty)

        session.undoActiveDocument()
        XCTAssertEqual(PDFDocumentEngine.bookmarks(in: document).map { document.index(for: $0.page) }, [1])
        XCTAssertTrue(session.saveDocument(tab))
        let restored = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(PDFDocumentEngine.bookmarks(in: restored).map { restored.index(for: $0.page) }, [1])
    }

    func testAProtectedPDFSaysWhyItsPageCannotBeDeleted() throws {
        let url = folder.appendingPathComponent("protected.pdf")
        let plain = try XCTUnwrap(PDFDocument(url: try pdf("plain.pdf")))
        plain.write(to: url, withOptions: [.ownerPasswordOption: "owner", .userPasswordOption: "", .accessPermissionsOption: 0])
        _ = try open(url)
        session.deleteCurrentPDFPage()
        XCTAssertEqual(session.statusMessage, "This PDF is read-only or locked.")
    }
}
