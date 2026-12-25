import Foundation
@testable import PreviewCore
import XCTest

/// Highlights, reading position and note width are saved by path, so a rename has to carry them along.
final class RenamedFileStateTests: XCTestCase {
    private func highlight(at path: String, quote: String) -> EPUBAnnotation {
        EPUBAnnotation(filePath: path, chapterIndex: 0, startCFI: "a", endCFI: "b", quotedText: quote, kind: .highlight)
    }

    private func quotes(_ store: WorkspaceStore, at path: String) throws -> Set<String> {
        Set(try store.fetchEPUBAnnotations(forFilePath: path).map(\.quotedText))
    }

    func testRenamingAFileKeepsHighlightsReadingPositionAndWidth() throws {
        let store = try WorkspaceStore(inMemory: true)
        try store.saveEPUBAnnotation(highlight(at: "/tmp/Library/Old.epub", quote: "kept"))
        try store.saveEPUBAnnotation(highlight(at: "/tmp/Library/Other.epub", quote: "untouched"))
        try store.saveEPUBBookState(EPUBBookState(chapterIndex: 4), forFilePath: "/tmp/Library/Old.epub")
        try store.saveMarkdownContentWidth(.fullWidth, forFilePath: "/tmp/Library/Old.md")

        try store.replaceFilePath(URL(fileURLWithPath: "/tmp/Library/Old.epub"), with: URL(fileURLWithPath: "/tmp/Library/New.epub"))
        try store.replaceFilePath(URL(fileURLWithPath: "/tmp/Library/Old.md"), with: URL(fileURLWithPath: "/tmp/Library/New.md"))

        XCTAssertEqual(try quotes(store, at: "/tmp/Library/New.epub"), ["kept"])
        XCTAssertEqual(try quotes(store, at: "/tmp/Library/Old.epub"), [])
        XCTAssertEqual(try quotes(store, at: "/tmp/Library/Other.epub"), ["untouched"])
        XCTAssertEqual(try store.fetchEPUBBookState(forFilePath: "/tmp/Library/New.epub")?.chapterIndex, 4)
        XCTAssertEqual(try store.fetchRecentEPUBBooks().map(\.filePath), ["/tmp/Library/New.epub"])
        XCTAssertEqual(try store.fetchAllMarkdownContentWidths(), ["/tmp/Library/New.md": .fullWidth])
    }

    func testRenamingAFolderKeepsStateForFilesInsideItOnly() throws {
        let store = try WorkspaceStore(inMemory: true)
        for path in ["/tmp/Books/Sub/A.epub", "/tmp/Books 2/B.epub"] {
            try store.saveEPUBAnnotation(highlight(at: path, quote: path))
            try store.saveEPUBBookState(EPUBBookState(chapterIndex: 2), forFilePath: path)
        }
        try store.saveMarkdownContentWidth(.fullWidth, forFilePath: "/tmp/Books/Note.md")

        try store.replaceFolderPathPrefix(URL(fileURLWithPath: "/tmp/Books"), with: URL(fileURLWithPath: "/tmp/Shelf"))

        XCTAssertEqual(try quotes(store, at: "/tmp/Shelf/Sub/A.epub"), ["/tmp/Books/Sub/A.epub"])
        XCTAssertEqual(try quotes(store, at: "/tmp/Books 2/B.epub"), ["/tmp/Books 2/B.epub"])
        XCTAssertEqual(try store.fetchEPUBBookState(forFilePath: "/tmp/Shelf/Sub/A.epub")?.chapterIndex, 2)
        XCTAssertEqual(try store.fetchEPUBBookState(forFilePath: "/tmp/Books 2/B.epub")?.chapterIndex, 2)
        XCTAssertEqual(try store.fetchAllMarkdownContentWidths(), ["/tmp/Shelf/Note.md": .fullWidth])
    }

    func testMovingOntoAPathWithSavedStateKeepsEveryHighlight() throws {
        let store = try WorkspaceStore(inMemory: true)
        try store.saveEPUBAnnotation(highlight(at: "/tmp/A.epub", quote: "moved"))
        try store.saveEPUBAnnotation(highlight(at: "/tmp/B.epub", quote: "already there"))
        try store.saveEPUBBookState(EPUBBookState(chapterIndex: 7), forFilePath: "/tmp/A.epub")
        try store.saveEPUBBookState(EPUBBookState(chapterIndex: 1), forFilePath: "/tmp/B.epub")

        try store.replaceFilePath(URL(fileURLWithPath: "/tmp/A.epub"), with: URL(fileURLWithPath: "/tmp/B.epub"))

        XCTAssertEqual(try quotes(store, at: "/tmp/B.epub"), ["moved", "already there"])
        XCTAssertEqual(try store.fetchEPUBBookState(forFilePath: "/tmp/B.epub")?.chapterIndex, 7)
    }

    /// Swift counts "e" plus a combining accent as one character. SQLite counts two.
    func testRenamingAFolderWithACombiningAccentKeepsState() throws {
        let store = try WorkspaceStore(inMemory: true)
        let folder = URL(fileURLWithPath: "/tmp/Cafe\u{301}")
        let book = folder.appendingPathComponent("Book.epub")
        try store.saveEPUBAnnotation(highlight(at: book.path, quote: "kept"))

        try store.replaceFolderPathPrefix(folder, with: URL(fileURLWithPath: "/tmp/Tea"))

        XCTAssertEqual(try quotes(store, at: "/tmp/Tea/Book.epub"), ["kept"])
    }
}
