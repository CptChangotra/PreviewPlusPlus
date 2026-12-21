import AppKit
@testable import PreviewEPUB
import WebKit
import XCTest

/// The book Finder shows when the space bar is pressed.
final class EPUBFilePreviewTests: XCTestCase {
    private var folder: URL!
    private let longText = String(repeating: "<p>Words of the first real chapter.</p>", count: 80)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("EPUBPreview-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @MainActor
    func testShowsTheFirstRealChapterAndKeepsTheBookOffline() async throws {
        _ = NSApplication.shared
        let server = try await LocalServer.start()
        defer { server.stop() }
        let remote = "http://127.0.0.1:\(server.port)"
        let book = try zip([
            "text/cover.xhtml": page("<p>Cover</p>"),
            "text/contents.xhtml": page(longText),
            "text/rights.xhtml": page("<section epub:type=\"copyright-page\">\(longText)</section>"),
            "text/list.xhtml": page(String(repeating: "<p><a href=\"cover.xhtml\">A chapter with a long name</a></p>", count: 200)),
            "text/One é.xhtml": page("""
            <h1 id="top">One</h1><img id="local" src="../Pictures/COVER.png"/><img src="\(remote)/a.png"/>
            <iframe src="\(remote)/frame"></iframe><script>document.title = 'ran'</script>
            <a id="jump" href="#top">jump</a><a id="next" href="cover.xhtml">next</a><a id="same" href="One%20%C3%A9.xhtml#web">same</a><a id="web" href="\(remote)/web">web</a>\(longText)
            """, head: "<link rel=\"stylesheet\" href=\"\(remote)/a.css\"/><link rel=\"stylesheet\" href=\"book.css\"/><meta http-equiv=\"refresh\" content=\"0;url=\(remote)/fake\"/>"),
            "text/book.css": "h1 { text-indent: 7px; background: url('\(remote)/b.png') }",
            "pictures/cover.png": try png()
        ], items: """
        <item id="cover" href="text/cover.xhtml"/><item id="nav" href="text/contents.xhtml" properties="nav"/><item id="rights" href="text/rights.xhtml"/><item id="list" href="text/list.xhtml"/>
        <item id="one" href="text/One%20%C3%A9.xhtml"/><item id="art" href="pictures/cover.png" properties="cover-image"/>
        """, spine: ["cover", "nav", "rights", "list", "one"])

        let preview = EPUBFilePreview()
        try await preview.load(book)
        XCTAssertEqual(preview.titleLabel.stringValue, "A Book")
        XCTAssertEqual(preview.authorLabel.stringValue, "Ann Author")
        XCTAssertNotNil(preview.cover.image)
        func evaluate(_ script: String) async throws -> String? { try await preview.webView.evaluateJavaScript(script) as? String }
        let found = try await evaluate("""
        [document.querySelector('h1').textContent, document.getElementById('local').naturalWidth,
         getComputedStyle(document.querySelector('h1')).textIndent, document.title].join()
        """)
        XCTAssertEqual(found, "One,8,7px,Page")
        for (link, fragment) in [("jump", "top"), ("next", "top"), ("same", "web"), ("web", "web")] {
            _ = try await preview.webView.evaluateJavaScript("document.getElementById('\(link)').click(); 0")
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(preview.webView.url?.lastPathComponent, "One é.xhtml", link)
            XCTAssertEqual(preview.webView.url?.fragment, fragment, link)
        }
        XCTAssertEqual(server.connectionCount, 0)
    }

    func testFindsTheCoverAndChapterInOlderAndOddBooks() throws {
        // EPUB 2 names its cover in a meta tag. A book of pictures has no long chapter.
        let old = try EPUBFilePreview.Book(zip(
            ["a.xhtml": page("<p>Hi</p>"), "b.xhtml": page("<p>A bit longer</p>"), "c.png": try png()],
            items: "<item id=\"a\" href=\"a.xhtml\"/><item id=\"b\" href=\"b.xhtml\"/><item id=\"c\" href=\"c.png\"/>", spine: ["a", "b"],
            metadata: "<meta name=\"cover\" content=\"c\"/>"
        ))
        XCTAssertNotNil(old.cover)
        XCTAssertEqual(old.chapterPath, "b.xhtml")

        // Paths that leave the book are ignored. So is a cover that isn't a picture.
        let hostile = try EPUBFilePreview.Book(zip(
            ["a.xhtml": page("<p>Hi</p>")],
            items: "<item id=\"x\" href=\"../../../../etc/hosts\"/><item id=\"a\" href=\"a.xhtml\" properties=\"cover-image\"/>", spine: ["x", "a"]
        ))
        XCTAssertNil(hostile.cover)
        XCTAssertEqual(hostile.chapterPath, "a.xhtml")
        XCTAssertThrowsError(try EPUBFilePreview.Book(zip(["a.xhtml": "x"], items: "", spine: [])))
        let text = folder.appendingPathComponent("text.epub")
        try "not a book".write(to: text, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try EPUBFilePreview.Book(text))
    }

    func testArchiveReadsFilesAndSurvivesDamage() throws {
        let url = try zip(["long.txt": longText, "empty.txt": "", "Ünï/ß.txt": "x"], items: "", spine: [])
        let data = try Data(contentsOf: url)
        let archive = try EPUBArchive(data: data)
        XCTAssertEqual(try archive.contents(of: "LONG.txt"), Data(longText.utf8))
        XCTAssertEqual(try archive.contents(of: "empty.txt"), Data())
        XCTAssertEqual(try archive.contents(of: "Ünï/ß.txt".decomposedStringWithCanonicalMapping), Data("x".utf8))
        XCTAssertThrowsError(try archive.contents(of: "../long.txt"))

        // Every size and position can be wrong. That must end in an error or other text, never in a crash.
        func readAll(_ damaged: Data) {
            guard let archive = try? EPUBArchive(data: damaged) else { return }
            for path in archive.paths { XCTAssertLessThanOrEqual((try? archive.contents(of: path))?.count ?? 0, EPUBArchive.maxFileSize) }
        }
        for length in 0..<data.count { readAll(data.prefix(length)) }
        for position in data.indices {
            for value in [UInt8(0), 0x7F, 0xFF] where data[position] != value {
                var damaged = data
                damaged[position] = value
                readAll(damaged)
            }
        }
    }

    func testFileThatUnpacksToMoreThanItSaysIsRejected() throws {
        var data = try Data(contentsOf: zip(["long.txt": longText], items: "", spine: []))
        let name = try XCTUnwrap(data.range(of: Data("long.txt".utf8), options: .backwards))
        // The size sits 22 bytes before the name in the file list.
        data.replaceSubrange((name.lowerBound - 22)..<(name.lowerBound - 18), with: [16, 0, 0, 0])
        let archive = try EPUBArchive(data: data)
        XCTAssertLessThanOrEqual((try? archive.contents(of: "long.txt"))?.count ?? 0, 16)
        data.replaceSubrange((name.lowerBound - 22)..<(name.lowerBound - 18), with: [0xFF, 0xFF, 0xFF, 0x7F])
        XCTAssertThrowsError(try EPUBArchive(data: data).contents(of: "long.txt"), "Two gigabytes are never set aside")
    }

    private func page(_ body: String, head: String = "") -> String {
        "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><head><title>Page</title>\(head)</head><body>\(body)</body></html>"
    }

    private func png() throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    private func zip(_ files: [String: Any], items: String, spine: [String], metadata: String = "") throws -> URL {
        let source = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var files = files
        files["META-INF/container.xml"] = "<container><rootfiles><rootfile full-path=\"content.opf\"/></rootfiles></container>"
        files["content.opf"] = """
        <package xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>A Book</dc:title><dc:creator>Ann Author</dc:creator>\(metadata)</metadata>
        <manifest>\(items)</manifest><spine>\(spine.map { "<itemref idref=\"\($0)\"/>" }.joined())</spine></package>
        """
        for (path, content) in files {
            let url = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (content as? Data ?? Data((content as? String ?? "").utf8)).write(to: url)
        }
        let archive = source.appendingPathExtension("epub")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = source
        process.arguments = ["-qrX", archive.path, "."]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return archive
    }
}
