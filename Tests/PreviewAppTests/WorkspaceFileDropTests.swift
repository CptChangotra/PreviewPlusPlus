import Foundation
import PreviewCore
@testable import PreviewApp
import XCTest

final class WorkspaceFileDropTests: XCTestCase {
    @MainActor
    func testExternalDropLinksFileToWorkspaceWithoutMovingIt() throws {
        try withWorkspace { session, coordinator, directory in
            let file = directory.appendingPathComponent("Outside.md")
            try Data("outside".utf8).write(to: file)

            session.addDroppedFileToSidebar(file)

            XCTAssertEqual(try coordinator.store.fetchExternalFilePaths(for: session.workspace.id), [file.path])
            XCTAssertTrue(session.fileTree.contains { $0.url.path == file.path })
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
            session.openFile(file)
            XCTAssertEqual(session.activeTab?.filePath, file.path)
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
            session.updateMarkdownText("unsaved", for: tab.id)
            try coordinator.moveWorkspaceFile(source, into: nested, root: root)

            XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
            XCTAssertEqual(session.activeTab?.id, tab.id)
            XCTAssertEqual(session.activeTab?.filePath, destination.path)
            XCTAssertEqual(session.markdownTexts[tab.id], "unsaved")
            XCTAssertEqual(try coordinator.store.fetchTabs(for: session.workspace.id).first?.filePath, destination.path)
            XCTAssertEqual(try coordinator.store.fetchTags(for: session.workspace.id)[destination.path], .todo)
            session.saveActiveDocument()
            XCTAssertEqual(try Data(contentsOf: destination), Data("unsaved".utf8))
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

            XCTAssertEqual(link, "![slide 1](../Attachments/slide%201.png)")
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Attachments/slide 1.png")), data)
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
