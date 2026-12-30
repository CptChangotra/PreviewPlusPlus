import XCTest
@testable import PreviewCore

/// Block links, aliases, linked files of every kind, and the lists built from the link index.
@MainActor
final class NoteLinkingTests: XCTestCase {
    private func makeWorkspace(_ files: [String: String]) throws -> (root: URL, index: WorkspaceLinkIndex) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("links-\(UUID().uuidString)").resolvingSymlinksInPath()
        let root = base.appendingPathComponent("notes")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        for (name, text) in files {
            let file = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let index = WorkspaceLinkIndex(workspaceID: UUID(), rootURL: root, cacheDirectoryURL: base.appendingPathComponent("cache"))
        index.rebuildSynchronously()
        return (root, index)
    }

    private func target(_ link: String, in index: WorkspaceLinkIndex, from note: URL) -> String? {
        guard case .resolved(let url, _, _, _) = index.resolveLink(rawTarget: link, isWikilink: true, from: note) else { return nil }
        return url.lastPathComponent
    }

    func testBlocksAreFoundByTheirIDs() {
        let note = "---\nid: x ^no\n---\n# Top\nFirst line\nsecond line ^para\n\n- one\n- two ^item\n  nested\n\n| a |\n| - |\n\n^table\n\n```\ncode ^no\n```\n$$\nx ^2\n$$\n"
        XCTAssertEqual(MarkdownExcerpt.blocks(in: note).map(\.id), ["para", "item", "table"])
        func text(_ anchor: String) -> String? {
            MarkdownExcerpt.range(of: anchor, in: note).map { (note as NSString).substring(with: $0) }
        }
        XCTAssertEqual(text("^PARA"), "First line\nsecond line ^para")
        XCTAssertEqual(text("^item")?.hasPrefix("- two ^item"), true)
        XCTAssertEqual(text("^table")?.hasPrefix("| a |"), true)
        XCTAssertNil(text("^gone"))
    }

    func testSectionsEndAtTheNextHeadingAsImportant() {
        let note = "# A\none\n## B\ntwo\n# C\nthree"
        func text(_ anchor: String) -> String? {
            MarkdownExcerpt.range(of: anchor, in: note).map { (note as NSString).substring(with: $0) }
        }
        XCTAssertEqual(text("A"), "# A\none\n## B\ntwo\n")
        XCTAssertEqual(text("A#B"), "## B\ntwo\n")
        XCTAssertNil(text("Missing"))
    }

    func testCommentsAndIDsAreNotRead() {
        XCTAssertEqual(MarkdownExcerpt.readable("a %%hidden%% b\nc ^id\n%%x\ny%%\n`%%code%%`\n2^10"), "a  b\nc\n\n\n`%%code%%`\n2^10")
        XCTAssertEqual(MarkdownExcerpt.readable("50% of 100%"), "50% of 100%")
    }

    func testALinkFindsANoteByItsAliasUnlessAFileHasThatName() throws {
        let (root, index) = try makeWorkspace([
            "Mathematics.md": "---\naliases: [Maths, \"Prof. Sums\", Taken]\n---\n", "Taken.md": "", "Links.md": ""
        ])
        let from = root.appendingPathComponent("Links.md")
        XCTAssertEqual(target("maths", in: index, from: from), "Mathematics.md")
        XCTAssertEqual(target("Prof. Sums#Part", in: index, from: from), "Mathematics.md")
        XCTAssertEqual(target("Taken", in: index, from: from), "Taken.md")
        XCTAssertNil(target("Physics", in: index, from: from))
    }

    func testAliasesSurviveARestart() throws {
        let (root, index) = try makeWorkspace(["A.md": "---\nalias: Other\n---\n"])
        index.updateFile(at: root.appendingPathComponent("A.md"))
        let again = WorkspaceLinkIndex(workspaceID: UUID(), rootURL: root, cacheDirectoryURL: root.deletingLastPathComponent().appendingPathComponent("cache"))
        again.rebuildSynchronously()
        XCTAssertEqual(target("Other", in: again, from: root.appendingPathComponent("B.md")), "A.md")
    }

