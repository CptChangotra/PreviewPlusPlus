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
}
