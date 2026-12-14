import Foundation
import PreviewCore
import PreviewEPUB
import XCTest

final class PreviewEPUBTests: XCTestCase {
    @MainActor
    func testConcurrentOpenEPUBParsesMetadataAndOrderedSpine() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("PreviewEPUBTests-\(UUID().uuidString)", isDirectory: true)
        let epubSrc = tempRoot.appendingPathComponent("book_src", isDirectory: true)
        let metaInf = epubSrc.appendingPathComponent("META-INF", isDirectory: true)
        let oebps = epubSrc.appendingPathComponent("OEBPS", isDirectory: true)
        try fm.createDirectory(at: metaInf, withIntermediateDirectories: true)
        try fm.createDirectory(at: oebps, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
        try containerXML.write(to: metaInf.appendingPathComponent("container.xml"), atomically: true, encoding: .utf8)

        let opfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Linear Algebra Notes</dc:title>
            <dc:creator>Student Author</dc:creator>
          </metadata>
          <manifest>
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="ch1" href="part_001.xhtml" media-type="application/xhtml+xml"/>
            <item id="ch2" href="part_002.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine toc="ncx">
            <itemref idref="ch1"/>
            <itemref idref="ch2"/>
          </spine>
        </package>
        """
        try opfXML.write(to: oebps.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)
        let ncxXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <navMap>
            <navPoint id="np-1" playOrder="1">
              <navLabel><text>Chapter 1: Vector Spaces</text></navLabel>
              <content src="part_001.xhtml"/>
            </navPoint>
            <navPoint id="np-2" playOrder="2">
              <navLabel><text>Chapter 2: Eigenvalues</text></navLabel>
              <content src="part_002.xhtml#sec1"/>
            </navPoint>
          </navMap>
        </ncx>
        """
        try ncxXML.write(to: oebps.appendingPathComponent("toc.ncx"), atomically: true, encoding: .utf8)
        try "<html><body><h1>Chapter 1</h1></body></html>".write(
            to: oebps.appendingPathComponent("part_001.xhtml"),
            atomically: true,
            encoding: .utf8
        )
        try "<html><body><h1>Chapter 2</h1></body></html>".write(
            to: oebps.appendingPathComponent("part_002.xhtml"),
            atomically: true,
            encoding: .utf8
        )

        let epubURL = tempRoot.appendingPathComponent("sample.epub")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = epubSrc
        zip.arguments = ["-qr", epubURL.path, "META-INF", "OEBPS"]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)

        let engine = EPUBDocumentEngine()
        let documents = try await withThrowingTaskGroup(of: EPUBDocument.self) { readers in
            for _ in 0..<4 {
                readers.addTask { try engine.openEPUB(at: epubURL) }
            }
            var result: [EPUBDocument] = []
            for try await document in readers { result.append(document) }
            return result
        }
        XCTAssertEqual(documents.count, 4)
        XCTAssertEqual(Set(documents.map(\.rootDirectoryURL)).count, 1)
        for doc in documents {
            XCTAssertEqual(doc.title, "Linear Algebra Notes")
            XCTAssertEqual(doc.author, "Student Author")
            XCTAssertEqual(doc.chapters.map(\.id), ["ch1", "ch2"])
            XCTAssertEqual(doc.chapters.map(\.title), ["Chapter 1: Vector Spaces", "Chapter 2: Eigenvalues"])
        }
        XCTAssertEqual(DocumentKind.detect(for: epubURL), .epub)
    }

    func testRevealRequestOutOfBoundsDoesNotCrash() {
        let req = EPUBChapterText.revealRequest(for: NSRange(location: 999, length: 5), in: "hello")
        XCTAssertEqual(req, EPUBTextRevealRequest(text: "", occurrence: 0))
    }
}
