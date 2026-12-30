import AppKit
@testable import PreviewMarkdown
import XCTest

final class MarkdownSlidesTests: XCTestCase {
    func testRulesSplitSlidesButHeadingsUnderlinedWithDashesDoNot() {
        let note = "---\ntitle: Talk\n---\n# One\n\n---\n\nTitle\n---\ntext\n\n---\n\n---\n\nLast"
        XCTAssertEqual(MarkdownSlides.split(note), ["# One", "Title\n---\ntext", "Last"])
    }

    func testCodeMathAndCommentsAreLeftWhole() {
        let code = "```yaml\n\n---\n# not a heading\n```"
        XCTAssertEqual(MarkdownSlides.split("\(code)\n\n---\n\nNext"), [code, "Next"])
        XCTAssertEqual(MarkdownSlides.split("$$\na\n\n---\n$$\n\n---\n\nNext").count, 2)
        XCTAssertFalse(MarkdownSlides.split("Shown %%my speaker notes%%\n\n---\n\nNext")[0].contains("speaker"))
    }

    func testHeadingsMakeSlidesWithoutRules() {
        XCTAssertEqual(MarkdownSlides.split("Intro\n\n# A\n\n### Part\n\n## B"), ["Intro", "# A\n\n### Part", "## B"])
        XCTAssertEqual(MarkdownSlides.split("Only text"), ["Only text"])
        XCTAssertEqual(MarkdownSlides.split(" \n\n"), [])
    }

    func testEachSlideKeepsTheFootnotesAndAddressesItUses() {
        let slides = MarkdownSlides.split("One[^a]\n\n---\n\n[Site][s]\n\n---\n\nThree\n\n[^a]: Note\n[s]: https://example.com")
        XCTAssertEqual(slides, ["One[^a]\n\n[^a]: Note", "[Site][s]\n\n[s]: https://example.com", "Three"])
    }

    @MainActor
    func testSlidesTurnAndLongOnesShrinkToFit() async throws {
        let long = (1...20).map { "- Point \($0)" }.joined(separator: "\n")
        let view = MarkdownSlidesView(
            markdown: "# One\n\n---\n\n\(long)\n\n---\n\nThree", title: "Talk", context: MarkdownHTMLRenderContext(), imageRoots: nil
        )
        view.frame = NSRect(x: 0, y: 0, width: 1200, height: 750)
        view.layoutSubtreeIfNeeded()
        await view.loading?.value
        XCTAssertEqual(view.count, 3)

        func state() async throws -> [Double] {
            try await Task.sleep(for: .milliseconds(300))
            let result = try await view.webView.evaluateJavaScript("""
            (() => { const s = document.querySelectorAll('.slide')[Math.round(scrollY / innerHeight)];
              return [Math.round(scrollY / innerHeight), s.scrollHeight - s.clientHeight, parseFloat(getComputedStyle(s).fontSize)]; })()
            """)
            return try XCTUnwrap(result as? [Double])
        }
        let first = try await state()
        XCTAssertEqual(first[0], 0)
        view.show(1)
        let second = try await state()
        XCTAssertEqual(second[0], 1)
        XCTAssertLessThanOrEqual(second[1], 1, "the whole list is on the screen")
        XCTAssertLessThan(second[2], first[2])
        view.show(9)
        XCTAssertEqual(view.index, 2, "stays on the last slide")
        view.show(-1)
        XCTAssertEqual(view.index, 0)
    }
}
