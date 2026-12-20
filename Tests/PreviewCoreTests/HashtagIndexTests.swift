import XCTest
@testable import PreviewCore

@MainActor
final class HashtagIndexTests: XCTestCase {
    private func makeWorkspace(_ files: [String: String]) throws -> (root: URL, index: WorkspaceLinkIndex) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("tags-\(UUID().uuidString)")
        let root = base.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        for (name, text) in files {
            try text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let index = WorkspaceLinkIndex(workspaceID: UUID(), rootURL: root, cacheDirectoryURL: base.appendingPathComponent("cache"))
        index.rebuildSynchronously()
        return (root, index)
    }

    func testTagsAreParsedOutsideCodeAndHeadings() {
        let text = "# Title\nA #first and (#not) word#no #a/b-c\n```\n#include\n```\n`x #code`\n    #indented\n#123"
        XCTAssertEqual(WorkspaceLinkParser.parse(markdown: text).tags.map(\.name), ["first", "a/b-c"])
    }

    func testFrontMatterTags() {
        XCTAssertEqual(WorkspaceLinkParser.parse(markdown: "---\ntitle: x\ntags: [one, \"two\"]\n---\n#three").tags.map(\.name), ["one", "two", "three"])
        XCTAssertEqual(WorkspaceLinkParser.parse(markdown: "---\ntags:\n- one\n- two\nother: x\n- no\n---\n").tags.map(\.name), ["one", "two"])
        XCTAssertEqual(WorkspaceLinkParser.parse(markdown: "text\n---\ntags: no\n---").tags.map(\.name), [])
    }

    func testMentionsIgnoreCaseIncludeNestedTagsAndSortByNote() throws {
        let (_, index) = try makeWorkspace([
            "B.md": "one #Project\ntwo #project/app #project\n#projects",
            "A.md": "#PROJECT", "C.md": "nothing"
        ])
        let found = index.mentions(ofTag: "project")
        XCTAssertEqual(found.map { "\($0.sourceTitle):\($0.lineNumber)" }, ["A:1", "B:1", "B:2"])
        XCTAssertEqual(found[1].rangeLocation, 4)
        XCTAssertEqual(index.mentions(ofTag: "project/app").count, 1)
        XCTAssertEqual(index.mentions(ofTag: "missing"), [])
    }

    func testUnsavedTextReplacesTheIndexedNote() throws {
        let (root, index) = try makeWorkspace(["A.md": "#old", "B.md": "#old"])
        let a = root.appendingPathComponent("A.md")
        XCTAssertEqual(index.mentions(ofTag: "old", live: (a, "#new")).map(\.sourceTitle), ["B"])
        XCTAssertEqual(index.mentions(ofTag: "new", live: (a, "#new")).map(\.sourceTitle), ["A"])
    }
}
