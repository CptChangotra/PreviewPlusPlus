import Foundation
import PreviewCore
@testable import PreviewApp
import XCTest

final class WorkspaceFileDropTests: XCTestCase {
    @MainActor
    func testFinderDropMovesFileIntoTheSelectedFolderAndClearsLegacyExternalLink() throws {
        try withWorkspace { session, coordinator, directory in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let folder = root.appendingPathComponent("Lecture Notes")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent("Outside.md")
            let destination = folder.appendingPathComponent("Outside.md")
            try Data("outside".utf8).write(to: file)
            try coordinator.store.addExternalFilePath(file.path, to: session.workspace.id)
            session.externalFilePaths = [file.path]
            session.openFile(file)
            let tabID = session.activeTab?.id

            session.receiveDroppedFile(file, into: folder)

            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertEqual(try Data(contentsOf: destination), Data("outside".utf8))
            XCTAssertTrue(try coordinator.store.fetchExternalFilePaths(for: session.workspace.id).isEmpty)
            XCTAssertTrue(session.externalFilePaths.isEmpty)
            XCTAssertTrue(session.fileTree.first { $0.url.path == folder.path }?.children.contains {
                $0.url.path == destination.path
            } == true)
            XCTAssertTrue(session.isFolderExpanded(folder))
            XCTAssertEqual(session.activeTab?.id, tabID)
            XCTAssertEqual(session.activeTab?.filePath, destination.path)
        }
    }

    @MainActor
    func testDocumentSurfaceDropImportsIntoRootAndOpensTheMovedFile() throws {
        try withWorkspace { session, coordinator, directory in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let file = directory.appendingPathComponent("Outside.md")
            let destination = root.appendingPathComponent("Outside.md")
            try Data("outside".utf8).write(to: file)

            session.receiveDroppedFile(file, openInTab: true)

            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertEqual(session.activeTab?.filePath, destination.path)
            XCTAssertTrue(try coordinator.store.fetchExternalFilePaths(for: session.workspace.id).isEmpty)
        }
    }

    @MainActor
    func testSidebarMoveRetargetsDirtyTabAndDoesNotOverwriteCollisions() throws {
        try withWorkspace { session, coordinator, _ in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let nested = root.appendingPathComponent("Nested")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
            let source = root.appendingPathComponent("Note.md")
            let destination = nested.appendingPathComponent("Note.md")
            try Data("original".utf8).write(to: source)
            try Data("existing".utf8).write(to: destination)
            XCTAssertThrowsError(try coordinator.moveWorkspaceFile(source, into: nested, root: root))
            XCTAssertEqual(try Data(contentsOf: destination), Data("existing".utf8))
            try FileManager.default.removeItem(at: destination)

            session.openFile(source)
            let tab = try XCTUnwrap(session.activeTab)
            session.setTag(.todo, for: source)
            let taggedSource = try XCTUnwrap(session.activeTab?.fileURL)
            let taggedDestination = nested.appendingPathComponent("Note #todo.md")
            XCTAssertEqual(taggedSource.lastPathComponent, "Note #todo.md")
            session.updateMarkdownText("unsaved", for: tab.id)
            try coordinator.moveWorkspaceFile(taggedSource, into: nested, root: root)

            XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
            XCTAssertEqual(session.activeTab?.id, tab.id)
            XCTAssertEqual(session.activeTab?.filePath, taggedDestination.path)
            XCTAssertEqual(session.markdownTexts[tab.id], "unsaved")
            XCTAssertEqual(try coordinator.store.fetchTabs(for: session.workspace.id).first?.filePath, taggedDestination.path)
            XCTAssertEqual(try coordinator.store.fetchTags(for: session.workspace.id)[taggedDestination.path], .todo)
            session.saveActiveDocument()
            XCTAssertEqual(try Data(contentsOf: taggedDestination), Data("unsaved".utf8))
        }
    }

    @MainActor
    func testAttachmentDropCopiesIntoWorkspaceAndLinksFromNestedNote() throws {
        try withWorkspace { session, _, directory in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let notes = root.appendingPathComponent("Notes")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: false)
            let note = notes.appendingPathComponent("Note.md")
            try Data().write(to: note)
            let image = directory.appendingPathComponent("slide 1.png")
            let data = Data("image fixture data".utf8)
            try data.write(to: image)
            session.openFile(note)
            let tabID = try XCTUnwrap(session.activeTab?.id)

            let link = session.insertMarkdownAttachments(urls: [image], imageData: nil, into: tabID)

            XCTAssertEqual(link, "![[slide 1.png]]")
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("attachments/slide 1.png")), data)
            XCTAssertEqual(try Data(contentsOf: image), data)
        }
    }

    @MainActor
    private func withWorkspace(_ test: (WorkspaceSessionController, AppCoordinator, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("Workspace")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        try test(coordinator.session(for: workspace.id), coordinator, directory)
    }
}
