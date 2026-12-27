import XCTest
import PreviewCore
@testable import PreviewMarkdown

final class MarkdownTranslationTests: XCTestCase {
    /// Writes every passage back after changing its words.
    private func rewrite(_ source: String, _ change: (String) -> String = { $0 }) -> String {
        let translation = MarkdownTranslation(source)
        let result = NSMutableString(string: source)
        for (index, segment) in translation.segments.enumerated().reversed() {
            let runs = segment.runs.map { TranslationRun($0.isKept ? $0.text : change($0.text), style: $0.style, isKept: $0.isKept) }
            result.replaceCharacters(in: segment.range, with: translation.replacement(for: index, runs: runs))
        }
        return result as String
    }

    private func passages(_ source: String) -> [String] { MarkdownTranslation(source).segments.map(\.runs.text) }

    func testWritingTheSameWordsBackChangesNothing() {
        let source = """
        ---
        title: Storm notes
        ---
        # The **old** lighthouse ##

        A *quiet* harbor with `code`, $x^2$, [[Other note|a note]], and [a link](https://example.com/a_(b)).

        - [ ] Buy rope #todo
        - Second item[^1]
          1. Nested ~~old~~ ==new== item

        > [!note] Read this
        > Quoted text.

        | Name | Use |
        |------|:---:|
        | Rope | **Tie** a boat |

        ```swift
        let word = "stay"
        ```

        $$
        a + b
        $$

        <!-- hidden words -->

        [^1]: A footnote.
        [ref]: https://example.com "Title"
        """
        XCTAssertEqual(rewrite(source), source)
    }

    func testCodeFormulasPropertiesAndCommentsAreNotTranslated() {
        let source = "---\ntitle: Keep\n---\nHello `keep` and $keep$.\n\n```\nkeep\n```\n\n$$\nkeep\n$$\n\n<!-- keep -->\n"
        let result = rewrite(source) { $0.uppercased() }
        XCTAssertEqual(result, "---\ntitle: Keep\n---\nHELLO `keep` AND $keep$.\n\n```\nkeep\n```\n\n$$\nkeep\n$$\n\n<!-- keep -->\n")
    }

    func testMarksBeforeTheWordsStay() {
        XCTAssertEqual(passages("## Title\n- [x] Done\n3. Third\n> Quote\n"), ["Title", "Done", "Third", "Quote"])
        XCTAssertEqual(rewrite("- [x] Done ^block1\n") { $0.uppercased() }, "- [x] DONE ^block1\n")
    }

    func testTableCellsAreSeparateAndKeepTheirBars() {
        XCTAssertEqual(passages("| One | Two |\n|---|---|\n| Three | 4 |\n"), ["One", "Two", "Three"])
        XCTAssertEqual(rewrite("| One | Two |\n|---|---|\n") { $0 == "One" ? "a|b" : $0 }, "| a\\|b | Two |\n|---|---|\n")
    }

    func testLinesBrokenToFitAWidthAreOnePassage() {
        let wrapped = "The keeper climbed the stairs every evening before the sun\nwent down and lit the lamp for the boats that were still out\nat sea.\n"
        XCTAssertEqual(passages(wrapped).count, 1)
        XCTAssertEqual(passages("Rope\nLamp\nOil\n"), ["Rope", "Lamp", "Oil"])
    }

    func testALineWithOnlyATagIsNotPartOfTheSentenceAboveIt() {
        let source = "<p>\n  The keeper climbed the stairs every evening before the sun\n</p>\nOne<br>\nTwo\n"
        XCTAssertEqual(rewrite(source), source)
        XCTAssertEqual(passages(source), ["The keeper climbed the stairs every evening before the sun", "One<br>", "Two"])
    }

    func testBoldStillCountsInChinese() {
        let translation = MarkdownTranslation("**Note:** tidy up")
        let text = translation.replacement(for: 0, runs: [TranslationRun("注意：", style: 0), TranslationRun("整理")])
        XCTAssertEqual(text, "**注意**：整理")
        XCTAssertEqual(MarkdownStructure.parse(text).emphasis.count, 1)
    }

    func testSpacesInsideAMarkMoveOutside() {
        let translation = MarkdownTranslation("the **late frosts** came")
        let text = translation.replacement(for: 0, runs: [TranslationRun("las "), TranslationRun("heladas ", style: 0), TranslationRun("llegaron")])
        XCTAssertEqual(text, "las **heladas** llegaron")
    }