    func testFilesOfOtherAppsAreFoundByName() throws {
        let (root, index) = try makeWorkspace([
            "files/Report.docx": "x", "files/song.mp3": "x", "files/run.command": "x", "files/thing.qqzzy": "x", "Note.md": ""
        ])
        let from = root.appendingPathComponent("Note.md")
        XCTAssertEqual(target("Report.docx", in: index, from: from), "Report.docx")
        XCTAssertEqual(target("song.mp3", in: index, from: from), "song.mp3")
        XCTAssertNotNil(index.resolveImageURL(destination: "song.mp3", isWikilink: true, from: from))
        XCTAssertNil(target("run.command", in: index, from: from))
        XCTAssertNil(target("thing.qqzzy", in: index, from: from))
        XCTAssertEqual(target("files/thing.qqzzy", in: index, from: from), "thing.qqzzy")
        let graph = GraphLayoutEngine.buildSnapshot(index: index, filters: GraphFilterOptions(), localCenterURL: nil, savedPositions: [:])
        XCTAssertEqual(graph.nodes.map(\.label), ["Note"])
    }

    func testOutgoingLinksListEachPlaceOnce() throws {
        let (root, index) = try makeWorkspace(["A.md": "[[B]] [[b#Part]] [[Gone]] [[gone]] [[#Here]] [x](c.pdf) [[B|again]]", "B.md": "", "c.pdf": ""])
        let links = index.outgoingLinks(from: root.appendingPathComponent("A.md"))
        XCTAssertEqual(links.map(\.title), ["B", "Gone", "c.pdf"])
        XCTAssertEqual(links.map { $0.url == nil }, [false, true, false])
    }

    func testUnlinkedMentionsSkipLinksCodeAndPartsOfWords() async throws {
        let (root, index) = try makeWorkspace([
            "Set.md": "---\naliases: [Collection]\n---\nSet", "Uses.md": "A set and [[Set]], `set`, sets.\nEach collection. https://x.org/set",
            "Other.md": "Nothing"
        ])
        let found = await index.unlinkedMentions(of: root.appendingPathComponent("Set.md"))
        XCTAssertEqual(found.map(\.text), ["set", "collection"])
        XCTAssertEqual(found.map(\.mention.lineNumber), [1, 2])
        XCTAssertEqual(found.first?.mention.rangeLocation, 2)
    }

    func testTagsMayUseAnyLanguageButColoursAreNone() {
        XCTAssertEqual(WorkspaceLinkParser.parse(markdown: "#übung #2026-plan #2nd #日本 #0a0a0a #1a2 #123").tags.map(\.name),
                       ["übung", "2026-plan", "2nd", "日本"])
    }

    func testTagsAreCountedByNote() throws {
        let (_, index) = try makeWorkspace(["A.md": "#one #One #two", "B.md": "#one"])
        XCTAssertEqual(index.tagCounts().map { "\($0.name):\($0.count)" }, ["one:2", "two:1"])
    }

    func testLinksForDroppedFiles() {
        let files = FileSystemService(), note = URL(fileURLWithPath: "/w/a/Note.md")
        func link(_ path: String, _ format: MarkdownAttachmentLinkFormat, _ wikiPath: String? = nil) -> String {
            files.formatAttachmentLink(to: URL(fileURLWithPath: path), from: note, format: format, wikiPath: wikiPath)
        }
        XCTAssertEqual(link("/w/x.docx", .wikilink), "[[x.docx]]")
        XCTAssertEqual(link("/w/x.docx", .markdown), "[x](../x.docx)")
        XCTAssertEqual(link("/w/B.md", .wikilink), "[[B]]")
        XCTAssertEqual(link("/w/x.mp4", .wikilink), "![[x.mp4]]")
        XCTAssertEqual(link("/w/f/x.zip", .wikilink, "f/x.zip"), "[[f/x.zip|x.zip]]")
        XCTAssertEqual(link("/w/C #1.zip", .wikilink), "[C #1.zip](../C%20%231.zip)")
    }

    func testNoteSettingsRoundTrip() throws {
        let store = try WorkspaceStore(inMemory: true)
        XCTAssertEqual(try store.fetchSettings().dailyNoteFormat, "YYYY-MM-DD")
        XCTAssertEqual(try store.fetchSettings().templatesFolder, "Templates")
        var settings = AppSettings()
        settings.dailyNoteFolder = "Journal"
        settings.dailyNoteFormat = "YYYY/MM-DD"
        settings.dailyNoteTemplate = "Day"
        settings.templatesFolder = "Forms"
        try store.saveSettings(settings)
        XCTAssertEqual(try store.fetchSettings(), settings)
    }
}
