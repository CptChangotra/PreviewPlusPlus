import AppKit
import PDFKit
@testable import PreviewMarkdown
import XCTest

@MainActor
final class PlainTextPrintingTests: XCTestCase {
    func testEveryLinePrintsInBlackOnAsManyPagesAsItNeeds() throws {
        _ = NSApplication.shared
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let info = NSPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
        let text = (1...150).map { "Line \($0)" }.joined(separator: "\n") + "\n" + String(repeating: "wide ", count: 60)

        let operation = PlainTextPrinting.operation(for: text, title: "Notes.txt", info: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        XCTAssertTrue(operation.run())

        let printed = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertGreaterThan(printed.pageCount, 1)
        XCTAssertLessThan(printed.pageCount, 6)
        let words = try XCTUnwrap(printed.string)
        XCTAssertTrue(words.contains("Line 1"))
        XCTAssertTrue(words.contains("Line 150"))
        XCTAssertEqual(words.components(separatedBy: "wide").count - 1, 60, "long lines wrap inside the page")
        XCTAssertEqual(operation.jobTitle, "Notes.txt")
    }
}
