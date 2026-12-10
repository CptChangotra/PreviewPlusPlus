import Foundation
import PreviewCore
@testable import PreviewApp
import XCTest

final class FileOperationsTests: XCTestCase {
    func testCollisionNamingNestedCreateAndRelativePathsWithUnicode() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-fileops-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let service = FileOperationsService()

        // Nested folder creation
        let nestedDir = try service.createFolder(named: "Übung 1/Woche 2/Notizen", in: root).get()
        XCTAssertTrue(FileManager.default.fileExists(atPath: nestedDir.path))

        // Nested markdown file creation
        let note1 = try service.createMarkdownFile(named: "Vorlesung äöü/Zusammenfassung", in: root).get()
        XCTAssertEqual(note1.lastPathComponent, "Zusammenfassung.md")
        XCTAssertEqual(
            service.relativePath(of: note1, relativeTo: root),
            "Vorlesung äöü/Zusammenfassung.md"
        )

        // Collision on explicit create errors rather than overwriting
        if case .success = service.createMarkdownFile(named: "Vorlesung äöü/Zusammenfassung", in: root) {
            XCTFail("Expected collision error")
        }

        // Auto-suffix creation for Untitled.md -> Untitled 2.md -> Untitled 3.md
        let u1 = try service.createMarkdownFile(named: "Untitled", in: root, autoSuffixOnCollision: true).get()
        let u2 = try service.createMarkdownFile(named: "Untitled", in: root, autoSuffixOnCollision: true).get()
        let u3 = try service.createMarkdownFile(named: "Untitled", in: root, autoSuffixOnCollision: true).get()
        XCTAssertEqual([u1.lastPathComponent, u2.lastPathComponent, u3.lastPathComponent], [
            "Untitled.md", "Untitled 2.md", "Untitled 3.md"
        ])

        // Duplicate Finder naming: name copy.md, name copy 2.md
        let dup1 = try service.duplicateItem(at: u1).get()
        let dup2 = try service.duplicateItem(at: u1).get()
        XCTAssertEqual(dup1.lastPathComponent, "Untitled copy.md")
        XCTAssertEqual(dup2.lastPathComponent, "Untitled copy 2.md")

