import AppKit
@testable import PreviewCLI
import PreviewCore
import XCTest

/// `ppp search` and the book highlights of `ppp annotations`.
final class DocumentCommandsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentCommands-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: - Search

    func testEveryFormatReportsWhereTheMatchIs() throws {
        try write("First\nSecond\nThe Glowworm hides", to: "note.md")
        try write("one\r\nglowworm", to: "windows.txt")
        try write("{\n  \"animal\": \"glowworm\"\n}", to: "data.json")
        let rich = NSAttributedString(string: "Title\nA glowworm")
        try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            .write(to: file("rich.rtf"))
        try makePDF(["Nothing here", "A glowworm on page two"], at: "slides.pdf")
        try makeBook(["Nothing here", "A glowworm in chapter two"], at: "book.epub")

        let report = try DocumentCommands.search(for: "glowworm", at: folder)
        let found = Dictionary(uniqueKeysWithValues: report.matches.map { (name($0.path), $0) })
        XCTAssertEqual(found.count, 6)
        XCTAssertEqual(found["note.md"]?.line, 3)
        XCTAssertEqual(found["windows.txt"]?.line, 2)
        XCTAssertEqual(found["data.json"]?.line, 2)
        XCTAssertEqual(found["rich.rtf"]?.line, 2)
        XCTAssertEqual(found["slides.pdf"]?.page, 2)
        XCTAssertEqual(found["book.epub"]?.chapter, 2)
        XCTAssertNil(found["slides.pdf"]?.line)
        XCTAssertEqual(found["note.md"]?.snippet, "First Second The Glowworm hides")
        XCTAssertEqual(found["note.md"]?.kind, .markdown)
        XCTAssertFalse(report.truncated)
        XCTAssertTrue(report.unreadable.isEmpty)
    }

    func testWordsMatchAcrossALineBreakButNotInsideAnotherPhrase() throws {
        try write("spaced\n   repetition", to: "wrapped.md")
        try write("spacedrepetition", to: "joined.md")
        try write("a.b", to: "literal.txt")
        try write("axb", to: "pattern.txt")
        XCTAssertEqual(try names(DocumentCommands.search(for: " Spaced  repetition ", at: folder)), ["wrapped.md"])
        XCTAssertEqual(try names(DocumentCommands.search(for: "a.b", at: folder)), ["literal.txt"])
        XCTAssertTrue(try DocumentCommands.search(for: " \n", at: folder).matches.isEmpty)
    }

    func testAccentsMatchHoweverTheyAreStored() throws {
        try write("fu\u{308}r dich", to: "decomposed.txt")
        try write("f\u{FC}r dich", to: "composed.txt")
        try write("fur dich", to: "plain.txt")
        XCTAssertEqual(try names(DocumentCommands.search(for: "f\u{FC}r dich", at: folder)).sorted(), ["composed.txt", "decomposed.txt"])
    }

    func testTooManyMatchesAreCutOffAndSaidSo() throws {
        try write("owl owl owl", to: "a.md")
        try write("owl owl", to: "b.md")
        try write("no birds", to: "c.md")
        let cut = try DocumentCommands.search(for: "owl", at: folder, limit: 4)
        XCTAssertEqual(names(cut), ["a.md", "a.md", "a.md", "b.md"])
        XCTAssertTrue(cut.truncated)
        // Exactly as many as fit is a complete answer.
        XCTAssertFalse(try DocumentCommands.search(for: "owl", at: folder, limit: 5).truncated)
        // A single file narrows a search that was cut off.
        XCTAssertEqual(try names(DocumentCommands.search(for: "owl", at: file("b.md"))), ["b.md", "b.md"])
    }

    func testUnreadableFilesAndFoldersAreReportedAndDoNotStopTheSearch() throws {
        try write("not a pdf", to: "broken.pdf")
        try write("not a book", to: "broken.epub")
        try Data([0xFF, 0xFE, 0xFD]).write(to: file("latin.txt"))
        try write("owl", to: "z.md")
        let locked = file("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: file("empty"), withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }

        let report = try DocumentCommands.search(for: "owl", at: folder)
        XCTAssertEqual(names(report), ["z.md"])
        XCTAssertEqual(Set(report.unreadable.map { name($0.path) }), ["broken.pdf", "broken.epub", "latin.txt", "locked"])
        XCTAssertTrue(report.unreadable.allSatisfy { !$0.reason.isEmpty })
    }

    func testPagesAndImagesWithoutTextAreCountedUnlessRecognized() throws {
        try makePDF(["Some text", nil], at: "scan.pdf")
        try drawing("GLOWWORM").write(to: file("photo.png"))

        let plain = try DocumentCommands.search(for: "glowworm", at: folder)
        XCTAssertTrue(plain.matches.isEmpty)
        XCTAssertEqual(plain.needsOCR, .init(images: 1, pdfPages: 1))

        let recognized = try DocumentCommands.search(for: "glowworm", at: folder, recognizesText: true)
        XCTAssertEqual(names(recognized), ["photo.png"])
        XCTAssertEqual(recognized.needsOCR, .init())
    }

    // MARK: - Book highlights

    func testBookHighlightsAreReadFromTheLibrary() throws {
        let library = file("library.sqlite")
        let book = file("Book.epub")
        try write("", to: "Book.epub")
        do {
            let store = try WorkspaceStore(databaseURL: library)
            try store.saveEPUBAnnotation(annotation(book, chapter: 2, text: " Quoted words ", kind: .note, note: " My thought "))
            try store.saveEPUBAnnotation(annotation(book, chapter: 0, text: "Opening", kind: .highlight))
            try store.saveEPUBAnnotation(annotation(book, chapter: 1, text: "Left out", kind: .bookmark))
            try store.saveEPUBAnnotation(annotation(file("Other.epub"), chapter: 0, text: "Elsewhere", kind: .highlight))
        }
        let expected = [
            BookAnnotation(chapter: 1, type: "Highlight", text: "Opening", note: nil),
            BookAnnotation(chapter: 3, type: "Note", text: "Quoted words", note: "My thought"),
        ]
        XCTAssertEqual(try DocumentCommands.bookAnnotations(for: book, databaseURL: library), expected)

        let link = file("link.epub")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: book)
        XCTAssertEqual(try DocumentCommands.bookAnnotations(for: link, databaseURL: library), expected)
        // On a disk that ignores case, as Macs normally have, another spelling opens the same book.
        let capitals = file("BOOK.EPUB")
        if FileManager.default.fileExists(atPath: capitals.path) {
            XCTAssertEqual(try DocumentCommands.bookAnnotations(for: capitals, databaseURL: library), expected)
        }
    }

    func testMissingLibraryIsAnEmptyListAndIsNotCreated() throws {
        try write("", to: "Book.epub")
        let library = file("Nowhere/library.sqlite")
        XCTAssertEqual(try DocumentCommands.bookAnnotations(for: file("Book.epub"), databaseURL: library), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.deletingLastPathComponent().path))
    }

    func testOlderLibraryIsAnEmptyListAndIsNotMigrated() throws {
        try write("", to: "Book.epub")
        let library = file("old.sqlite")
        try { try SQLiteDatabase(path: library.path).execute("CREATE TABLE workspaces (id TEXT);") }()
        XCTAssertEqual(try DocumentCommands.bookAnnotations(for: file("Book.epub"), databaseURL: library), [])
        let tables = try SQLiteDatabase(path: library.path, readOnly: true)
            .query("SELECT name FROM sqlite_master;") { $0.string(at: 0) }
        XCTAssertEqual(tables, ["workspaces"])
    }

    func testDamagedLibraryIsAnError() throws {
        try write("", to: "Book.epub")
        try write(String(repeating: "This is not a library. ", count: 100), to: "damaged.sqlite")
        XCTAssertThrowsError(try DocumentCommands.bookAnnotations(for: file("Book.epub"), databaseURL: file("damaged.sqlite")))
    }

    // MARK: - Helpers

    private func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
    private func name(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }
    private func names(_ report: DocumentSearchReport) -> [String] { report.matches.map { name($0.path) } }

    private func write(_ text: String, to name: String) throws {
        try text.write(to: file(name), atomically: true, encoding: .utf8)
    }

    private func annotation(
        _ book: URL, chapter: Int, text: String, kind: EPUBAnnotationKind, note: String? = nil
    ) -> EPUBAnnotation {
        EPUBAnnotation(filePath: book.path, chapterIndex: chapter, startCFI: "a", endCFI: "b", quotedText: text, kind: kind, noteText: note)
    }

    /// One page for each text, and an empty page for nil.
    private func makePDF(_ pages: [String?], at name: String) throws {
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let context = try XCTUnwrap(CGContext(file(name) as CFURL, mediaBox: &box, nil))
        for text in pages {
            context.beginPDFPage(nil)
            if let text {
                context.textPosition = CGPoint(x: 40, y: 150)
                let line = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 18)])
                CTLineDraw(CTLineCreateWithAttributedString(line), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
    }

    /// An unpacked book, which opens like a zipped one.
    private func makeBook(_ chapters: [String], at name: String) throws {
        let book = file(name)
        try FileManager.default.createDirectory(at: book.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try write("<container><rootfiles><rootfile full-path=\"content.opf\"/></rootfiles></container>", to: "\(name)/META-INF/container.xml")
        for (index, text) in chapters.enumerated() {
            try write("<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>\(text)</p></body></html>", to: "\(name)/\(index).xhtml")
        }
        let items = chapters.indices.map { "<item id=\"c\($0)\" href=\"\($0).xhtml\"/>" }.joined()
        let spine = chapters.indices.map { "<itemref idref=\"c\($0)\"/>" }.joined()
        try write("<package><manifest>\(items)</manifest><spine>\(spine)</spine></package>", to: "\(name)/content.opf")
    }

    private func drawing(_ text: String) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 800, height: 200).fill()
        (text as NSString).draw(at: NSPoint(x: 60, y: 50), withAttributes: [
            .font: NSFont.systemFont(ofSize: 80), .foregroundColor: NSColor.black,
        ])
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }
}
