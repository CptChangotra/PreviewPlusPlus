import Foundation
import PreviewCore
@testable import PreviewApp
import XCTest

/// Renaming, moving or tagging a file in the app must not break links to it in other notes.
@MainActor
final class RenameUpdatesLinksTests: XCTestCase {
    private var root: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!

    override func setUpWithError() throws {
        root = WorkspaceScopeGate.resolveCanonicalURL(
            FileManager.default.temporaryDirectory.appendingPathComponent("rename-links-\(UUID().uuidString)", isDirectory: true)
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = coordinator.createWorkspace(name: "Notes", color: .ocean, rootURL: root)
        session = coordinator.session(for: workspace.id)
    }

    override func tearDown() async throws {
        await coordinator.linkUpdateTask?.value
        session = nil
        coordinator = nil
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: root.appendingPathComponent("Home.md").path)
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func write(_ text: String, to name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func text(_ name: String) throws -> String {
        String(decoding: try Data(contentsOf: root.appendingPathComponent(name)), as: UTF8.self)
    }

    private func open(_ url: URL) throws -> TabState {
        session.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let tab = try XCTUnwrap(session.activeTab)
        XCTAssertNotNil(session.markdownTexts[tab.id])
        return tab
    }

    private func rename(_ url: URL, to name: String) async throws {
        _ = try session.renameSidebarItem(at: url, to: name).get()
        await coordinator.linkUpdateTask?.value
    }

    func testClosedNoteIsUpdatedAndBacklinksFollow() async throws {
        let old = try write("# Old", to: "Old.md")
        let home = try write("See [[Old]] and [it](Old.md).\r\n", to: "Home.md")
        try await rename(old, to: "New.md")

        XCTAssertEqual(try text("Home.md"), "See [[New]] and [it](New.md).\r\n")
        XCTAssertEqual(session.statusMessage, "Updated 2 links in 1 note.")
        let index = try XCTUnwrap(session.activeLinkIndex)
        await index.waitUntilIndexed()
        XCTAssertEqual(index.backlinks(for: root.appendingPathComponent("New.md")).map(\.sourceURL), [home, home])
    }

    func testReferenceAndHTMLLinksInClosedAndOpenNotesAreUpdated() async throws {
        let old = try write("# Old", to: "Old.md")
        let source = "[it][o] and <a href=\"Old.md\">this</a> [![logo](a.png)](Old.md)\n\n[o]: Old.md\n"
        try write(source, to: "Closed.md")
        let tab = try open(try write(source, to: "Open.md"))
        try await rename(old, to: "New.md")
        XCTAssertEqual(try text("Closed.md"), source.replacingOccurrences(of: "Old.md", with: "New.md"))
        XCTAssertEqual(session.markdownTexts[tab.id], source.replacingOccurrences(of: "Old.md", with: "New.md"))
    }

    func testByteOrderMarkSurvives() async throws {
        let old = try write("# Old", to: "Old.md")
        try write("\u{FEFF}[[Old]]", to: "Home.md")
        try await rename(old, to: "New.md")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Home.md")), Data("\u{FEFF}[[New]]".utf8))
    }

    func testFinderTagsAndCreationDateSurvive() async throws {
        let old = try write("# Old", to: "Old.md")
        let created = Date(timeIntervalSince1970: 1_000_000_000)
        let notes = try ["Closed.md", "Open.md"].map { try write("\u{FEFF}[[Old]]", to: $0) }
        for note in notes {
            try FileManager.default.setAttributes([.creationDate: created, .posixPermissions: 0o600], ofItemAtPath: note.path)
            try (note as NSURL).setResourceValue(["Red"], forKey: .tagNamesKey)
        }
        _ = try open(notes[1])
        try await rename(old, to: "New.md")

        for note in notes {
            let name = note.lastPathComponent
            XCTAssertEqual(try Data(contentsOf: note), Data("\u{FEFF}[[New]]".utf8), name)
            XCTAssertEqual(try URL(fileURLWithPath: note.path).resourceValues(forKeys: [.tagNamesKey]).tagNames, ["Red"], name)
            let attributes = try FileManager.default.attributesOfItem(atPath: note.path)
            XCTAssertEqual(attributes[.creationDate] as? Date, created, name)
            XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600, name)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["Closed.md", "New.md", "Open.md"])
    }

    func testBackgroundTabChangedByAnotherProgramIsNotAConflict() async throws {
        let old = try write("# Old", to: "Old.md")
        let home = try write("[[Old]]", to: "Home.md")
        let tab = try open(home)
        _ = try open(old)
        try Data("Changed elsewhere [[Old]]".utf8).write(to: home, options: .atomic)
        try await rename(old, to: "New.md")
        XCTAssertEqual(try text("Home.md"), "Changed elsewhere [[New]]")
        XCTAssertEqual(session.markdownTexts[tab.id], "Changed elsewhere [[New]]")
        XCTAssertTrue(session.documentConflicts.isEmpty)
    }

    func testNoteThatCannotBeReadIsReported() async throws {
        let old = try write("# Old", to: "Old.md")
        let home = try write("[[Old]]", to: "Home.md")
        await session.activeLinkIndex?.waitUntilIndexed()
        session.activeLinkIndex?.updateFile(at: home)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: home.path)
        try await rename(old, to: "New.md")
        XCTAssertEqual(session.statusMessage, "Could not update every link in Home.md.")
    }

