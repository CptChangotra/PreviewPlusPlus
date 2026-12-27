import AppKit
@testable import PreviewCore
import XCTest

final class DocumentTranslationTests: XCTestCase {
    private func passages(_ source: String) -> [String] { PlainTextTranslation(source).segments.map(\.runs.text) }

    func testPlainTextKeepsBulletsIndentsAndColumnsOutOfThePassages() {
        XCTAssertEqual(passages("  - Rope\n  2. Lamp oil\n\nName\tUse\nBoat     Fishing\n42\n"), ["Rope", "Lamp oil", "Name", "Use", "Boat", "Fishing"])
    }

    func testPlainTextJoinsOnlyLinesBrokenToFitAWidth() {
        let wrapped = "The keeper climbed the stairs every evening before the sun\nwent down and lit the lamp for the boats that were still out\nat sea."
        XCTAssertEqual(passages(wrapped), [wrapped.replacingOccurrences(of: "\n", with: " ")])
        XCTAssertEqual(passages("12 Harbor Road\nPort Ellis\nMaine"), ["12 Harbor Road", "Port Ellis", "Maine"])
    }

    func testPlainTextKeepsAddresses() {
        let runs = PlainTextTranslation("Write to keeper@example.com or see https://example.com/a.").segments[0].runs
        XCTAssertEqual(runs.filter(\.isKept).map(\.text), ["keeper@example.com", "https://example.com/a"])
    }

    func testRichTextGivesTranslatedWordsTheLookOfTheOriginal() {
        let plain = NSFont.systemFont(ofSize: 12), bold = NSFont.boldSystemFont(ofSize: 12)
        let source = NSMutableAttributedString(string: "•\tThe late frosts came early\nSecond line", attributes: [.font: plain])
        source.addAttribute(.font, value: bold, range: (source.string as NSString).range(of: "late frosts"))
        let translation = RichTextTranslation(source)
        XCTAssertEqual(translation.segments.map(\.runs.text), ["The late frosts came early", "Second line"])
        XCTAssertEqual(translation.segments[0].runs.map(\.style), [nil, 1, nil])

        let text = translation.replacement(for: 0, runs: [TranslationRun("Las "), TranslationRun("heladas ", style: 1), TranslationRun("llegaron")])
        XCTAssertEqual(text.string, "Las heladas llegaron")
        var range = NSRange()
        XCTAssertEqual(text.attribute(.font, at: 5, effectiveRange: &range) as? NSFont, bold)
        XCTAssertEqual((text.string as NSString).substring(with: range), "heladas")
    }

    func testAKeptLetterIsNotFoundInsideAWord() {
        let source = [TranslationRun("Set "), TranslationRun("a", isKept: true), TranslationRun(" first")]
        let result = source.matched(with: [TranslationRun("Pon la casa a cero")])
        XCTAssertEqual(result?.map(\.text), ["Pon la casa ", "a", " cero"])
        XCTAssertNil(source.matched(with: [TranslationRun("Pon la casa")]))
    }

    func testAddressesEndWhereChineseOrKoreanTextGoesOn() {
        for (source, kept) in [
            ("详见https://example.com，然后继续阅读下面的说明。", ["https://example.com"]),
            ("请访问www.example.com/guide查看说明", ["www.example.com/guide"]),
            ("写信给keeper@example.com询问", ["keeper@example.com"]),
            ("https://example.com를 보세요", ["https://example.com"])
        ] {
            let runs = PlainTextTranslation(source).segments[0].runs
            XCTAssertEqual(runs.filter(\.isKept).map(\.text), kept)
            XCTAssertEqual(runs.text, source)
        }
    }

    func testRichTextKeepsAddresses() {
        let source = NSMutableAttributedString(
            string: "Write to keeper@example.com or see https://example.com/a.", attributes: [.font: NSFont.systemFont(ofSize: 12)]
        )
        source.addAttribute(.underlineStyle, value: 1, range: (source.string as NSString).range(of: "see https://example.com/a"))
        let runs = RichTextTranslation(source).segments[0].runs
        XCTAssertEqual(runs.filter(\.isKept).map(\.text), ["keeper@example.com", "https://example.com/a"])
        XCTAssertEqual(runs.filter(\.isKept).map(\.style), [nil, 1])
        XCTAssertEqual(runs.text, source.string)
    }

    func testKeptTextIsFoundWithAKoreanEndingRightAfterIt() {
        let source = [TranslationRun("Run "), TranslationRun("config", isKept: true), TranslationRun(" first")]
        let result = source.matched(with: [TranslationRun("먼저 config를 실행하세요")])
        XCTAssertEqual(result?.map(\.text), ["먼저 ", "config", "를 실행하세요"])
        XCTAssertNil(source.matched(with: [TranslationRun("Lee configuration")]))
    }

    func testAddressesKeepLettersOfOtherLanguages() {
        for (source, kept) in [
            ("詳しくは https://ja.wikipedia.org/wiki/東京 を参照", ["https://ja.wikipedia.org/wiki/東京"]),
            ("(https://ja.wikipedia.org/wiki/東京_(曖昧さ回避))を参照", ["https://ja.wikipedia.org/wiki/東京_(曖昧さ回避)"]),
            ("https://zh.wikipedia.org/wiki/香港，然后继续", ["https://zh.wikipedia.org/wiki/香港"]),
            ("请访问https://example.com/查看说明", ["https://example.com/"]),
            ("Write to josé@example.com or info@bücher.de", ["josé@example.com", "info@bücher.de"]),
            ("Nothing at https:// here", [])
        ] {
            let runs = PlainTextTranslation(source).segments[0].runs
            XCTAssertEqual(runs.filter(\.isKept).map(\.text), kept)
            XCTAssertEqual(runs.text, source)
        }
    }
}
