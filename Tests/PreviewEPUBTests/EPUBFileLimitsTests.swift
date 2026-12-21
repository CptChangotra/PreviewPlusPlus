@testable import PreviewEPUB
import XCTest

/// Search and Ask read whatever chapters the engine lists, so a book must not be able to list other files.
final class EPUBFileLimitsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("EPUBFileLimits-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try page("Private").write(to: folder.appendingPathComponent("secret.xhtml"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testChaptersOutsideTheBookAreIgnored() throws {
        let book = try makeBook(chapters: [
            "one.xhtml", "../../secret.xhtml", "..%2F..%2Fsecret.xhtml", "link.xhtml", "folder/../two.xhtml", "../three.xhtml",
        ])
        let text = book.appendingPathComponent("text")
        for name in ["text/one.xhtml", "text/two.xhtml", "three.xhtml"] {
            try page(name).write(to: book.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try FileManager.default.createSymbolicLink(
            at: text.appendingPathComponent("link.xhtml"), withDestinationURL: folder.appendingPathComponent("secret.xhtml")
        )

        let document = try EPUBDocumentEngine().openEPUB(at: book)
        XCTAssertEqual(document.chapters.map(\.fileURL.lastPathComponent), ["one.xhtml", "two.xhtml", "three.xhtml"])
        let contents = try document.chapters.map { try EPUBChapterText.read(from: $0.fileURL) }.joined()
        XCTAssertFalse(contents.contains("Private"))
    }

    func testZippedBookCannotListFilesOutsideItsUnpackedFolder() throws {
        // From <temp>/PreviewPlusPlusEPUB/<book>/text, this reaches the test folder in <temp>.
        let source = try makeBook(chapters: ["one.xhtml", "../../../\(folder.lastPathComponent)/secret.xhtml"])
        try page("One").write(to: source.appendingPathComponent("text/one.xhtml"), atomically: true, encoding: .utf8)
        let document = try EPUBDocumentEngine().openEPUB(at: zip(source))
        defer { try? FileManager.default.removeItem(at: document.rootDirectoryURL) }
        XCTAssertEqual(document.chapters.map(\.fileURL.lastPathComponent), ["one.xhtml"])
    }

    func testContentsTitlesAndPackageOutsideTheBookAreIgnored() throws {
        let book = try makeBook(chapters: ["one.xhtml"], extraItem: #"<item id="nav" properties="nav" href="../../nav.xhtml"/>"#)
        try page("One").write(to: book.appendingPathComponent("text/one.xhtml"), atomically: true, encoding: .utf8)
        try "<html><body><a href=\"book/text/one.xhtml\">Outside title</a></body></html>"
            .write(to: folder.appendingPathComponent("nav.xhtml"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try EPUBDocumentEngine().openEPUB(at: book).chapters.map(\.title), ["One"])

        // The book's only package file is now outside it.
        try FileManager.default.moveItem(at: book.appendingPathComponent("text/content.opf"), to: folder.appendingPathComponent("content.opf"))
        try container("../content.opf").write(to: book.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try EPUBDocumentEngine().openEPUB(at: book))
    }

    func testTinyBookThatUnpacksToAHugeFileIsRefusedAndNotUnpackedAgain() throws {
        let source = try makeBook(chapters: ["one.xhtml"])
        let huge = source.appendingPathComponent("text/one.xhtml")
        XCTAssertTrue(FileManager.default.createFile(atPath: huge.path, contents: nil))
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: 150_000_000)
        try handle.close()
        let book = try zip(source)

        func openExpectingRefusal() -> Duration {
            let clock = ContinuousClock()
            let start = clock.now
            XCTAssertThrowsError(try EPUBDocumentEngine().openEPUB(at: book)) { error in
                guard case EPUBEngineError.unpacksTooLarge = error else { return XCTFail("Unexpected error: \(error)") }
            }
            return start.duration(to: clock.now)
        }
        _ = openExpectingRefusal()
        XCTAssertLessThan(openExpectingRefusal(), .milliseconds(50))
    }

    func testSizeLimitLeavesRoomForRealBooks() {
        XCTAssertEqual(EPUBExtractionCache.unpackedSizeLimit(forArchiveSize: 200_000), 100_200_000)
        XCTAssertEqual(EPUBExtractionCache.unpackedSizeLimit(forArchiveSize: 10_000_000), 210_000_000)
        XCTAssertEqual(EPUBExtractionCache.unpackedSizeLimit(forArchiveSize: 2_000_000_000), 3_000_000_000)
    }

    private func page(_ text: String) -> String {
        "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>\(text)</p></body></html>"
    }

    private func container(_ package: String) -> String {
        "<container><rootfiles><rootfile full-path=\"\(package)\"/></rootfiles></container>"
    }

    /// An unpacked book at `folder/book` whose package file is in `text/`.
    private func makeBook(chapters: [String], extraItem: String = "") throws -> URL {
        let book = folder.appendingPathComponent("book", isDirectory: true)
        for name in ["META-INF", "text/folder"] {
            try FileManager.default.createDirectory(at: book.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let items = chapters.enumerated().map { "<item id=\"c\($0.offset)\" href=\"\($0.element)\"/>" }.joined()
        let spine = chapters.indices.map { "<itemref idref=\"c\($0)\"/>" }.joined()
        try container("text/content.opf").write(to: book.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)
        try "<package><manifest>\(items)\(extraItem)</manifest><spine>\(spine)</spine></package>"
            .write(to: book.appendingPathComponent("text/content.opf"), atomically: true, encoding: .utf8)
        return book
    }

    private func zip(_ source: URL) throws -> URL {
        let archive = folder.appendingPathComponent("zipped.epub")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = source
        process.arguments = ["-qr", archive.path, "."]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return archive
    }
}
