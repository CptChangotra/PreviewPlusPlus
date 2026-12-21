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

    func testLineSeparatesNumbersFromTextOnlyWhileNumbersShow() throws {
        let view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        view.appearance = NSAppearance(named: .aqua)
        view.backgroundColor = .white
        view.textContainerInset = NSSize(width: MarkdownNSTextView.gutterInset, height: 24)
        view.string = "One\nTwo\nThree\n"

        /// How many rows differ from the background where the line belongs.
        func markedRows() throws -> Int {
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
            let x = Int((view.textContainerOrigin.x - MarkdownNSTextView.gutterLineInset + 0.5) * scale)
            let background = try XCTUnwrap(bitmap.colorAt(x: x, y: bitmap.pixelsHigh - 1))
            return (0..<bitmap.pixelsHigh).count { bitmap.colorAt(x: x, y: $0) != background }
        }
        XCTAssertEqual(try markedRows(), 0)
        for numbers in [MarkdownLineNumbers.absolute, .hybrid] {
            view.lineNumbers = numbers
            XCTAssertGreaterThan(try markedRows(), 40, "The line runs beside the text")
        }
        view.isEditable = false
        XCTAssertEqual(try markedRows(), 0, "Reading view has no numbers and no line")
    }
}
