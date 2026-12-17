import PDFKit
@testable import PreviewCore
@testable import PreviewMarkdown
import XCTest

final class MarkdownPDFExportTests: XCTestCase {
    func testTitleResolutionAndDuplicateH1Removal() {
        let mdWithMatchingH1 = """
        ---
        title: Ignored Frontmatter
        ---

        # Quarterly Notes

        Body paragraph with text.
        """
        XCTAssertEqual(MarkdownPDFExporter.extractFirstH1(from: mdWithMatchingH1), "Quarterly Notes")

        var options = MarkdownPDFExportOptions.default
        options.includeTitle = true
        options.titleSource = .fileName
        let fromFileName = MarkdownPDFExporter.resolveDocumentTitle(
            markdown: mdWithMatchingH1,
            fileName: "Quarterly Notes.md",
            options: options
        )
        XCTAssertEqual(fromFileName.title, "Quarterly Notes")
        XCTAssertTrue(fromFileName.stripLeadingH1)

        options.titleSource = .firstHeading
        let fromHeading = MarkdownPDFExporter.resolveDocumentTitle(
            markdown: mdWithMatchingH1,
            fileName: "Random.md",
            options: options
        )
        XCTAssertEqual(fromHeading.title, "Quarterly Notes")
        XCTAssertTrue(fromHeading.stripLeadingH1)

        options.includeTitle = false
        let disabled = MarkdownPDFExporter.resolveDocumentTitle(
            markdown: mdWithMatchingH1,
            fileName: "Quarterly Notes.md",
            options: options
        )
        XCTAssertEqual(disabled.title, "")
        XCTAssertFalse(disabled.stripLeadingH1)
    }

    func testPrintHTMLAppliesThemeCodeWrapFootnotesAndRoundedTables() {
        let md = """
        # My Guide

        Check [Example](https://example.com/docs) and [Another](https://openai.com).

        | Col A | Col B |
        | --- | --- |
        | 1 | 2 |

        ```swift
        let longLine = "https://should-not-become-a-footnote.example"
        ```
        """
        var options = MarkdownPDFExportOptions.default
        options.titleSource = .firstHeading
        options.theme = .printFriendly
        options.wrapCodeLines = true
        options.showURLsAsFootnotes = true

        let html = MarkdownPDFExporter.renderPrintHTML(
            markdown: md,
            fileName: "Guide.md",
            options: options
        )

        XCTAssertTrue(html.contains("<header class=\"print-doc-title\"><h1>My Guide</h1></header>"))
        // Should not duplicate H1 in body when stripped cleanly.
        let h1Count = html.components(separatedBy: "<h1>").count - 1
        XCTAssertEqual(h1Count, 1)
        XCTAssertTrue(html.contains("border-radius: 8px"))
        XCTAssertTrue(html.contains("break-inside: avoid"))
        XCTAssertTrue(html.contains("white-space: pre-wrap"))
        XCTAssertTrue(html.contains("<sup class=\"url-footnote-ref\">[1]</sup>"))
        XCTAssertTrue(html.contains("<section class=\"url-footnotes\">"))
        XCTAssertTrue(html.contains("https://example.com/docs"))
        XCTAssertFalse(html.contains("should-not-become-a-footnote.example</a></li>"))
        XCTAssertTrue(html.contains("default-src 'none'"))
    }

    @MainActor
    func testGeneratePDFDataProducesSelectablePaginatedLetterAndA4PDFs() async throws {
        let markdown = """
        # Export Verification

        First paragraph with **searchable** vector text and [a link](https://example.org).

        | Column One | Column Two | Column Three | Column Four |
        | --- | --- | --- | --- |
        | Alpha | Beta | Gamma | Delta |
        | Value 1 | Value 2 | Value 3 | Value 4 |

        ```
        print("Wrapped code block line")
        ```
        """

        var letterOptions = MarkdownPDFExportOptions.default
        letterOptions.paperSize = .letter
        letterOptions.metadataTitle = "Export Title"
        letterOptions.metadataAuthor = "Test Author"

        let letterData = try await MarkdownPDFExporter.generatePDFData(
            markdown: markdown,
            fileName: "Export Verification.md",
            options: letterOptions
        )
        let letterDoc = try XCTUnwrap(PDFDocument(data: letterData))
        XCTAssertGreaterThanOrEqual(letterDoc.pageCount, 1)
        let letterBounds = try XCTUnwrap(letterDoc.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(letterBounds.width, 612, accuracy: 2.0)
        XCTAssertEqual(letterBounds.height, 792, accuracy: 2.0)

        let pageText = try XCTUnwrap(letterDoc.page(at: 0)?.string)
        XCTAssertTrue(pageText.contains("searchable"))
        XCTAssertEqual(letterDoc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "Export Title")
        XCTAssertEqual(letterDoc.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String, "Test Author")

        var a4Options = letterOptions
        a4Options.paperSize = .a4
        let a4Data = try await MarkdownPDFExporter.generatePDFData(
            markdown: markdown,
            fileName: "Export Verification.md",
            options: a4Options
        )
        let a4Doc = try XCTUnwrap(PDFDocument(data: a4Data))
        let a4Bounds = try XCTUnwrap(a4Doc.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(a4Bounds.width, 595.28, accuracy: 2.0)
        XCTAssertEqual(a4Bounds.height, 841.89, accuracy: 2.0)

        // Lossless Markdown metadata round-trip
        let tmpPDF = FileManager.default.temporaryDirectory.appendingPathComponent("md-roundtrip-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpPDF) }
        try letterData.write(to: tmpPDF)
        XCTAssertEqual(try MarkdownPDFConversion.markdown(from: tmpPDF), markdown)
    }
}
