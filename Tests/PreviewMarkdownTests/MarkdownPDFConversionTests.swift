import AppKit
import XCTest
@testable import PreviewMarkdown

final class MarkdownPDFConversionTests: XCTestCase {
    @MainActor
    func testPrintPDFAndImportPreservesExactSource() async throws {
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
        let data = try await MarkdownPDFExporter.generatePDFData(markdown: markdown, fileName: "Algebra.md")
        try data.write(to: destination)
        XCTAssertEqual(try MarkdownPDFConversion.markdown(from: destination), markdown)
    }
}