    func testWaitsForAnotherSaveInTheSameFolder() async throws {
        let old = try write("# Old", to: "Old.md")
        try write("[[Old]]", to: "Home.md")
        let tab = try open(write("text", to: "Open.md"))
        await session.activeLinkIndex?.waitUntilIndexed()
        let folder = Darwin.open(root.path, O_RDONLY | O_DIRECTORY)
        XCTAssertEqual(flock(folder, LOCK_EX | LOCK_NB), 0)
        session.updateMarkdownText("edited", for: tab.id)
        XCTAssertFalse(session.saveDocument(tab.id, isAutosave: true))
        XCTAssertNil(session.documentSaveErrors[tab.id])
        _ = try session.renameSidebarItem(at: old, to: "New.md").get()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(try text("Home.md"), "[[Old]]")
        close(folder)
        await coordinator.linkUpdateTask?.value
        XCTAssertEqual(try text("Home.md"), "[[New]]")
        for _ in 0..<50 where session.isDocumentDirty(tab.id) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(try text("Open.md"), "edited")
    }

    func testTextBeingComposedIsNotInterrupted() async throws {
        let old = try write("# Old", to: "Old.md")
        let tab = try open(write("[[Old]]", to: "Home.md"))
        let view = NSTextView()
        view.string = "[[Old]]"
        session.markdownController(for: tab.id).textView = view
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 7, length: 0))
        XCTAssertTrue(view.hasMarkedText())
        _ = try session.renameSidebarItem(at: old, to: "New.md").get()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(session.markdownTexts[tab.id], "[[Old]]")
        coordinator.finishComposingText()
        XCTAssertFalse(view.hasMarkedText())
        session.updateMarkdownText(view.string, for: tab.id)
        await coordinator.linkUpdateTask?.value
        XCTAssertEqual(session.markdownTexts[tab.id], "[[New]]か")
        XCTAssertEqual(try text("Home.md"), "[[New]]か")
    }

    func testOpenNoteKeepsUnsavedEditsAndCanUndo() async throws {
        let old = try write("# Old", to: "Old.md")
        let tab = try open(write("[[Old]]", to: "Home.md"))
        session.updateMarkdownText("[[Old]] plus an unsaved [[Old|edit]]", for: tab.id)
        try await rename(old, to: "New.md")

        XCTAssertEqual(session.markdownTexts[tab.id], "[[New]] plus an unsaved [[New|edit]]")
        XCTAssertEqual(try text("Home.md"), "[[New]] plus an unsaved [[New|edit]]")
        XCTAssertFalse(session.isDocumentDirty(tab.id))
        XCTAssertFalse(session.documentConflicts.contains(tab.id))
        XCTAssertTrue(session.markdownController(for: tab.id).canUndo)
    }

    func testNoteOpenInTwoWindowsStaysInStepWithoutAConflict() async throws {
        let old = try write("# Old", to: "Old.md")
        let home = try write("[[Old]]", to: "Home.md")
        let tab = try open(home)
        let other = coordinator.createWorkspace(name: "Second", color: .ocean, rootURL: root)
        let second = coordinator.session(for: other.id)
        second.openFile(home, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let secondTab = try XCTUnwrap(second.activeTab)
        try await rename(old, to: "New.md")

        XCTAssertEqual(session.markdownTexts[tab.id], "[[New]]")
        XCTAssertEqual(second.markdownTexts[secondTab.id], "[[New]]")
        XCTAssertTrue(session.documentConflicts.isEmpty && second.documentConflicts.isEmpty)
    }

    func testRenamingTheOpenNoteUpdatesItsLinksToItself() async throws {
        let old = try write("[[Old#Top]]", to: "Old.md")
        let tab = try open(old)
        try await rename(old, to: "New.md")
        XCTAssertEqual(session.markdownTexts[tab.id], "[[New#Top]]")
        XCTAssertEqual(try text("New.md"), "[[New#Top]]")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    func testReadOnlyNoteIsReportedAndLeftAlone() async throws {
        let old = try write("# Old", to: "Old.md")
        let home = try write("[[Old]]", to: "Home.md")
        try write("[[Old]]", to: "Open.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: home.path)
        try await rename(old, to: "New.md")
        XCTAssertEqual(try text("Home.md"), "[[Old]]")
        XCTAssertEqual(try text("Open.md"), "[[New]]")
        XCTAssertEqual(session.statusMessage, "Updated 1 link in 1 note. Could not update every link in Home.md.")
    }

    func testFolderRenameMoveAndTag() async throws {
        try write("# Plan", to: "Work/Plan.md")
        try write("[p](Work/Plan.md) [[Work/Plan]] [[Plan]]", to: "Home.md")
        try await rename(root.appendingPathComponent("Work"), to: "Job")
        XCTAssertEqual(try text("Home.md"), "[p](Job/Plan.md) [[Job/Plan]] [[Plan]]")

        let archive = root.appendingPathComponent("Archive")
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        _ = try coordinator.moveWorkspaceFile(root.appendingPathComponent("Job/Plan.md"), into: archive, root: root)
        await coordinator.linkUpdateTask?.value
        XCTAssertEqual(try text("Home.md"), "[p](Archive/Plan.md) [[Archive/Plan]] [[Plan]]")

        session.setTag(.todo, for: archive.appendingPathComponent("Plan.md"))
        await coordinator.linkUpdateTask?.value
        XCTAssertEqual(try text("Home.md"), "[p](Archive/Plan%20%23todo.md) [[Plan]] [[Plan]]")
    }

    func testQuickRenamesInARowEndAtTheLastName() async throws {
        let old = try write("# Old", to: "Old.md")
        try write("[[Old]]", to: "Home.md")
        let second = try session.renameSidebarItem(at: old, to: "Second.md").get()
        _ = try session.renameSidebarItem(at: second, to: "Third.md").get()
        await coordinator.linkUpdateTask?.value
        XCTAssertEqual(try text("Home.md"), "[[Third]]")
    }

    func testRenamingBackRestoresTheLinks() async throws {
        let old = try write("# Old", to: "Old.md")
        try write("[[Old]] [o](Old.md#top)", to: "Home.md")
        try await rename(old, to: "New.md")
        try await rename(root.appendingPathComponent("New.md"), to: "Old.md")
        XCTAssertEqual(try text("Home.md"), "[[Old]] [o](Old.md#top)")
    }

    func testNestedWorkspacesChangeANoteOnce() async throws {
        try write("# A", to: "Inner/A.md")
        try write("# B", to: "Inner/B.md")
        try write("[[A]] [[B]]", to: "Inner/Home.md")
        let inner = coordinator.createWorkspace(name: "Inner", color: .ocean, rootURL: root.appendingPathComponent("Inner"))
        _ = coordinator.session(for: inner.id)
        let temporary = try session.renameSidebarItem(at: root.appendingPathComponent("Inner/A.md"), to: "T.md").get()
        _ = try session.renameSidebarItem(at: root.appendingPathComponent("Inner/B.md"), to: "A.md").get()
        _ = try session.renameSidebarItem(at: temporary, to: "B.md").get()
        await coordinator.linkUpdateTask?.value
        XCTAssertEqual(try text("Inner/Home.md"), "[[B]] [[A]]")
    }
}