    func testSpacesInsideALinkOrAHighlightMoveOutside() {
        let translation = MarkdownTranslation("see [the guide](a.md) and ==rope== now")
        let text = translation.replacement(for: 0, runs: [
            TranslationRun("lee"), TranslationRun(" la guía ", style: 0), TranslationRun("y "), TranslationRun("cuerda ", style: 1), TranslationRun("ya")
        ])
        XCTAssertEqual(text, "lee [la guía](a.md) y ==cuerda== ya")
    }

    func testABracketWrittenTwiceBeforeAFootnoteIsDropped() {
        let source = [TranslationRun("the horn."), TranslationRun("[^1]", isKept: true)]
        XCTAssertEqual(source.matched(with: [TranslationRun("la bocina.[[^1]")])?.text, "la bocina.[^1]")
    }

    func testTranslatedWordsNeverBecomeFormatting() {
        let translation = MarkdownTranslation("Words")
        for text in ["# not a heading", "- not a list", "1. not a list", "> not a quote", "a *b* c", "`d`"] {
            let written = translation.replacement(for: 0, runs: [TranslationRun(text)])
            XCTAssertTrue(written.contains("\\"), written)
            XCTAssertTrue(MarkdownStructure.parse(written).emphasis.isEmpty, written)
        }
    }

    func testKeptTextIsFoundWhereTheTranslatorMisplacedIt() {
        let source = [TranslationRun("Run "), TranslationRun("swift build", isKept: true), TranslationRun(" now")]
        let shifted = [TranslationRun("Ejecuta"), TranslationRun(" swift buil", isKept: true), TranslationRun("d ahora")]
        XCTAssertEqual(source.matched(with: shifted)?.filter(\.isKept).map(\.text), ["swift build"])
        XCTAssertNil(source.matched(with: [TranslationRun("Ejecuta ahora")]))
    }

