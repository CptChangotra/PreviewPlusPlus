import AppKit
import XCTest
@testable import PreviewMarkdown

final class MarkdownPDFConversionTests: XCTestCase {
    @MainActor
    func testLocalExportAndImportPreservesExactSource() async throws {
        _ = NSApplication.shared
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: destination) }
        let markdown = #"""
        # Algebra

        - First item
        - Second item

        ```swift
        let n = 2
        ```

        $$\begin{cases} x^2 & x>0 \\ 0 & x\leq 0 \end{cases}$$
        """#
        try await MarkdownEditorController().exportPDF(markdown: markdown, title: "Algebra", baseDirectoryURL: nil, to: destination)
        XCTAssertEqual(try MarkdownPDFConversion.markdown(from: destination), markdown)
    }
}
