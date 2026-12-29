import XCTest
@testable import PreviewCore

final class DocumentSearchTests: XCTestCase {
    func testRelaxedMatchingPreservesOriginalUTF16Range() throws {
        var options = DocumentFindOptions()
        options.relaxed = true
        let text = "📝 Café\t au   lait\nCAFEAULAIT"
        let pattern = try XCTUnwrap(try DocumentSearchPattern("cafe au lait", options: options))
        XCTAssertEqual(pattern.ranges(in: text).map { (text as NSString).substring(with: $0) }, [
            "Café\t au   lait", "CAFEAULAIT"
        ])
        options.wholeWord = true
        let wholeWord = try XCTUnwrap(try DocumentSearchPattern("cafe au lait", options: options))
        XCTAssertEqual(wholeWord.ranges(in: "café au laitier; caféaulait").count, 1)
    }

    func testRegexCaseAndWordOptions() throws {
        var options = DocumentFindOptions()
        options.wholeWord = true
        options.matchCase = true
        options.regularExpression = true
        let text = "sample12 sample123a Sample2 sample9"
        let pattern = try XCTUnwrap(try DocumentSearchPattern(#"sample\d+"#, options: options))
        XCTAssertEqual(pattern.ranges(in: text).map { (text as NSString).substring(with: $0) }, ["sample12", "sample9"])
        XCTAssertThrowsError(try DocumentSearchPattern("[", options: options))
    }

    func testReplacementsKeepWhatWasWritten() throws {
        func replace(_ query: String, _ template: String, in text: String, _ change: (inout DocumentFindOptions) -> Void = { _ in }) throws -> String {
            var options = DocumentFindOptions()
            change(&options)
            let result = NSMutableString(string: text)
            for edit in try XCTUnwrap(DocumentSearchPattern(query, options: options)).replacements(in: text, with: template).reversed() {
                result.replaceCharacters(in: edit.range, with: edit.text)
            }
            return result as String
        }
        XCTAssertEqual(try replace("cat", "dog", in: "Cat, cat 🐈 cat"), "dog, dog 🐈 dog")
        XCTAssertEqual(try replace("cat", "", in: "a cat"), "a ")
        XCTAssertEqual(try replace("cost", "$1\\", in: "cost"), "$1\\", "only a regular expression has groups")
        XCTAssertEqual(try replace(#"(\w+) (\w+)"#, "$2 $1", in: "hello world") { $0.regularExpression = true }, "world hello")
        XCTAssertEqual(
            try replace(#"(cafe) (\w+)"#, "$2 $1", in: "é: Café Zürich!") { $0.regularExpression = true; $0.relaxed = true },
            "é: Zürich Café!", "groups keep their accents"
        )
        XCTAssertEqual(try replace("cafe noir", "tea", in: "Un café  noir.") { $0.relaxed = true }, "Un tea.")
    }
}