    func testWritingBackTheProjectsOwnNotesKeepsTheirWords() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["README.md", "CHANGELOG.md", "Architecture.md", "CONTRIBUTING.md"] {
            let source = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            let result = rewrite(source)
            // Lines broken to fit a width are joined, so only the spaces between words may differ.
            let old = source.split(whereSeparator: \.isWhitespace), new = result.split(whereSeparator: \.isWhitespace)
            XCTAssertEqual(old.count, new.count, name)
            for (before, after) in zip(old, new) where before != after { XCTFail("\(name): \(before) became \(after)") }
            XCTAssertEqual(result.components(separatedBy: "\n\n").count, source.components(separatedBy: "\n\n").count, name)
        }
    }

    func testWindowsLineEndingsAndEmptyNotes() {
        XCTAssertEqual(rewrite("# One\r\n\r\nTwo **three**\r\n"), "# One\r\n\r\nTwo **three**\r\n")
        XCTAssertTrue(passages("").isEmpty)
        XCTAssertTrue(passages("\n\n---\n").isEmpty)
    }

    func testCodeInAQuoteAndAFenceLeftOpenAreNotTranslated() {
        let quoted = "> Read this\n> ```swift\n> let word = \"stay\"\n> ```\n> And this\n"
        XCTAssertEqual(passages(quoted), ["Read this", "And this"])
        XCTAssertEqual(rewrite(quoted) { $0.uppercased() }, "> READ THIS\n> ```swift\n> let word = \"stay\"\n> ```\n> AND THIS\n")
        XCTAssertEqual(passages("Words\n\n```\nlet word = 1\n"), ["Words"])
    }

    func testASecondParagraphOfAListItemIsTranslatedWithItsFormatting() {
        let source = "1. Fill the can.\n\n    Use **rain** water.\n\n- One\n\n\tTwo `keep`\n\n          code = 1\n\nText\n\n    code = 2\n"
        XCTAssertEqual(passages(source), ["Fill the can.", "Use rain water.", "One", "Two `keep`", "Text"])
        XCTAssertEqual(rewrite(source), source)
    }

    func testAPriceBesideAFormulaIsNotReadAsOne() {
        XCTAssertEqual(rewrite("It costs \\$5 ($x$ each)"), "It costs \\$5 ($x$ each)")
    }

    func testAddressesEndWhereChineseTextGoesOn() {
        let runs = MarkdownTranslation("详见https://example.com/a，然后写信给keeper@example.com。").segments[0].runs
        XCTAssertEqual(runs.filter(\.isKept).map(\.text), ["https://example.com/a", "keeper@example.com"])
        XCTAssertEqual(rewrite("Ask [us](mailto:a@b.com) or <c@d.com>"), "Ask [us](mailto:a@b.com) or <c@d.com>")
    }

    func testLinksToHeadingsFollowTheTranslatedHeadings() {
        let original = """
        [Water](#watering-cans) [again](#Watering%20Cans) [[#Watering Cans|see]] <a href="#watering-cans">x</a> `[a](#watering-cans)` [other](#nowhere)

        ## Watering Cans
        ## Tools
        ## Tools

        [Second](#tools-1) [File](b.md#tools)

        [ref]: #tools
        """
        let translated = original.replacingOccurrences(of: "## Watering Cans", with: "## Regaderas de **agua**")
            .replacingOccurrences(of: "## Tools", with: "## Útiles")
        XCTAssertEqual(MarkdownTranslation.relinkingHeadings(in: translated, from: original), """
        [Water](#regaderas-de-agua) [again](#regaderas-de-agua) [[#Regaderas de **agua**|see]] <a href="#regaderas-de-agua">x</a> `[a](#watering-cans)` [other](#nowhere)

        ## Regaderas de **agua**
        ## Útiles
        ## Útiles

        [Second](#útiles-1) [File](b.md#tools)

        [ref]: #útiles
        """)
    }

    func testAnAddressKeepsItsItalicsAndEndsWithItsCell() {
        XCTAssertEqual(rewrite("Write to _keeper@example.com_ or __keeper@example.com__"), "Write to *keeper@example.com* or **keeper@example.com**")
        XCTAssertEqual(
            rewrite("|Site|Name|Other|\n|-|-|-|\n|www.example.com|Tools|www.example.org|\n") { $0.uppercased() },
            "|SITE|NAME|OTHER|\n|-|-|-|\n|www.example.com|TOOLS|www.example.org|\n"
        )
    }

    func testLinksToHeadingsAreReplacedWholeOrNotAtAll() {
        let original = """
        ## Tools
        ## Tools and tips
        ## Summary
        ## Utilities
        ## Don't (ever)

        [tips](<#Tools and tips>) [never](#Don't%20(ever)) [[#^summary]] [[#Utilities]] [[#Tools|x]] [no](#tools-and)

        | A | B |
        | - | - |
        | [[#Tools\\|see tools]] | x |
        """
        let headings = ["## Tools and tips": "## Útiles y consejos", "## Tools": "## Útiles", "## Summary": "## Resumen",
                        "## Utilities": "## Útiles", "## Don't (ever)": "## Nunca"]
        let translated = original.components(separatedBy: "\n").map { headings[$0] ?? $0 }.joined(separator: "\n")
        XCTAssertEqual(MarkdownTranslation.relinkingHeadings(in: translated, from: original), """
        ## Útiles
        ## Útiles y consejos
        ## Resumen
        ## Útiles
        ## Nunca

        [tips](<#útiles-y-consejos>) [never](#nunca) [[#^summary]] [[#útiles-1]] [[#Útiles|x]] [no](#tools-and)

        | A | B |
        | - | - |
        | [[#Útiles\\|see tools]] | x |
        """)
    }

    func testFormattingRightAfterAWideAddressStillCounts() {
        let address = "https://ja.wikipedia.org/wiki/東京"
        for source in ["詳細は **\(address)**を参照", "詳細は ~~\(address)~~を参照", "詳細は [\(address)](\(address))を参照", "詳細は `\(address)`を参照"] {
            XCTAssertEqual(rewrite(source), source)
            XCTAssertEqual(MarkdownTranslation(source).segments[0].runs.last?.text, "を参照", source)
        }
    }

    func testCodeAndFormulasThatHoldABarStayAsTheyAre() {
        for cell in ["`ls | grep files`", "$P(A|B)$", "[[Note|label]]", "[[Note\\|label]]"] {
            let source = "| A | B |\n| - | - |\n| \(cell) | lists files |\n"
            XCTAssertEqual(rewrite(source) { $0.uppercased() }, source.replacingOccurrences(of: "lists files", with: "LISTS FILES"), cell)
        }
    }
}
