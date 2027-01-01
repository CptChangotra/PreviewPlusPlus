import Foundation
import PreviewCore
@testable import PreviewEPUB
import XCTest

/// Books write characters as `&rsquo;`, which XML itself doesn't know.
final class EPUBEntitiesTests: XCTestCase {
    private let doctypes = [
        "", "<!DOCTYPE html>",
        #"<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">"#
    ]

    func testChapterTextKeepsEveryCharacter() throws {
        for doctype in doctypes {
            let text = try EPUBChapterText.read(from: Data("""
            \(doctype)<html xmlns="http://www.w3.org/1999/xhtml"><head><title>T</title></head><body>
            <p>Tom &amp; Jerry&nbsp;ran.</p><p>It&rsquo;s a caf&eacute;, &Eacute;mile &#8212; 1 &lt; 2 &unknown</p></body></html>
            """.replacingOccurrences(of: " &unknown", with: "").utf8))
            XCTAssertTrue(text.contains("Tom & Jerry\u{A0}ran."), doctype + text)
            XCTAssertTrue(text.contains("It’s a café, Émile — 1 < 2"), doctype + text)
            let pattern = try XCTUnwrap(DocumentSearchPattern("It’s", options: DocumentFindOptions()))
            XCTAssertEqual(pattern.ranges(in: text).count, 1)
        }
    }

    func testTextOfAChapterThatIsNotProperXML() throws {
        let text = try EPUBChapterText.read(from: Data("<html><body><p>It&rsquo;s <br> &amp;lt; &#x2014; &bogus; AT&T</p></body>".utf8))
        XCTAssertTrue(text.contains("It’s"), text)
        XCTAssertTrue(text.contains("&lt; — &bogus; AT&T"), text)
    }

    func testOtherEncodingsAndPlainTextAreLeftAlone() throws {
        let latin = try XCTUnwrap(#"<?xml version="1.0" encoding="ISO-8859-1"?><html><body><p>é&rsquo;</p></body></html>"#.data(using: .isoLatin1))
        XCTAssertEqual(try EPUBChapterText.read(from: latin), "é’\n")
        for text in ["", "no names", "&", "&&amp;", "a & b; c", "&rsquo", "&toolongtobeaname;"] {
            XCTAssertEqual(EPUBEntities.numbered(Data(text.utf8)), Data(text.utf8), text)
        }
        // A slice doesn't start at zero.
        XCTAssertEqual(EPUBEntities.numbered(Data("xx&eacute;y".utf8)[2...]), Data("&#233;y".utf8))
    }

    func testContentsGoOnAfterAName() {
        let folder = URL(fileURLWithPath: "/book")
        for doctype in doctypes {
            let titles = NavHTMLTOCParser.parse(data: Data("""
            \(doctype)<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol>
            <li><a href="1.xhtml">One</a></li><li><a href="2.xhtml">Two &mdash; B</a></li><li><a href="3.xhtml">Three</a></li>
            </ol></nav></body></html>
            """.utf8), baseDirectory: folder).titles
            XCTAssertEqual(titles, ["/book/1.xhtml": "One", "/book/2.xhtml": "Two — B", "/book/3.xhtml": "Three"], doctype)
        }
    }

    /// A small book with one chapter, unpacked.
    private func makeBook(_ title: String, file: String = "a.xhtml", href: String = "a.xhtml", label: String = "One", at folder: URL) throws {
        let files = [
            "META-INF/container.xml": "<container><rootfiles><rootfile full-path=\"c.opf\"/></rootfiles></container>",
            "c.opf": "<package xmlns:dc=\"x\"><metadata><dc:title>\(title)</dc:title></metadata><manifest><item id=\"a\" href=\"\(href)\"/>"
                + "<item id=\"n\" href=\"nav.xhtml\" properties=\"nav\"/></manifest><spine><itemref idref=\"a\"/></spine></package>",
            "nav.xhtml": "<html><body><nav epub:type=\"toc\" xmlns:epub=\"y\"><ol><li><a href=\"\(href)#top\">\(label)</a></li></ol></nav></body></html>",
            file: "<html><body><p>Text</p></body></html>"
        ]
        for (name, text) in files {
            let url = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("books-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testABookWithBracketsInItsNameIsNotMistakenForAnother() throws {
        let folder = try makeFolder()
        for name in ["Dune [1]", "Dune 1", "a*b", "aXb"] {
            let source = folder.appendingPathComponent("source \(name)")
            try makeBook(name, at: source)
            let zip = Process()
            zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            zip.currentDirectoryURL = source
            zip.arguments = ["-qr", folder.appendingPathComponent("book.zip").path, "."]
            try zip.run()
            zip.waitUntilExit()
            try FileManager.default.moveItem(at: folder.appendingPathComponent("book.zip"), to: folder.appendingPathComponent("\(name).epub"))
        }
        for name in ["Dune [1]", "Dune 1", "a*b", "aXb"] {
            XCTAssertEqual(try EPUBDocumentEngine().openEPUB(at: folder.appendingPathComponent("\(name).epub")).title, name)
        }
    }

    func testChapterFilesWithANumberSignAndTitlesOnTwoLines() throws {
        let book = try makeFolder().appendingPathComponent("Book.epub")
        try makeBook("A\n  Book", file: "C# basics.xhtml", href: "C%23%20basics.xhtml", label: "Chapter\n    <b>One</b>", at: book)
        let opened = try EPUBDocumentEngine().openEPUB(at: book)
        XCTAssertEqual(opened.title, "A Book")
        XCTAssertEqual(opened.chapters.map(\.fileURL.lastPathComponent), ["C# basics.xhtml"])
        XCTAssertEqual(opened.chapters.map(\.title), ["Chapter One"])
    }

    func testWordsInCellsAndDefinitionsStayApart() throws {
        func text(_ body: String) throws -> String { try EPUBChapterText.read(from: Data("<html><body>\(body)</body></html>".utf8)) }
        XCTAssertEqual(try text("<dl><dt>Term</dt><dd>Meaning</dd></dl>"), "Term\nMeaning\n")
        XCTAssertEqual(try text("<table><tr><td>a</td><td>b</td></tr></table>"), "a\nb\n")
        XCTAssertEqual(try text("<p>x<sup>2</sup></p>"), "x2\n")
    }
}
