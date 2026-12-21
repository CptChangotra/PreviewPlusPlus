import AppKit
@testable import PreviewMarkdown
import XCTest

@MainActor
final class MarkdownGutterTests: XCTestCase {
    func testLineNumbersIgnoreTheHeadingAtTheTopOfTheFile() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MarkdownGutterTests"))
        defer { defaults.removePersistentDomain(forName: "MarkdownGutterTests") }
        defaults.set(MarkdownLineNumbers.absolute.rawValue, forKey: MarkdownLineNumbers.key)
        defaults.set(20.0, forKey: MarkdownStyle.sizeKey)
        let style = MarkdownStyle(defaults: defaults)

        let view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        view.string = "# Heading\nBody"
        view.applyEditorOptions(style)
        view.textStorage?.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 40), range: NSRange(location: 0, length: 9))
        XCTAssertEqual(view.font?.pointSize, 40, "AppKit reports the heading's font before the first click")
        XCTAssertEqual(view.lineNumberSize, 14)

        view.setSelectedRange(NSRange(location: 12, length: 0))
        XCTAssertEqual(view.lineNumberSize, 14)
    }
}
