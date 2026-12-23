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

    /// The page counts every place the words start, also inside another match.
    func testRevealRequestCountsMatchesThatOverlap() {
        let text = "no no no no no"
        for (location, occurrence) in [(0, 0), (3, 1), (6, 2), (9, 3)] {
            let request = EPUBChapterText.revealRequest(for: NSRange(location: location, length: 5), in: text)
            XCTAssertEqual(request, EPUBTextRevealRequest(text: "no no", occurrence: occurrence))
        }
    }

    func testOpensNestedWrapperContainerLeadingSlashCaseVariantOPFFallbackAndDirectoryBundle() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("PreviewEPUBVariants-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let opfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Variant EPUB</dc:title>
          </metadata>
          <manifest>
            <item id="ch1" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="ch1"/></spine>
        </package>
        """
        let containerWithLeadingSlash = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="/OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """

        // 1. Nested wrapper directory + __MACOSX noise + leading slash full-path
        let nestedSrc = tempRoot.appendingPathComponent("nested_src", isDirectory: true)
        let macOSNoise = nestedSrc.appendingPathComponent("__MACOSX/META-INF", isDirectory: true)
        let nestedMeta = nestedSrc.appendingPathComponent("WrappedBook/META-INF", isDirectory: true)
        let nestedOEBPS = nestedSrc.appendingPathComponent("WrappedBook/OEBPS", isDirectory: true)
        try fm.createDirectory(at: macOSNoise, withIntermediateDirectories: true)
        try fm.createDirectory(at: nestedMeta, withIntermediateDirectories: true)
        try fm.createDirectory(at: nestedOEBPS, withIntermediateDirectories: true)
        try containerWithLeadingSlash.write(to: nestedMeta.appendingPathComponent("container.xml"), atomically: true, encoding: .utf8)
        try Data("noise".utf8).write(to: macOSNoise.appendingPathComponent("._container.xml"))
        try opfXML.write(to: nestedOEBPS.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)
        try "<html><body><p>Nested</p></body></html>".write(to: nestedOEBPS.appendingPathComponent("chapter1.xhtml"), atomically: true, encoding: .utf8)

        let nestedEPUB = tempRoot.appendingPathComponent("nested.epub")
        try zipDirectory(nestedSrc, to: nestedEPUB)

        let engine = EPUBDocumentEngine()
        let nestedDoc = try engine.openEPUB(at: nestedEPUB)
        XCTAssertEqual(nestedDoc.title, "Variant EPUB")
        XCTAssertEqual(nestedDoc.chapters.count, 1)

        // 2. Missing container.xml completely, falls back to OPF inside archive
        let noContainerSrc = tempRoot.appendingPathComponent("nocontainer_src", isDirectory: true)
        let noContainerOEBPS = noContainerSrc.appendingPathComponent("OEBPS", isDirectory: true)
        try fm.createDirectory(at: noContainerOEBPS, withIntermediateDirectories: true)
        try opfXML.write(to: noContainerOEBPS.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)
        try "<html><body><p>Fallback OPF</p></body></html>".write(to: noContainerOEBPS.appendingPathComponent("chapter1.xhtml"), atomically: true, encoding: .utf8)

        let fallbackEPUB = tempRoot.appendingPathComponent("fallback.epub")
        try zipDirectory(noContainerSrc, to: fallbackEPUB)

        let fallbackDoc = try engine.openEPUB(at: fallbackEPUB)
        XCTAssertEqual(fallbackDoc.title, "Variant EPUB")
        XCTAssertEqual(fallbackDoc.chapters.count, 1)

        // 3. Exploded directory-bundle EPUB (Apple Books unpacked format)
        let bundleEPUB = tempRoot.appendingPathComponent("ExplodedBook.epub", isDirectory: true)
        let bundleMeta = bundleEPUB.appendingPathComponent("meta-inf", isDirectory: true)
        let bundleOEBPS = bundleEPUB.appendingPathComponent("OEBPS", isDirectory: true)
        try fm.createDirectory(at: bundleMeta, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundleOEBPS, withIntermediateDirectories: true)
        try containerWithLeadingSlash.write(to: bundleMeta.appendingPathComponent("Container.xml"), atomically: true, encoding: .utf8)
        try opfXML.write(to: bundleOEBPS.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)
        try "<html><body><p>Bundle</p></body></html>".write(to: bundleOEBPS.appendingPathComponent("chapter1.xhtml"), atomically: true, encoding: .utf8)

        let bundleDoc = try engine.openEPUB(at: bundleEPUB)
        XCTAssertEqual(bundleDoc.title, "Variant EPUB")
        XCTAssertEqual(bundleDoc.chapters.count, 1)
        let nodes = FileSystemService().buildTree(at: tempRoot)
        let bundleNode = nodes.first { $0.url.lastPathComponent == "ExplodedBook.epub" }
        XCTAssertEqual(bundleNode?.isDirectory, false)
        XCTAssertEqual(bundleNode?.kind, .epub)
    }

    private func zipDirectory(_ sourceDir: URL, to destination: URL) throws {
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = sourceDir
        zip.arguments = ["-qr", destination.path, "."]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
    }

    func testRecoversAutomaticallyWhenExtractionCacheWasPartiallyWipedByCleaner() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("PreviewEPUBCacheHeal-\(UUID().uuidString)", isDirectory: true)
        let epubSrc = tempRoot.appendingPathComponent("src", isDirectory: true)
        let meta = epubSrc.appendingPathComponent("META-INF", isDirectory: true)
        let ops = epubSrc.appendingPathComponent("ops", isDirectory: true)
        try fm.createDirectory(at: meta, withIntermediateDirectories: true)
        try fm.createDirectory(at: ops, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let container = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="ops/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Healed Book</dc:title></metadata>
          <manifest><item id="ch1" href="ch1.html" media-type="application/xhtml+xml"/></manifest>
          <spine><itemref idref="ch1"/></spine>
        </package>
        """
        try container.write(to: meta.appendingPathComponent("container.xml"), atomically: true, encoding: .utf8)
        try opf.write(to: ops.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)
        try "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>Recovered</p></body></html>".write(
            to: ops.appendingPathComponent("ch1.html"), atomically: true, encoding: .utf8
        )

        let epubURL = tempRoot.appendingPathComponent("Book.epub")
        try zipDirectory(epubSrc, to: epubURL)

        let engine = EPUBDocumentEngine()
        let first = try engine.openEPUB(at: epubURL)
        defer { try? fm.removeItem(at: first.rootDirectoryURL) }

        // Simulate cache cleaner deleting META-INF/container.xml and ops/ while leaving `.extracted` intact.
        try fm.removeItem(at: first.rootDirectoryURL.appendingPathComponent("META-INF/container.xml"))
        try fm.removeItem(at: first.rootDirectoryURL.appendingPathComponent("ops"))

        let healed = try engine.openEPUB(at: epubURL)
        XCTAssertEqual(healed.title, "Healed Book")
        XCTAssertEqual(healed.chapters.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: healed.chapters[0].fileURL.path))
    }

    func testFindMatchesWholeBookInReadingOrderWithOptionsAndSkipsUnreadableChapters() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("EPUBFind-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func chapter(_ name: String, _ body: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try Data(#"<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Fox title</title></head><body>\#(body)</body></html>"#.utf8).write(to: url)
            return url
        }
        let chapters = [
            try chapter("one.xhtml", "<p>The quick fox.</p><p>Another Fox here.</p>"),
            root.appendingPathComponent("missing.xhtml"),
            try chapter("three.xhtml", "<p>No match.</p>"),
            try chapter("four.xhtml", "<p>A fox at the end.</p>"),
        ]

        let anyCase = try XCTUnwrap(DocumentSearchPattern("fox", options: DocumentFindOptions()))
        let found = EPUBChapterText.matches(of: anyCase, inChapters: chapters)
        XCTAssertEqual(found.map(\.chapter), [0, 0, 3], "the head's title is not part of the page")
        XCTAssertEqual(found[1].request, EPUBTextRevealRequest(text: "Fox", occurrence: 0))
        XCTAssertEqual(found[2].request, EPUBTextRevealRequest(text: "fox", occurrence: 0))

        var matchCase = DocumentFindOptions()
        matchCase.matchCase = true
        let exact = try XCTUnwrap(DocumentSearchPattern("fox", options: matchCase))
        XCTAssertEqual(EPUBChapterText.matches(of: exact, inChapters: chapters).map(\.chapter), [0, 3])
        XCTAssertEqual(EPUBChapterText.matches(of: anyCase, inChapters: chapters, limit: 2).count, 2)
    }
}
