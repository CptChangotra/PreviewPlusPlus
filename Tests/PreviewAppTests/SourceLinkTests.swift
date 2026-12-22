import AppKit
import CoreText
import PDFKit
@testable import PreviewApp
import PreviewCore
import PreviewEPUB
import PreviewPDF
import XCTest

@MainActor
final class SourceLinkTests: XCTestCase {
    func testNestedSourceLinkOpensCorrectPDFPageAndSupportsBackAndSplit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let papers = root.appendingPathComponent("Lecture notes")
        let notes = root.appendingPathComponent("Notes")
        try FileManager.default.createDirectory(at: papers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = papers.appendingPathComponent("A #2 é [100%20].pdf")
        let note = notes.appendingPathComponent("Revision.md")
        let pdf = PDFDocument()
        for _ in 0..<3 { try PDFDocumentEngine().addPage(style: .blank, in: pdf) }
        XCTAssertTrue(pdf.write(to: source))
        XCTAssertTrue(pdf.write(to: notes.appendingPathComponent(source.lastPathComponent)))
        let markdown = SourceLocation.page(1).markdown("One\r\nTwo", file: source, root: root)
        XCTAssertTrue(markdown.hasPrefix("> One\n> Two\n\n"))
        XCTAssertFalse(markdown.contains(root.path))
        XCTAssertTrue(markdown.contains("%23"))
        try markdown.write(to: note, atomically: true, encoding: .utf8)
        let link = try XCTUnwrap(WorkspaceLinkParser.parse(markdown: markdown).links.first)
        XCTAssertEqual(link.headingAnchor, "page=2")
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Read", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: workspace.id)
        defer { session.activeLinkIndex?.stop() }
        session.activeLinkIndex?.rebuildSynchronously()
        session.openFile(note, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        session.openMarkdownLink(.init(target: link.rawTarget, isWikilink: false, openInNewTab: false), from: tab)
        let target = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(target.fileURL.resolvingSymlinksInPath(), source.resolvingSymlinksInPath())
        XCTAssertEqual(target.pdfPageIndex, 1)
        XCTAssertTrue(session.navigateBack())
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 0)
        session.splitFocusedPane(withTabID: tab.id)
        session.focusPane(tab.id)
        session.openMarkdownLink(.init(target: link.rawTarget, isWikilink: false, openInNewTab: false), from: tab)
        XCTAssertEqual(session.activeTab?.id, target.id)
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 1)
        XCTAssertEqual(session.panes.count, 2)
        XCTAssertEqual(session.tabs.count, 2)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), markdown)
    }

    func testPDFLinksOpenWorkspaceFilesAndNothingElse() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("Course")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Week 2"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let first = root.appendingPathComponent("Week 1.pdf")
        let second = root.appendingPathComponent("Week 2/Slides.pdf")
        let outside = base.appendingPathComponent("Private.pdf")
        let pdf = PDFDocument()
        for _ in 0..<4 { try PDFDocumentEngine().addPage(style: .blank, in: pdf) }
        for file in [first, second, outside] { XCTAssertTrue(pdf.write(to: file)) }
        try Data("echo".utf8).write(to: root.appendingPathComponent("run.command"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Tool.app"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Alias.pdf"), withDestinationURL: outside)

        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Course", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: workspace.id)
        defer { session.activeLinkIndex?.stop() }
        session.openFile(first, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)

        for blocked in [
            "../Private.pdf", outside.absoluteString, "Alias.pdf", "run.command", "Tool.app", "Missing.pdf",
            "file://server.example\(second.path(percentEncoded: true))"
        ] {
            session.openPDFFileLink(try XCTUnwrap(URL(string: blocked)), page: nil, openInNewTab: false, from: tab)
            XCTAssertEqual(session.activeTab?.id, tab.id, blocked)
            XCTAssertEqual(session.tabs.count, 1, blocked)
        }

        // Same document, then another one by relative path, by full path and with a page from PDFKit.
        session.openPDFFileLink(try XCTUnwrap(URL(string: "#page=2")), page: nil, openInNewTab: false, from: tab)
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 1)
        for (link, page, expected) in [
            ("Week%202/Slides.pdf#page=3&zoom=100", nil, 2), (second.absoluteString + "#page=2", nil, 1),
            (second.absoluteString, 3, 3), (second.absoluteString, Int.max, 3)
        ] as [(String, Int?, Int)] {
            session.selectTab(tab.id)
            session.openPDFFileLink(try XCTUnwrap(URL(string: link)), page: page, openInNewTab: false, from: tab)
            XCTAssertEqual(session.activeTab?.fileURL.resolvingSymlinksInPath(), second.resolvingSymlinksInPath(), link)
            XCTAssertEqual(session.activeTab?.pdfPageIndex, expected, link)
        }
        XCTAssertEqual(session.tabs.count, 2)
    }

    func testSelectionAndSearchProduceReopenablePageNumbers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Lecture.pdf")
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for title in ["First sample", "Second sample"] {
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 20, y: 200)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 16)]))
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(workspace: Workspace(name: "Read"), coordinator: coordinator, isTemporaryWindow: true)
        session.openFile(url, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        let pdf = try XCTUnwrap(session.pdfDocuments[tab.id])
        let quote = try XCTUnwrap(pdf.findString("Second sample", withOptions: []).first)
        let markdown = try XCTUnwrap(session.selectionMarkdown(quote, in: tab))
        XCTAssertEqual(markdown, "> Second sample\n\n[Lecture.pdf · p. 2](Lecture.pdf#page=2)")
        let hits = try WorkspaceContentSearch.search("sample", options: .init(), root: root, additionalFiles: [], openMarkdown: [:])
        XCTAssertEqual(hits.count, 2)
        let match = try XCTUnwrap(hits.last)
        XCTAssertEqual(match.markdown(root: nil), markdown)
        session.openWorkspaceContentMatch(match, query: "sample")
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 1)
        XCTAssertEqual(session.findMatchIndex, 1)
        let other = TabState(workspaceID: tab.workspaceID, filePath: root.appendingPathComponent("Other.pdf").path)
        session.pdfDocuments[other.id] = PDFDocument(url: url)
        XCTAssertNil(session.selectionMarkdown(quote, in: other))
    }

    func testIndependentChapterLinkAndInvalidTargets() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("A Book.epub")
        try Data().write(to: source)
        let note = dir.appendingPathComponent("Note.md")
        try Data().write(to: note)
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = Workspace(name: "Independent")
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: true)
        let book = TabState(workspaceID: workspace.id, filePath: source.path)
        session.tabs = [book]
        session.epubDocuments[book.id] = EPUBDocument(
            sourceURL: source, title: "Test", author: nil, rootDirectoryURL: dir,
            chapters: (0..<3).map { EPUBChapter(id: "\($0)", title: "Test", fileURL: source) }
        )
        session.openFile(note, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        let markdown = SourceLocation.chapter(2).markdown("Passage", file: source, root: nil)
        let link = try XCTUnwrap(WorkspaceLinkParser.parse(markdown: markdown).links.first)
        XCTAssertEqual(link.rawTarget, "A%20Book.epub#chapter=3")
        session.openMarkdownLink(.init(target: link.rawTarget, isWikilink: false, openInNewTab: true), from: tab)
        XCTAssertEqual(session.epubChapterIndices[book.id], 2)
        for invalid in ["0", "-2", "999999999999999999999", "9", "x"] {
            session.selectTab(tab.id)
            session.openMarkdownLink(.init(target: "A%20Book.epub#chapter=\(invalid)", isWikilink: false, openInNewTab: true), from: tab)
            XCTAssertEqual(session.epubChapterIndices[book.id], 2)
        }
    }

    func testEPUBSelectionCopiesWithALinkToItsChapter() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("A Book.epub")
        try Data().write(to: source)
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Read", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: workspace.id)
        defer { session.activeLinkIndex?.stop() }
        let book = TabState(workspaceID: workspace.id, filePath: source.path)
        let other = TabState(workspaceID: workspace.id, filePath: source.path)
        session.tabs = [book, other]

        XCTAssertNil(session.epubSelectionMarkdown(in: book))
        session.epubSelectedTexts[book.id] = " \n"
        XCTAssertNil(session.epubSelectionMarkdown(in: book))

        session.setEPUBChapter(2, for: book.id)
        session.epubSelectedTexts[book.id] = "One\nTwo"
        let markdown = try XCTUnwrap(session.epubSelectionMarkdown(in: book))
        XCTAssertEqual(markdown, "> One\n> Two\n\n[A Book.epub · ch. 3](/A%20Book.epub#chapter=3)")
        XCTAssertEqual(WorkspaceLinkParser.parse(markdown: markdown).links.first?.headingAnchor, "chapter=3")
        XCTAssertNil(session.epubSelectionMarkdown(in: other), "a selection belongs to its own tab")

        session.setEPUBChapter(1, for: book.id)
        XCTAssertNil(session.epubSelectionMarkdown(in: book), "a selection does not follow to another chapter")
    }

    func testExternalCitationOmitsPathAndLineJumpUsesUTF16() throws {
        let root = URL(fileURLWithPath: "/tmp/example")
        let file = URL(fileURLWithPath: "/tmp/sibling/Secret.pdf")
        let markdown = SourceLocation.page(0).markdown("Excerpt", file: file, root: root)
        XCTAssertEqual(markdown, "> Excerpt\n\nSecret.pdf · p. 1")
        let text = "😀\r\n\n第三行"
        let range = try XCTUnwrap(SourceLocation.lineRange(2, in: text))
        XCTAssertEqual((text as NSString).substring(with: range), "第三行")
        XCTAssertNil(SourceLocation.lineRange(3, in: text))
    }
}
