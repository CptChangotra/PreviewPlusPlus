import AppKit
@testable import PreviewApp
import PreviewCore
@testable import PreviewMarkdown
import SwiftUI
import XCTest

/// Daily notes, templates, splitting notes, and following links to paragraphs and to files of other apps.
@MainActor
final class NoteWorkflowTests: XCTestCase {
    private var root: URL!
    private var app: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var shown: [String] = []
    private var editor: MarkdownEditorView.Coordinator?
    private let day = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 3, day: 5, hour: 9).date!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(workspace)
        app = AppCoordinator(store: store)
        session = app.session(for: workspace.id)
        session.showOutsidePreview = { [weak self] url, action in
            self?.shown.append((action == .reveal ? "reveal " : "open ") + url.lastPathComponent)
        }
    }

    override func tearDown() async throws {
        session.activeLinkIndex?.stop()
        editor = nil
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func write(_ name: String, _ text: String) throws -> URL {
        let file = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        session.activeLinkIndex?.updateFile(at: file)
        return file
    }

    private func read(_ name: String) throws -> String { try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8) }

    /// Opens a note with an editor that is not on screen.
    @discardableResult
    private func open(_ name: String, _ text: String) throws -> NSTextView {
        session.openFile(try write(name, text))
        let tab = try XCTUnwrap(session.activeTab), session = try XCTUnwrap(session)
        let parent = MarkdownEditorView(
            text: Binding(get: { session.markdownTexts[tab.id] ?? "" }, set: { session.updateMarkdownText($0, for: tab.id) }),
            controller: session.markdownController(for: tab.id), isInsideWorkspace: true
        )
        let coordinator = parent.makeCoordinator()
        let view = parent.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view
        session.markdownController(for: tab.id).textView = view
        editor = coordinator
        return view
    }

    func testDailyNoteIsMadeOnceFromItsTemplate() throws {
        try write("Templates/Day.md", "# {{title}}\n{{date}}")
        app.updateAppSettings {
            $0.dailyNoteFolder = "/Journal/"
            $0.dailyNoteFormat = "YYYY/MM.DD"
            $0.dailyNoteTemplate = "Day"
        }
        session.openDailyNote(on: day)
        XCTAssertEqual(try read("Journal/2026/03.05.md"), "# 03.05\n2026-03-05")
        XCTAssertEqual(session.activeTab?.title, "03.05.md")

        try write("Journal/2026/03.05.md", "mine")
        session.openDailyNote(on: day)
        XCTAssertEqual(try read("Journal/2026/03.05.md"), "mine")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Journal/2026").path), ["03.05.md"])
    }

    func testDailyNotesStayInTheWorkspace() throws {
        app.updateAppSettings { $0.dailyNoteFolder = "../Elsewhere" }
        session.openDailyNote(on: day)
        XCTAssertNil(session.activeTab)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("Elsewhere").path))
    }

    func testTemplatesAreListedAndInserted() throws {
        try write("Templates/Meeting.md", "With {{title}}")
        try write("Other.md", "")
        let view = try open("Ada.md", "")
        XCTAssertEqual(session.templates.map(\.lastPathComponent), ["Meeting.md"])
        session.insertTemplate(try XCTUnwrap(session.templates.first))
        XCTAssertEqual(view.string, "With Ada")
    }

    func testSelectionMovesToANoteAndLeavesALink() throws {
        let view = try open("Long.md", "Intro\n## Part: one\ntext\nEnd")
        view.setSelectedRange((view.string as NSString).range(of: "## Part: one\ntext\n"))
        session.extractSelectionToNote()
        XCTAssertEqual(view.string, "Intro\n[[Part one]]\nEnd")
        XCTAssertEqual(try read("Part one.md"), "## Part: one\ntext\n")
        XCTAssertEqual(session.activeTab?.title, "Long.md")
    }

    func testNamesOfNewNotes() {
        XCTAssertEqual(WorkspaceSessionController.noteName(for: "\n  - [ ] Buy *milk*/eggs?\nmore"), "Buy milkeggs")
        XCTAssertEqual(WorkspaceSessionController.noteName(for: "..."), "New Note")
        XCTAssertEqual(WorkspaceSessionController.noteName(for: String(repeating: "a", count: 200)).count, 80)
    }

    func testLinksLeadToAParagraph() async throws {
        let text = "one\n\ntwo ^here\n\nthree"
        let view = try open("A.md", text)
        let tab = try XCTUnwrap(session.activeTab)
        session.openMarkdownLink(MarkdownRenderedLinkClick(target: "#^here", isWikilink: true, openInNewTab: false), from: tab)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(NSIntersectionRange(view.selectedRange(), NSRange(location: 5, length: 9)).location, 5)
    }

    func testFilesOfOtherAppsOpenThereButScriptsNever() throws {
        for name in ["Essay.docx", "clip.mp4", "Data.zip", "run.command", "Tool.jar", "odd.qqzzy", "image.dmg"] { try write(name, "x") }
        try open("A.md", "")
        let tab = try XCTUnwrap(session.activeTab)
        for name in ["Essay.docx", "clip.mp4", "Data.zip", "run.command", "Tool.jar", "odd.qqzzy", "image.dmg"] {
            session.openMarkdownLink(MarkdownRenderedLinkClick(target: name, isWikilink: true, openInNewTab: false), from: tab)
        }
        XCTAssertEqual(shown, ["open Essay.docx", "open clip.mp4", "open Data.zip", "reveal run.command", "reveal Tool.jar",
                               "reveal odd.qqzzy", "reveal image.dmg"])
        XCTAssertEqual(session.tabs.count, 1)
    }

    func testAMentionBecomesALinkInAClosedAndInAnOpenNote() async throws {
        let target = try write("Set Theory.md", "---\naliases: [ST]\n---\n")
        try write("Closed.md", "\u{FEFF}About set theory and ST.")
        let index = try XCTUnwrap(session.activeLinkIndex)
        await index.waitUntilIndexed()
        for mention in await index.unlinkedMentions(of: target).reversed() { session.link(mention, to: target) }
        let closed = try read("Closed.md")
        XCTAssertTrue(closed.hasSuffix("About [[Set Theory|set theory]] and [[Set Theory|ST]]."), closed)

        try open("Open.md", "On Set Theory")
        let found = await index.unlinkedMentions(of: target)
        XCTAssertEqual(found.map(\.mention.sourceTitle), ["Open"])
        session.link(try XCTUnwrap(found.first), to: target)
        XCTAssertEqual(session.markdownTexts[try XCTUnwrap(session.activeTab?.id)], "On [[Set Theory]]")
        XCTAssertEqual(try read("Open.md"), "On [[Set Theory]]")
    }

    func testChoosingAParagraphOfAnotherNoteNamesItThere() async throws {
        try write("B.md", "# Head\nfirst\n\nsecond #tagged")
        try write("C.md", "---\naliases: [Sea]\n---\n")
        try open("A.md", "")
        await session.activeLinkIndex?.waitUntilIndexed()
        let source = try XCTUnwrap(session.markdownController(for: try XCTUnwrap(session.activeTab?.id)).suggestionSource)
        XCTAssertEqual(source.tags(), ["tagged"])
        XCTAssertEqual(source.aliases().map(\.alias), ["Sea"])
        XCTAssertNil(source.text("Nothing"))
        let text = try XCTUnwrap(source.text("B"))
        let items = MarkdownAutocompleteEngine().completions(in: "[[B#^fir", cursorUTF16Offset: 8, noteText: source.text)?.items
        let block = try XCTUnwrap(items?.first?.newBlock)
        source.nameBlock(block)
        XCTAssertEqual(try read("B.md"), text.replacingOccurrences(of: "first", with: "first ^\(block.id)"))
        source.nameBlock(block)
        XCTAssertEqual(try read("B.md").components(separatedBy: "^").count, 2, "a paragraph is named once")
    }
}
