@testable import PreviewAI
import XCTest

final class AskPromptTests: XCTestCase {
    func testNamesTheSourceAndLeavesRoomForTheQuestion() throws {
        let prompt = try XCTUnwrap(AskPrompt(excerpt: "\n Cells divide. \n", fileName: "Biology.pdf", location: "page 12"))
        XCTAssertEqual(prompt.text, "From \"Biology.pdf\", page 12:\n\n\"\"\"\nCells divide.\n\"\"\"\n\nMy question: ")
        XCTAssertNil(prompt.cutDescription)
        let whole = try XCTUnwrap(AskPrompt(excerpt: "a", fileName: "Notes.md"))
        XCTAssertTrue(whole.text.hasPrefix("From \"Notes.md\":\n"))
    }

    func testEmptyTextHasNoPrompt() {
        XCTAssertNil(AskPrompt(excerpt: " \n\t", fileName: "Scan.pdf", location: "page 1"))
    }

    func testCapIsExactAndSaysSo() throws {
        let limit = AskPrompt.characterLimit
        let exact = try XCTUnwrap(AskPrompt(excerpt: String(repeating: "x", count: limit), fileName: "A.pdf"))
        XCTAssertNil(exact.cutDescription)
        let long = try XCTUnwrap(AskPrompt(excerpt: String(repeating: "x", count: limit + 1), fileName: "A.pdf"))
        XCTAssertEqual(long.cutDescription, "the first 40,000 characters")
        XCTAssertTrue(long.text.contains("(This is only the first 40,000 characters.)"))
        XCTAssertEqual(long.text.filter { $0 == "x" }.count, limit)
    }

    func testQuotesAndUnicodeSurviveAndAreNeverSplit() throws {
        let text = "He said \"\"\"hi\"\"\" — naïve 日本 👩‍👩‍👧"
        XCTAssertTrue(try XCTUnwrap(AskPrompt(excerpt: text, fileName: "Ünï \"x\".pdf")).text.contains(text))
        let cut = try XCTUnwrap(AskPrompt(excerpt: "👩‍👩‍👧👩‍👩‍👧", fileName: "A.pdf", limit: 1))
        XCTAssertTrue(cut.text.contains("\"\"\"\n👩‍👩‍👧\n\"\"\""))
    }

    func testProviderURLsCarryNothing() {
        for provider in AskProvider.allCases {
            XCTAssertEqual(provider.url.scheme, "https")
            XCTAssertNil(provider.url.query)
            XCTAssertNil(provider.url.fragment)
        }
    }

    func testSelectionComesAfterItsContext() throws {
        let prompt = try XCTUnwrap(AskPrompt(
            excerpt: "Before. Cells divide. After.", fileName: "B.pdf", location: "all 3 pages", position: "page 2",
            selection: "Cells divide.", selectionLocation: "page 2"
        ))
        XCTAssertTrue(prompt.hasSelection)
        XCTAssertEqual(prompt.text, """
            From "B.pdf", all 3 pages:

            \"""
            Before. Cells divide. After.
            \"""

            I am asking about this part, from page 2:

            \"""
            Cells divide.
            \"""

            My question:\u{20}
            """)
        let reading = try XCTUnwrap(AskPrompt(excerpt: "Text", fileName: "B.pdf", position: "page 2"))
        XCTAssertTrue(reading.text.hasSuffix("I am on page 2.\n\nMy question: "))
    }

    func testLongFileKeepsTheTextAroundTheSelection() throws {
        let text = String(repeating: "a", count: 500) + "NEEDLE" + String(repeating: "b", count: 500)
        let prompt = try XCTUnwrap(AskPrompt(excerpt: text, fileName: "N.md", selection: "NEEDLE", limit: 106))
        XCTAssertTrue(prompt.text.contains("aNEEDLEb"))
        XCTAssertTrue(prompt.text.contains("only part of the file"))
        let end = try XCTUnwrap(AskPrompt(excerpt: String(repeating: "a", count: 500) + "NEEDLE", fileName: "N.md", selection: "NEEDLE", limit: 106))
        XCTAssertTrue(end.text.contains(String(repeating: "a", count: 94) + "NEEDLE\n"), "Uses all its room near the end")
    }

    func testLongSelectionStandsAlone() throws {
        let selection = String(repeating: "s", count: 60)
        XCTAssertNil(AskPrompt.contextLimit(beside: selection, limit: 100))
        let prompt = try XCTUnwrap(AskPrompt(excerpt: "", fileName: "N.pdf", position: "page 1", selection: selection, selectionLocation: "pages 1–2", limit: 100))
        XCTAssertFalse(prompt.hasSelection)
        XCTAssertTrue(prompt.text.hasPrefix("From \"N.pdf\", pages 1–2:"))
        XCTAssertFalse(prompt.text.contains("I am on"))
    }
}