        // Illegal names rejected
        XCTAssertThrowsError(try service.validatePathComponents("", allowNested: true))
        XCTAssertThrowsError(try service.validatePathComponents(".hidden", allowNested: true))
        XCTAssertThrowsError(try service.validatePathComponents("a:b", allowNested: true))
        XCTAssertThrowsError(try service.validatePathComponents("../escape", allowNested: true))
        XCTAssertThrowsError(try service.validatePathComponents("a/b", allowNested: false))
    }

    @MainActor
    func testRenameFileAndFolderPreservesOpenTabStateAndUpdatesStore() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = try WorkspaceStore(databaseURL: folder.appendingPathComponent("ws.sqlite"))
        let coordinator = AppCoordinator(store: store)
        let ws = coordinator.createWorkspace(name: "Study", color: .ocean, rootURL: folder)
        let session = coordinator.session(for: ws.id)

        let week1 = folder.appendingPathComponent("Week 1", isDirectory: true)
        try FileManager.default.createDirectory(at: week1, withIntermediateDirectories: true)
        let noteURL = week1.appendingPathComponent("Lecture.md")
        try Data("# Lecture\nNotes".utf8).write(to: noteURL)

        session.openFile(noteURL, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        session.tabs[0].zoomScale = 1.65
        session.updateMarkdownText("# Lecture\nUnsaved edits", for: tab.id)
        session.setTag(.doing, for: noteURL)

        // Rename the file while dirty
        let renamedFile = try session.renameSidebarItem(at: try XCTUnwrap(session.activeTab?.fileURL), to: "Lecture Final #doing.md").get()
        XCTAssertEqual(session.tabs[0].id, tab.id)
        XCTAssertEqual(session.tabs[0].filePath, renamedFile.path)
        XCTAssertEqual(session.tabs[0].title, "Lecture Final #doing.md")
        XCTAssertEqual(session.tabs[0].zoomScale, 1.65)
        XCTAssertEqual(session.markdownTexts[tab.id], "# Lecture\nUnsaved edits")
        XCTAssertEqual(session.tag(for: renamedFile.path), .doing)

        // Rename the parent folder and verify descendant tab + persistence update cleanly
        let renamedFolder = try session.renameSidebarItem(at: week1, to: "Module 1").get()
        let expectedPath = renamedFolder.appendingPathComponent("Lecture Final #doing.md").path
        XCTAssertEqual(session.tabs[0].id, tab.id)
        XCTAssertEqual(session.tabs[0].filePath, expectedPath)
        XCTAssertEqual(session.markdownTexts[tab.id], "# Lecture\nUnsaved edits")
        XCTAssertEqual(session.tag(for: expectedPath), .doing)

        let reloadedCoordinator = AppCoordinator(store: try WorkspaceStore(databaseURL: folder.appendingPathComponent("ws.sqlite")))
        let reloadedSession = WorkspaceSessionController(workspace: ws, coordinator: reloadedCoordinator)
        XCTAssertEqual(reloadedSession.tabs.first?.filePath, expectedPath)
        XCTAssertEqual(reloadedSession.tag(for: expectedPath), .doing)
    }

    @MainActor
    func testTrashClosesOpenTabsAndUndoRestoresFileAndTab() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-trash-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = try WorkspaceStore(databaseURL: folder.appendingPathComponent("ws.sqlite"))
        let coordinator = AppCoordinator(store: store)
        let ws = coordinator.createWorkspace(name: "Study", color: .sage, rootURL: folder)
        let session = coordinator.session(for: ws.id)

        let noteURL = folder.appendingPathComponent("Summary.md")
        try Data("# Summary".utf8).write(to: noteURL)
        session.openFile(noteURL, inNewTab: true)
        XCTAssertEqual(session.tabs.count, 1)

        session.trashSidebarItems([noteURL])
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertTrue(session.tabs.isEmpty)
        XCTAssertTrue(session.canUndoActiveDocument)

        XCTAssertTrue(session.undoLastFileOperation())
        XCTAssertTrue(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertEqual(session.tabs.count, 1)
        XCTAssertEqual(session.tabs.first?.filePath, noteURL.standardizedFileURL.path)
    }

    @MainActor
    func testScopedFolderSearchAndTabPinningCloseHelpers() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-scope-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let subA = folder.appendingPathComponent("Math", isDirectory: true)
        let subB = folder.appendingPathComponent("Physics", isDirectory: true)
        try FileManager.default.createDirectory(at: subA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subB, withIntermediateDirectories: true)

        let mathNote = subA.appendingPathComponent("Notes.md")
        let physNote = subB.appendingPathComponent("Notes.md")
        try Data("# Math".utf8).write(to: mathNote)
        try Data("# Physics".utf8).write(to: physNote)

        let store = try WorkspaceStore(inMemory: true)
        let coordinator = AppCoordinator(store: store)
        let ws = Workspace(name: "Study", rootPath: folder.path)
        let session = WorkspaceSessionController(workspace: ws, coordinator: coordinator)

        session.openSearch(inFolder: subA)
        let scopedResults = session.searchCurrentWorkspaceFiles(query: "Notes")
        XCTAssertEqual(scopedResults.map(\.url), [mathNote.standardizedFileURL])

        session.scopedSearchFolderURL = nil
        let allResults = session.searchCurrentWorkspaceFiles(query: "Notes")
        XCTAssertEqual(Set(allResults.map(\.url)), Set([mathNote.standardizedFileURL, physNote.standardizedFileURL]))

        // Pinning & close helpers
        let thirdNote = folder.appendingPathComponent("Syllabus.md")
        try Data("# Syllabus".utf8).write(to: thirdNote)
        session.openFile(mathNote, inNewTab: true)
        session.openFile(physNote, inNewTab: true)
        session.openFile(thirdNote, inNewTab: true)

        let syllabusID = try XCTUnwrap(session.tabs.last?.id)
        session.togglePinTab(syllabusID)
        XCTAssertEqual(session.tabs.first?.id, syllabusID)
        XCTAssertTrue(session.tabs.first?.isPinned == true)

        // Close Other Tabs keeping mathNote keeps both pinned Syllabus and mathNote!
        let mathID = try XCTUnwrap(session.tabs.first(where: { $0.filePath == mathNote.standardizedFileURL.path })?.id)
        session.closeOtherTabs(keeping: mathID)
        XCTAssertEqual(session.tabs.map(\.id), [syllabusID, mathID])
    }
}
