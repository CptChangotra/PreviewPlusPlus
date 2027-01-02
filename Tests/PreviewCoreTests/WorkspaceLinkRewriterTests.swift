import Foundation
@testable import PreviewCore
import XCTest

@MainActor
final class WorkspaceLinkRewriterTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = WorkspaceScopeGate.resolveCanonicalURL(
            FileManager.default.temporaryDirectory.appendingPathComponent("link-rewriter-\(UUID().uuidString)", isDirectory: true)
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeIndex(_ files: [String]) throws -> WorkspaceLinkIndex {
        for file in files {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) { try Data("# \(file)\n".utf8).write(to: url) }
        }
        let index = WorkspaceLinkIndex(workspaceID: UUID(), rootURL: root, cacheDirectoryURL: root.appendingPathComponent(".cache"))
        index.rebuildSynchronously()
        return index
    }

    private func move(_ moves: [(String, String)], in index: WorkspaceLinkIndex) throws -> WorkspaceLinkRewriter {
        var history = WorkspaceMoveHistory()
        for (from, to) in moves {
            let (source, destination) = (root.appendingPathComponent(from), root.appendingPathComponent(to))
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: source, to: destination)
            index.renameFile(from: source, to: destination)
            history.append(from: source, to: destination)
        }
        return WorkspaceLinkRewriter(snapshot: index.resolverSnapshot(), history: history)
    }

    /// Writes `text` to `note`, renames, and returns the note's new text.
    private func rewritten(
        _ text: String, in note: String = "Home.md", files: [String], moves: [(String, String)], noteAfter: String? = nil
    ) throws -> String {
        let url = root.appendingPathComponent(note)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        let index = try makeIndex(files)
        let rewriter = try move(moves, in: index)
        let path = root.appendingPathComponent(noteAfter ?? note).path
        let result = rewriter.rewrite(text, inNoteAt: path)
        XCTAssertEqual(result?.brokenCount ?? 0, 0, "Every link should have a working replacement")
        if let result, result.updatedCount > 0 {
            XCTAssertTrue(rewriter.notesToCheck().contains(path), "The name check must not miss a note that needs a change")
        }
        return result?.text ?? text
    }

    func testReferenceAndHTMLAddressesFollowARename() throws {
        for (before, after) in [
            ("[the plan][p]\n\n[p]: Old.md", "[the plan][p]\n\n[p]: New & Co's.md"),
            ("[p]: <Old.md> \"Title\"", "[p]: <New & Co's.md> \"Title\""), ("[`a::b`]: ./Old.md#Part 'T'", "[`a::b`]: ./New & Co's.md#Part 'T'"),
            ("<a href=\"Old.md\">x</a>", "<a href=\"New & Co's.md\">x</a>"), ("<A class='b' href='Old.md#a' title=\"c\">x</A>", "<A class='b' href='New & Co's.md#a' title=\"c\">x</A>"),
            ("| <a href=Old.md>x</a> | [b](Old.md) |", "| <a href=New & Co's.md>x</a> | [b](New & Co's.md) |"), ("[`Old`](Old.md)", "[`Old`](New & Co's.md)")
        ] {
            let result = try rewritten(before, files: ["Old.md"], moves: [("Old.md", "New & Co's.md")])
            let decoded = result.replacingOccurrences(of: "&amp;", with: "&").removingPercentEncoding
            XCTAssertEqual(decoded, after)
            XCTAssertFalse(result.contains(" & ") && !result.contains("<New"), "a space would end the address: \(result)")
            if result.contains("='New") { XCTAssertTrue(result.contains("%27"), result) }
            try setUpWithError()
        }
        XCTAssertEqual(try rewritten("<img alt=\"a\" src=\"Old.png\" width=\"90\">", files: ["Old.png"], moves: [("Old.png", "New.png")]),
                       "<img alt=\"a\" src=\"New.png\" width=\"90\">")
    }

    func testALinkAroundAPictureAndThePictureAreUpdated() throws {
        let files = ["Old.md", "a.png", "Other.md"]
        let note: [(String, String)] = [("Old.md", "New (1).md")], both = note + [("a.png", "b.png")]
        for (before, moves, after) in [
            ("[![logo](a.png)](Old.md)", note, "[![logo](a.png)](New%20%281%29.md)"),
            ("x [![logo](a.png \"T\")](Old.md#Top \"U\") y", both, "x [![logo](b.png \"T\")](New%20%281%29.md#Top \"U\") y"),
            ("[![logo](a.png)](Other.md)", both, "[![logo](b.png)](Other.md)"),
            ("[![](a.png) text ![](a.png)](<Old.md>) [b](Old.md)", both, "[![](b.png) text ![](b.png)](<New (1).md>) [b](New%20%281%29.md)"),
            ("[![[a.png]]](Old.md)", both, "[![[b.png]]](New%20%281%29.md)"), ("[![l][r]](Old.md)\n\n[r]: a.png", both, "[![l][r]](New%20%281%29.md)\n\n[r]: b.png"),
            ("[see [1]](Old.md)", note, "[see [1]](New%20%281%29.md)"), ("[![w](https://x.de/a.png)](Old.md)", both, "[![w](https://x.de/a.png)](New%20%281%29.md)"),
            ("`[![logo](a.png)](Old.md)`", both, "`[![logo](a.png)](Old.md)`"), ("- [ ] [![l](a.png)](https://x.de)", both, "- [ ] [![l](b.png)](https://x.de)")
        ] {
            XCTAssertEqual(try rewritten(before, files: files, moves: moves), after)
            try setUpWithError()
        }
        // The inner one is the link, as in the preview.
        let links = WorkspaceLinkParser.parse(markdown: "[a [b](B.md)](A.md) [![logo](a.png)](C.md)").links
        XCTAssertEqual(links.map(\.rawTarget), ["B.md", "C.md"])
        XCTAssertEqual(links.last?.displayLabel, "logo")
    }

    func testManyBracketsInALineAreReadQuickly() {
        for part in ["![x] ", "[x] ", "[![x](a.png) ", "[", "[![", "![[x]] ", "[a [b] ", "<a href='x' "] {
            let start = Date()
            _ = WorkspaceLinkParser.parse(markdown: "[" + String(repeating: part, count: 1_000))
            XCTAssertLessThan(Date().timeIntervalSince(start), 5, part)
        }
    }

    func testTextThatOnlyLooksLikeAnAddressStays() throws {
        for text in ["[Note]: Old is what I read", "[TODO]: Old", "`<a href=\"Old.md\">`", "```\n[p]: Old.md\n<a href=\"Old.md\">\n```", "<a data-href=\"Old.md\">x</a>",
                     "[^1]: Old.md", "<a href=\"https://x.de/Old.md\">x</a>", "[p]: https://x.de/Old.md", "`[a](Old.md)`", "[a](`Old.md`)"] {
            XCTAssertEqual(try rewritten(text, files: ["Old.md"], moves: [("Old.md", "New.md")]), text)
            try setUpWithError()
        }
    }

    func testRenamedNoteKeepsTheWayEachLinkWasTyped() throws {
        let cases = [
            ("[[Old Plan]]", "[[New Plan]]"),
            ("[[old plan]]", "[[New Plan]]"),
            ("[[Old Plan.md]]", "[[New Plan.md]]"),
            ("[[Old Plan|the plan]]", "[[New Plan|the plan]]"),
            ("[[Old Plan#Next steps]]", "[[New Plan#Next steps]]"),
            ("[[Old Plan#Next steps|soon]]", "[[New Plan#Next steps|soon]]"),
            ("[[Notes/Old Plan]]", "[[Notes/New Plan]]"),
            ("[plan](Notes/Old%20Plan.md)", "[plan](Notes/New%20Plan.md)"),
            ("[plan](Notes/Old%20Plan.md#next-steps)", "[plan](Notes/New%20Plan.md#next-steps)"),
            ("[plan](<Notes/Old Plan.md>)", "[plan](<Notes/New Plan.md>)"),
            (#"[plan](Notes/Old%20Plan.md "My #1 plan")"#, #"[plan](Notes/New%20Plan.md "My #1 plan")"#),
            (#"[plan](<Notes/Old Plan.md#next> 'Plan')"#, #"[plan](<Notes/New Plan.md#next> 'Plan')"#),
            ("[plan](<Notes/Old Plan.md#next steps>)", "[plan](<Notes/New Plan.md#next steps>)"),
            ("[plan](/Notes/Old%20Plan.md)", "[plan](/Notes/New%20Plan.md)"),
            ("[plan](./Notes/Old%20Plan.md)", "[plan](./Notes/New%20Plan.md)"),
            ("[plan](Old%20Plan.md)", "[plan](New%20Plan.md)")
        ]
        let text = cases.map(\.0).joined(separator: "\n\n")
        XCTAssertEqual(
            try rewritten(text, files: ["Notes/Old Plan.md"], moves: [("Notes/Old Plan.md", "Notes/New Plan.md")]),
            cases.map(\.1).joined(separator: "\n\n")
        )
    }

    func testEverythingElseInTheNoteIsLeftAlone() throws {
        let text = """
        Old Plan, [[Other]], [site](https://example.com/Old%20Plan.md), [[Missing]] and `[[Old Plan]]`.\r
        \\[[Old Plan]] is escaped.\r
        ```\r
        [[Old Plan]]\r
        ```\r
        Café 👩‍👩‍👧 [[Old Plan]] end\r

        """
        let expected = text.replacingOccurrences(of: "👧 [[Old Plan]]", with: "👧 [[New Plan]]")
        XCTAssertEqual(try rewritten(text, files: ["Old Plan.md", "Other.md"], moves: [("Old Plan.md", "New Plan.md")]), expected)
    }

    func testOnlyLinksTheReaderSeesChange() throws {
        let rename = [("Old.md", "New.md")]
        for code in [
            "> ```\n> [[Old]]\n> ```", "> ```\n> [[Old]]", "- ```\n  [[Old]]\n  ```", "1. a\n\n   ```\n   [[Old]]\n   ```",
            "$$\n[[Old]]\n$$", "<pre>\n[[Old]]\n</pre>", "    [[Old]]", "\t[[Old]]", "# Title\n    [[Old]]", "- a\n\n      [[Old]]",
            "- a\n## Usage\n\n    [[Old]]", "- a\n\n```\ncode\n```\n\n    [[Old]]", "Text\n\n* * *\n\n    [[Old]]", "- a\n---\n\n    [[Old]]",
            "---\ntags:\n  - x\n---\n\n    [[Old]]", "---\n    [[Old]]"
        ] {
            XCTAssertEqual(
                try rewritten(code + "\n\nAfter [[Old]]", files: ["Old.md"], moves: rename), code + "\n\nAfter [[New]]", code
            )
            try setUpWithError()
        }
    }

    func testLinksInNestedListsWrappedLinesAndTables() throws {
        for text in [
            "- a\n    - [[Old]]", "- a\n\t- [[Old]]\n\t\t- [[Old]]", "- a\n\n    - [[Old]]", "1. a\n    [[Old]]", "- a\n\n    [[Old]]",
            "- [ ] a\n    - [ ] [[Old]]", "text\n    [[Old]]", "- a\n    - b\n\n    [[Old]] one\n\n    [[Old]] two", "```sh\n$$\n```\n\n[[Old]]\n\n$$\nx\n$$",
            "- ``` starts code\n- b\n\n[[Old]]", "- ~~~done~~~ item\n\n[[Old]]", "> - a\n>     - [[Old]]",
            "| a | b |\n|---|---|\n| [[Old\\|label]] | [[Old#Top\\|x]] |"
        ] {
            XCTAssertEqual(
                try rewritten(text, files: ["Old.md"], moves: [("Old.md", "New.md")]), text.replacingOccurrences(of: "Old", with: "New"), text
            )
            try setUpWithError()
        }
    }

    func testCodeOnAListLineEndsWithTheListItem() {
        let parsed = WorkspaceLinkParser.parse(markdown: "- ``` opens a code block\n- b\n\n# Heading\n\n[[Old]] #tag\n\n- [ ] task")
        XCTAssertEqual([parsed.links.count, parsed.headings.count, parsed.tags.count, parsed.tasks.count], [1, 1, 1, 1])
    }

    func testLinkIntoAPodIsNotMistakenForAWorkspaceFile() throws {
        XCTAssertEqual(
            try rewritten("[a](/Books/Dune.epub) [b](/Dune.epub)", files: ["Dune.epub"], moves: [("Dune.epub", "Dune 2.epub")]),
            "[a](/Books/Dune.epub) [b](/Dune%202.epub)"
        )
    }

    func testPDFsShownInANote() throws {
        XCTAssertEqual(
            try rewritten(
                "![[Paper.pdf]] ![[Paper.pdf#page=3&height=500]] ![x](Files/Paper.pdf#page=2)", files: ["Files/Paper.pdf"],
                moves: [("Files/Paper.pdf", "Files/My Study.pdf")]
            ),
            "![[My Study.pdf]] ![[My Study.pdf#page=3&height=500]] ![x](Files/My%20Study.pdf#page=2)"
        )
    }

    func testNoteAndFolderWithTheSameName() throws {
        let files = ["Projects.md", "Projects/A.md"]
        XCTAssertEqual(try rewritten("[[Projects]]", files: files, moves: [("Projects", "Jobs")]), "[[Projects]]")
        try setUpWithError()
        XCTAssertEqual(try rewritten("[[Projects]]", files: files, moves: [("Projects.md", "Jobs.md")]), "[[Jobs]]")
    }

    func testLinkThatCouldMeanSeveralNotesIsNotGuessed() throws {
        let index = try makeIndex(["A/Plan.md", "Longer/Plan.md", "Home.md"])
        let rewriter = try move([("A/Plan.md", "A/Draft.md")], in: index)
        let home = root.appendingPathComponent("Home.md").path
        XCTAssertEqual(rewriter.rewrite("[[Plan]]", inNoteAt: home), .init(text: "[[Plan]]", updatedCount: 0, brokenCount: 1))

        try setUpWithError()
        let second = try move([("Longer/Plan.md", "Longer/Draft.md")], in: makeIndex(["A/Plan.md", "Longer/Plan.md", "Home.md"]))
        XCTAssertNil(second.rewrite("[[Plan]]", inNoteAt: root.appendingPathComponent("Home.md").path), "The likeliest note is still there")
    }

    func testImagesPDFsAndBooks() throws {
        let text = """
        ![[chart.png|300]] ![Chart|300](img/chart.png) ![Chart](<img/chart.png>)
        [p. 12](Paper.pdf#page=12) [[Paper.pdf#page=3]] [passage](Book.epub#epubcfi%28/6/4%29)
        """
        let expected = """
        ![[growth 2.png|300]] ![Chart|300](img/growth%202.png) ![Chart](<img/growth 2.png>)
        [p. 12](Study.pdf#page=12) [[Study.pdf#page=3]] [passage](Novel.epub#epubcfi%28/6/4%29)
        """
        XCTAssertEqual(try rewritten(text, files: ["img/chart.png", "Paper.pdf", "Book.epub"], moves: [
            ("img/chart.png", "img/growth 2.png"), ("Paper.pdf", "Study.pdf"), ("Book.epub", "Novel.epub")
        ]), expected)
    }

    func testOnlyLinksToTheRenamedFileChangeWhenNamesAreShared() throws {
        let files = ["A/Plan.md", "B/Plan.md"]
        XCTAssertEqual(
            try rewritten("[[A/Plan]] [[B/Plan]] [[Plan]]", in: "B/Home.md", files: files, moves: [("A/Plan.md", "A/Draft.md")]),
            "[[A/Draft]] [[B/Plan]] [[Plan]]"
        )
    }

    func testNewNameThatMatchesAnotherNoteUsesTheFolder() throws {
        XCTAssertEqual(
            try rewritten("[[Draft]] [[Plan]]", files: ["A/Draft.md", "B/Plan.md"], moves: [("A/Draft.md", "A/Plan.md")]),
            "[[A/Plan]] [[B/Plan]]"
        )
    }

    func testNamesThatCannotGoInAWikilinkBecomeMarkdownLinks() throws {
        XCTAssertEqual(
            try rewritten("[[Notes]] [[Notes#Top|see]]", files: ["Notes.md"], moves: [("Notes.md", "C# [draft].md")]),
            "[C# (draft)](C%23%20%5Bdraft%5D.md) [see](C%23%20%5Bdraft%5D.md#Top)"
        )
    }

    func testNonEnglishNamesStayReadable() throws {
        XCTAssertEqual(
            try rewritten("[[电池]] [笔记](电池.md)", files: ["电池.md"], moves: [("电池.md", "电芯.md")]),
            "[[电芯]] [笔记](电芯.md)"
        )
    }

    func testFolderRename() throws {
        let files = ["Work/Plan.md", "Work/img/a.png", "Other.md"]
        XCTAssertEqual(
            try rewritten(
                "[[Work/Plan]] [[Plan]] [p](Work/Plan.md) ![a](Work/img/a.png)", files: files, moves: [("Work", "Job 1")]
            ),
            "[[Job 1/Plan]] [[Plan]] [p](Job%201/Plan.md) ![a](Job%201/img/a.png)"
        )
    }

    func testNoteInsideARenamedFolder() throws {
        XCTAssertEqual(
            try rewritten(
                "[p](Plan.md) [o](../Other.md) [w](../Work/Plan.md) [[Work/Plan]]", in: "Work/Home.md",
                files: ["Work/Plan.md", "Other.md"], moves: [("Work", "Job")], noteAfter: "Job/Home.md"
            ),
            "[p](Plan.md) [o](../Other.md) [w](Plan.md) [[Job/Plan]]"
        )
    }

    func testMovedNoteAndLinksToIt() throws {
        XCTAssertEqual(
            try rewritten(
                "[o](Other.md) ![a](img/a.png) [[Other]] [[Home]]", files: ["Other.md", "img/a.png"],
                moves: [("Home.md", "Archive/Home.md")], noteAfter: "Archive/Home.md"
            ),
            "[o](Other.md) ![a](../img/a.png) [[Other]] [[Home]]",
            "A link that still finds its file by name does not need a change"
        )
    }

    func testSeveralRenamesAtOnce() throws {
        XCTAssertEqual(
            try rewritten("[[A]] [[B]]", files: ["A.md", "B.md"], moves: [("A.md", "T.md"), ("B.md", "A.md"), ("T.md", "B.md")]),
            "[[B]] [[A]]", "Two notes that swap names"
        )
    }

    func testCaseOnlyRenameChangesNothing() throws {
        XCTAssertEqual(try rewritten("[[plan]] [p](plan.md)", files: ["plan.md"], moves: [("plan.md", "Plan.md")]), "[[plan]] [p](plan.md)")
    }

    func testTaggingKeepsWikilinksAndUpdatesPaths() throws {
        XCTAssertEqual(
            try rewritten(
                "[[Plan]] [[Plan#Top|x]] [p](Notes/Plan.md) ![a](a.png)", files: ["Notes/Plan.md", "a.png"],
                moves: [("Notes/Plan.md", "Notes/Plan #todo.md"), ("a.png", "a #done.png")]
            ),
            "[[Plan]] [[Plan#Top|x]] [p](Notes/Plan%20%23todo.md) ![a](a%20%23done.png)"
        )
    }

    func testRenamingATaggedNote() throws {
        XCTAssertEqual(
            try rewritten("[[Plan]]", files: ["Plan #todo.md"], moves: [("Plan #todo.md", "Draft #todo.md")]), "[[Draft]]"
        )
    }

    func testExactNameWinsOverATaggedOne() throws {
        let index = try makeIndex(["A/Plan #todo.md", "B/Plan.md", "Home.md"])
        let outcome = index.resolveLink(rawTarget: "Plan", isWikilink: true, from: root.appendingPathComponent("Home.md"))
        guard case .resolved(let url, _, let isAmbiguous, _) = outcome else { return XCTFail("Not found") }
        XCTAssertEqual(url.lastPathComponent, "Plan.md")
        XCTAssertFalse(isAmbiguous)
    }

    func testFolderRenameUpdatesTheIndexWithoutAScan() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Work"), withIntermediateDirectories: true)
        try Data("[[Other]]".utf8).write(to: root.appendingPathComponent("Work/Plan.md"))
        let index = try makeIndex(["Work/Plan.md", "Other.md"])
        _ = try move([("Work", "Job")], in: index)
        XCTAssertNil(index.entriesByPath[root.appendingPathComponent("Work/Plan.md").path])
        XCTAssertEqual(index.entriesByPath[root.appendingPathComponent("Job/Plan.md").path]?.relativePath, "Job/Plan.md")
        XCTAssertEqual(index.backlinks(for: root.appendingPathComponent("Other.md")).map(\.relativePath), ["Job/Plan.md"])
    }
}
