import AppKit
import CoreText
import PDFKit
@testable import PreviewApp
import PreviewCore
import PreviewEPUB
import PreviewMarkdown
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

    func testAPassageSurvivesTheTripThroughANote() throws {
        let file = URL(fileURLWithPath: "/tmp/Books/A Book.epub")
        for (words, occurrence) in [
            ("plain words", 0), ("again & again", 4), ("a &text=b &match=9 (c) [d] #e", 1), ("100% *sure* \"yes\" <b>", 0), ("他说:这是第一", 2)
        ] {
            let passage = EPUBTextRevealRequest(text: words, occurrence: occurrence)
            let markdown = SourceLocation.chapter(2, passage: passage).markdown("Quote", file: file, root: nil)
            let anchor = try XCTUnwrap(WorkspaceLinkParser.parse(markdown: markdown).links.first?.headingAnchor, words)
            let link = try XCTUnwrap(SourceLocation.chapterLink(anchor), words)
            XCTAssertEqual(link.chapter, 2, words)
            XCTAssertEqual(link.passage, passage)
        }
        XCTAssertNil(SourceLocation.chapterLink("chapter=3")?.passage, "links from before passages")
        XCTAssertEqual(SourceLocation.chapterLink("chapter=3&match=0&text=a")?.passage?.occurrence, 0)
        for wordless in ["chapter=3&text=", "chapter=3&match=2&text= \n"] {
            let link = try XCTUnwrap(SourceLocation.chapterLink(wordless), wordless)
            XCTAssertEqual(link.chapter, 2, wordless)
            XCTAssertNil(link.passage, "no words to show: \(wordless)")
        }
        for invalid in ["", "chapter=0", "chapter=x&text=a", "text=a", "&text=chapter=2", "page=2&text=a"] {
            XCTAssertNil(SourceLocation.chapterLink(invalid), invalid)
        }
    }

    func testChapterTitleNamesTheLinkAndLeavesItsTargetAlone() throws {
        let file = URL(fileURLWithPath: "/tmp/Books/A Book.epub")
        let passage = EPUBTextRevealRequest(text: "some words", occurrence: 1)
        let target = "A%20Book.epub#chapter=8&match=2&text=some%20words"
        let long = "Chapter 9: " + String(repeating: "word ", count: 60)
        // What a reader sees in the note's preview.
        for (title, shown) in [
            ("Chapter 4: Birds of the Northern Shore", "Chapter 4: Birds of the Northern Shore"),
            ("  Part\n\tTwo ", "Part Two"), ("1984", "ch. 1984"), ("12.", "ch. 12."), ("第四章 海岸", "第四章 海岸"),
            ("[Draft] Notes [2]", "(Draft) Notes (2)"), ("Trailing ]( here", "Trailing )( here"), ("Path C:\\", "Path C:\\"),
            ("*Stars* and __lines__", "*Stars* and __lines__"), ("Use `code` and ``more``", "Use 'code' and ''more''"),
            ("From $0 to $100 Million", "From $0 to $100 Million"), ("The #MeToo Years", "The #MeToo Years"),
            ("a < b & c = ~d", "a < b & c = ~d"),
            (long, "Chapter 9: " + Array(repeating: "word", count: 21).joined(separator: " ") + "…"),
            (String(repeating: "章", count: 200), String(repeating: "章", count: 119) + "…"),
            ("", "ch. 8"), (" \n", "ch. 8"), ("* * *", "ch. 8"), ("[]", "ch. 8")
        ] {
            let markdown = SourceLocation.chapter(7, passage: passage).markdown("Quote", file: file, root: nil, chapterTitle: title)
            let links = WorkspaceLinkParser.parse(markdown: markdown).links
            XCTAssertEqual(links.map(\.rawTarget), [target], title)
            XCTAssertTrue(WorkspaceLinkParser.parse(markdown: markdown).tags.isEmpty, title)
            let html = MarkdownHTMLRenderer().renderInline(String(try XCTUnwrap(markdown.split(separator: "\n").last)))
            let label = shown.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            XCTAssertTrue(html.hasSuffix(">A Book.epub · \(label)</a>"), "\(title): \(html)")
        }
        let untitled = SourceLocation.chapter(7, passage: passage).markdown("Quote", file: file, root: nil)
        XCTAssertEqual(untitled, "> Quote\n\n[A Book.epub · ch. 8](\(target))")
        XCTAssertEqual(SourceLocation.page(2).markdown("", file: file, root: nil, chapterTitle: "No"), "[A Book.epub · p. 3](A%20Book.epub#page=3)")
    }

    func testSearchCitesTheChapterTitle() throws {
        let book = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/A Book.epub")
        defer { try? FileManager.default.removeItem(at: book.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: book.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        let files = [
            "META-INF/container.xml": #"<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>"#,
            "content.opf": """
            <package><manifest><item id="nav" properties="nav" href="nav.xhtml"/><item id="cover" href="cover.xhtml"/>
            <item id="one" href="one.xhtml"/></manifest><spine><itemref idref="cover"/><itemref idref="one"/></spine></package>
            """,
            "nav.xhtml": """
            <html xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol><li><a href="one.xhtml">Chapter 1: Start</a></li></ol></nav>
            </body></html>
            """,
            "cover.xhtml": "<html><body><p>needle</p></body></html>", "one.xhtml": "<html><body><p>needle</p></body></html>"
        ]
        for (name, text) in files { try Data(text.utf8).write(to: book.appendingPathComponent(name)) }
        let hits = try WorkspaceContentSearch.search("needle", options: .init(), root: nil, additionalFiles: [book], openMarkdown: [:])
        XCTAssertEqual(hits.map { $0.markdown(root: nil) }, [
            "> needle\n\n[A Book.epub · ch. 1](A%20Book.epub#chapter=1)",
            "> needle\n\n[A Book.epub · Chapter 1: Start](A%20Book.epub#chapter=2)"
        ])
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
