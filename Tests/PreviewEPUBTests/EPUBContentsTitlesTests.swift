import Foundation
@testable import PreviewEPUB
import XCTest

/// A citation names a chapter by the book's own title, so a title that might belong to another chapter must not be used.
final class EPUBContentsTitlesTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/book", isDirectory: true)

    private func chapterTitle(_ contents: EPUBContentsTitles, _ file: String) -> String? {
        contents.chapterTitle(for: folder.appendingPathComponent(file).path)
    }

    func testNavigationPageNamesOnlyFilesWithOneChapter() {
        let contents = NavHTMLTOCParser.parse(data: Data("""
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
          <nav epub:type="page-list"><ol><li><a href="one.xhtml#p3">iii</a></li><li><a href="five.xhtml#p9">9</a></li></ol></nav>
          <nav epub:type="toc"><ol>
            <li><a href="one.xhtml">Chapter 1: <i>Start</i></a><ol>
              <li><a href="one.xhtml#a">A section</a></li><li><a href="one.xhtml#b">Another section</a></li>
            </ol></li>
            <li><a href="two.xhtml#two">Chapter 2</a></li>
            <li><a href="two.xhtml#three">Chapter 3</a></li>
            <li><a href="four%20b.xhtml">Chapter 4</a></li>
            <li><a href="four%20b.xhtml#top">Chapter 4</a></li>
          </ol></nav>
          <nav epub:type="landmarks"><ol><li><a href="one.xhtml">Start reading</a></li></ol></nav>
        </body></html>
        """.utf8), baseDirectory: folder)
        XCTAssertEqual(chapterTitle(contents, "one.xhtml"), "Chapter 1: Start")
        XCTAssertNil(chapterTitle(contents, "two.xhtml"), "it could be either chapter")
        XCTAssertEqual(chapterTitle(contents, "four b.xhtml"), "Chapter 4", "listed twice under one name")
        XCTAssertNil(chapterTitle(contents, "five.xhtml"), "a page number")
        XCTAssertEqual(contents.titles[folder.appendingPathComponent("two.xhtml").path], "Chapter 2", "the sidebar keeps its title")
        XCTAssertEqual(contents.titles[folder.appendingPathComponent("five.xhtml").path], "9")
    }

    func testOlderContentsFileNamesOnlyFilesWithOneChapter() {
        func point(_ title: String, _ file: String, _ inside: String = "") -> String {
            "<navPoint><navLabel><text>\(title)</text></navLabel><content src=\"\(file)\"/>\(inside)</navPoint>"
        }
        let points = point("Part One", "part.xhtml", point("Chapter 1", "one.xhtml", point("A section", "one.xhtml#a")))
            + point("Map", "map.xhtml") + point("Timeline", "map.xhtml#time")
            + point("Part Two", "both.xhtml", point("Chapter 2", "both.xhtml#two"))
            + point("The end of chapter 2", "late.xhtml") + point("Chapter 3", "late.xhtml#three")
        let contents = NCXTOCParser.parse(data: Data("""
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><docTitle><text>A Book</text></docTitle><navMap>\(points)</navMap>
        <pageList><pageTarget><navLabel><text>12</text></navLabel><content src="five.xhtml"/></pageTarget></pageList></ncx>
        """.utf8), baseDirectory: folder)
        XCTAssertEqual(chapterTitle(contents, "part.xhtml"), "Part One")
        XCTAssertEqual(chapterTitle(contents, "one.xhtml"), "Chapter 1")
        XCTAssertNil(chapterTitle(contents, "map.xhtml"))
        XCTAssertEqual(chapterTitle(contents, "both.xhtml"), "Part Two")
        XCTAssertNil(chapterTitle(contents, "late.xhtml"))
        XCTAssertNil(chapterTitle(contents, "five.xhtml"), "a page number")
        XCTAssertNil(chapterTitle(contents, "unlisted.xhtml"))
    }
}
