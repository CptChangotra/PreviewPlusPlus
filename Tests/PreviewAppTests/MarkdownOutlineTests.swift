import AppKit
@testable import PreviewApp
import PreviewCore
@testable import PreviewMarkdown
import SwiftUI
import XCTest

@MainActor
final class MarkdownOutlineTests: XCTestCase {
    private let text = "😀 Topic\r\n# Topic\r\n- [ ] Read\r\n~~~\r\n# Example\r\n- [ ] Ignore\r\n~~~\r\n## Topic\r\n* [X] Done"

    func testOutlineMatchesSourcePositionsAndSkipsFencedCode() throws {
        let parsed = WorkspaceLinkParser.parse(markdown: text)
        let fast = WorkspaceLinkParser.parse(markdown: text, outlineOnly: true)
        XCTAssertEqual(parsed.tasks, fast.tasks)
        XCTAssertEqual(parsed.headings, fast.headings)
        XCTAssertEqual(parsed.headings.map(\.slug), ["topic", "topic-1"])
        let entries = MarkdownOutlineEntry.entries(in: parsed)
        XCTAssertEqual(entries.map(\.title), ["Topic", "Read", "Topic", "Done"])
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(workspace: Workspace(name: "Read"), coordinator: coordinator, isTemporaryWindow: true)
        let tab = session.openUntitledMarkdownTab(initialText: text)
        let controller = session.markdownController(for: tab.id)
        let view = NSTextView()
        view.string = text
        controller.textView = view
        let heading = try XCTUnwrap(entries.last { $0.title == "Topic" })
        session.revealOutlineEntry(heading, in: tab.id)
        XCTAssertEqual(view.selectedRange().location, (text as NSString).range(of: "## Topic").location)
        XCTAssertEqual(controller.headingScrollRequest?.slug, "topic-1")
        XCTAssertTrue(session.navigateBack())
        XCTAssertEqual(view.selectedRange().location, 0)
        XCTAssertTrue(session.navigateForward())
        XCTAssertEqual(view.selectedRange().location, (text as NSString).range(of: "## Topic").location)
        let task = try XCTUnwrap(entries.first { $0.title == "Read" })
        session.revealOutlineEntry(task, in: tab.id)
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "[ ]")
        XCTAssertTrue(session.activeTab?.isUntitled == true)
    }

    func testTaskEditsUseEditorUndoAndRoundTripThroughNormalSave() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Notes.md")
        try Data(text.utf8).write(to: url)
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(workspace: Workspace(name: "Read"), coordinator: coordinator, isTemporaryWindow: true)
        session.openFile(url, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        let controller = session.markdownController(for: tab.id)
        let view = MarkdownNSTextView()
        view.string = text
        view.isRichText = false
        view.allowsUndo = true
        let editor = MarkdownEditorView(text: Binding(
            get: { session.markdownTexts[tab.id] ?? "" },
            set: { session.updateMarkdownText($0, for: tab.id) }
        ), controller: controller)
        let delegate = editor.makeCoordinator()
        defer { withExtendedLifetime(delegate) { view.delegate = nil } }
        delegate.textView = view
        view.delegate = delegate
        delegate.observeUndoManager(view.isolatedUndoManager)
        controller.textView = view
        let task = try XCTUnwrap(WorkspaceLinkParser.parse(markdown: text).tasks.last)
        controller.toggleTask(task)
        let revised = text.replacingOccurrences(of: "[X] Done", with: "[ ] Done")
        XCTAssertEqual(session.markdownTexts[tab.id], revised)
        // An unfocused editor can end editing and save immediately on AppKit's behalf.
        if !session.isDocumentDirty(tab.id) {
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), revised)
        }
        XCTAssertTrue(view.isolatedUndoManager.canUndo)
        controller.undo()
        XCTAssertEqual(view.string, text)
        XCTAssertEqual(session.markdownTexts[tab.id], text)
        controller.redo()
        XCTAssertEqual(session.markdownTexts[tab.id], revised)
        XCTAssertTrue(session.saveDocument(tab.id))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), revised)
    }

    func testCheckboxKeepsCaretUndoAndRejectsStaleMarker() throws {
        let controller = MarkdownEditorController()
        let view = NSTextView()
        view.string = text
        view.setSelectedRange(NSRange(location: 0, length: 2))
        controller.textView = view
        let task = try XCTUnwrap(WorkspaceLinkParser.parse(markdown: text).tasks.first)
        controller.toggleTask(task)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 2))
        let checked = text.replacingOccurrences(of: "[ ] Read", with: "[x] Read")
        XCTAssertEqual(view.string, checked)
        controller.toggleTask(task)
        XCTAssertEqual(view.string, checked)
        controller.undo()
        XCTAssertEqual(view.string, text)
        controller.redo()
        XCTAssertEqual(view.string, checked)
    }
}
