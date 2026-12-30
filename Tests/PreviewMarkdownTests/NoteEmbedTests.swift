import AppKit
import PreviewCore
@testable import PreviewMarkdown
import XCTest

/// Notes, sound and video inside a note, and the parts of Obsidian's Markdown that only some of its readers see.
@MainActor
final class NoteEmbedTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("embeds-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func render(_ note: String, _ files: [String: String] = [:]) throws -> String {
        for (name, text) in files { try Data(text.utf8).write(to: root.appendingPathComponent(name)) }
        let folder = root!
        return MarkdownHTMLRenderer(context: MarkdownHTMLRenderContext(
            baseDirectoryURL: folder, workspaceRootURL: folder,
            resolveLinkMeta: { target, _ in
                let name = WorkspaceLinkParser.splitTargetAndAnchor(target).pathPart
                let file = folder.appendingPathComponent(name + ".md")
                return MarkdownResolvedLinkMeta(isResolved: FileManager.default.fileExists(atPath: file.path), url: file)
            }
        )).renderBodyHTML(note)
    }

    func testEmbedsShowANoteASectionOrABlock() throws {
        let files = ["B.md": "---\nkey: secret\n---\nIntro\n\n# One\nfirst\n\n# Two\nsecond ^mark\n"]
        let whole = try render("![[B]]", files)
        XCTAssertTrue(whole.contains("note-embed") && whole.contains("Intro") && whole.contains("second"), whole)
        XCTAssertFalse(whole.contains("secret") || whole.contains("^mark"), whole)
        let section = try render("![[B#One]]")
        XCTAssertTrue(section.contains("first") && !section.contains("second") && !section.contains("Intro"), section)
        let block = try render("![[B#^mark]]")
        XCTAssertTrue(block.contains("second") && !block.contains("first"), block)
        XCTAssertFalse(try render("![[Missing]]").contains("class=\"note-embed\""))
    }

    func testNotesThatShowEachOtherComeToAnEnd() throws {
        let html = try render("![[A]]", ["A.md": "a-text\n\n![[B]]", "B.md": "b-text\n\n![[A]]"])
        XCTAssertEqual(html.components(separatedBy: "a-text").count, 2)
        XCTAssertEqual(html.components(separatedBy: "b-text").count, 2)
    }

    func testEmbeddedNotesAreSanitized() throws {
        let html = try render("![[B]]", ["B.md": "<script>alert(1)</script><img src=x onerror=alert(1)>"])
        XCTAssertFalse(html.contains("<script") || html.contains("onerror=alert"), html)
    }

    func testCommentsIDsAndInlineFootnotes() throws {
        let html = try render("Seen %%unseen%% text.^[A *side* note] ^id\n\n[^1]\n\n[^1]: Own")
        XCTAssertFalse(html.contains("unseen") || html.contains("^id") || html.contains("%%"), html)
        XCTAssertTrue(html.contains("side") && html.contains("Own"), html)
    }

    func testKindsOfEmbeds() {
        func kinds(_ text: String) -> [MarkdownFileEmbed.Kind] { MarkdownFileEmbed.parse(text).map(\.kind) }
        XCTAssertEqual(kinds("![[a.mp3]] ![[b.mp4|200]] ![](c.m4a) ![[Note]] ![[Note#^x]]"), [.audio, .video, .audio, .note, .note])
        XCTAssertEqual(kinds("![[a.png]] ![[a.pdf]] [[Note]] ![](https://x.org/a.mp4) `![[a.mp3]]` %%![[a.mp3]]%%"), [])
    }

    func testALinkAfterAnOpenBracketInCodeIsStillALink() {
        func links(_ text: String) -> [String] {
            MarkdownSyntaxHighlighter().tokenize(text).filter { $0.kind == .link }.map { (text as NSString).substring(with: $0.range) }
        }
        XCTAssertEqual(links("Type `[[Note#` by [Ada](a.md)"), ["[Ada](a.md)"])
        XCTAssertEqual(links("[a [b] c](d.md) and [e](f.md)"), ["[a [b] c](d.md)", "[e](f.md)"])
    }

    func testTemplates() throws {
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 7, minute: 8)))
        XCTAssertEqual(MarkdownTemplate.fill("# {{title}} {{date}} {{ time }} {{date:YY/M/D [at] HH}} {{other}}", title: "T", date: date),
                       "# T 2026-03-05 07:08 26/3/5 at 07 {{other}}")
    }

    func testLinksGoOnWithHeadingsBlocksAliasesAndTags() throws {
        let engine = MarkdownAutocompleteEngine()
        func complete(_ text: String) -> [MarkdownCompletionItem] {
            engine.completions(in: text, cursorUTF16Offset: text.utf16.count, workspaceFileNames: ["B.md"],
                               noteText: { $0 == "B" ? "# One\npara\n\nnamed ^id\n" : nil },
                               aliases: { [("Bee", "B")] }, tags: { ["work", "home"] })?.items ?? []
        }
        XCTAssertEqual(complete("[[B#").map(\.insertText), ["[[B#One]]"])
        let blocks = complete("[[B#^")
        XCTAssertEqual(blocks.map(\.title), ["para", "named"])
        XCTAssertNotNil(blocks.first?.newBlock)
        XCTAssertEqual(blocks.last?.insertText, "[[B#^id]]")
        XCTAssertNil(blocks.last?.newBlock)
        XCTAssertEqual(complete("[[bee").map(\.insertText), ["[[B|Bee]]"])
        XCTAssertEqual(complete("a #wo").map(\.insertText).map { $0.trimmingCharacters(in: .whitespaces) }, ["#work"])
        XCTAssertEqual(complete("# "), [])
    }

    private func editor(_ text: String) -> (MarkdownEditorView.Coordinator, MarkdownNSTextView) {
        let folder = root!
        let parent = MarkdownEditorView(
            text: .constant(text), isInsideWorkspace: true, noteBaseDirectory: root, noteWorkspaceRoot: root,
            resolveLinkMeta: { path, _ in MarkdownResolvedLinkMeta(isResolved: true, url: folder.appendingPathComponent(path)) }
        )
        let coordinator = parent.makeCoordinator()
        let view = parent.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 1600)
        coordinator.applyHighlighting(to: view, cursor: 0)
        return (coordinator, view)
    }

    private func height(_ view: MarkdownNSTextView) -> CGFloat {
        view.layoutManager!.ensureLayout(for: view.textContainer!)
        return view.layoutManager!.usedRect(for: view.textContainer!).height
    }

    func testFoldingHidesASectionAndKeepsItsText() {
        let text = "# A\n" + String(repeating: "line\n", count: 20) + "## B\nmore\n# C\nend"
        let (coordinator, view) = editor(text)
        let open = height(view)
        coordinator.toggleFold(ofHeadingAt: 0)
        XCTAssertEqual(coordinator.foldedHeadings, [0])
        XCTAssertLessThan(height(view), open / 2)
        XCTAssertEqual(view.string, text)

        // Moving into the fold, as Find does, opens it.
        view.setSelectedRange(NSRange(location: 10, length: 0))
        coordinator.applyHighlighting(to: view, cursor: 10)
        XCTAssertTrue(coordinator.foldedHeadings.isEmpty)
        XCTAssertEqual(height(view), open, accuracy: 1)

        coordinator.setAllFolded(true)
        XCTAssertEqual(coordinator.foldedHeadings.count, 3)
        coordinator.setAllFolded(false)
        XCTAssertEqual(height(view), open, accuracy: 1)
    }

    func testFoldsStayWithTheirHeadingWhenTextIsAddedAbove() {
        let (coordinator, view) = editor("top\n# A\nbody\n# B\nend")
        coordinator.toggleFold(ofHeadingAt: 4)
        view.insertText("new ", replacementRange: NSRange(location: 0, length: 0))
        coordinator.applyHighlighting(to: view, cursor: 4)
        XCTAssertEqual(coordinator.foldedHeadings, [8])
    }

    func testSoundGetsAPlayerInTheNote() throws {
        try Data().write(to: root.appendingPathComponent("song.mp3"))
        let (coordinator, view) = editor("top\n\n![[song.mp3]]\n\nend")
        coordinator.layoutMediaBlocks()
        XCTAssertEqual(view.subviews.filter { $0 is EmbeddedMediaView }.count, 1)
        coordinator.removeMediaBlocks()
        XCTAssertEqual(view.subviews.filter { $0 is EmbeddedMediaView }.count, 0)
    }
}
