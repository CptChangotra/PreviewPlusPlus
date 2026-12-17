import AppKit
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
            fileName: "Quarterly Notes.MDOWN",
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

    func testPrintHTMLUsesOnlyTheConfiguredTitle() {
        let markdown = "# Quarterly Notes\n\nBody text."
        let fileName = "Quarterly Notes.md"
        let html = MarkdownPDFExporter.renderPrintHTML(markdown: markdown, fileName: fileName)
        XCTAssertEqual(html.components(separatedBy: "<h1").count - 1, 1)
        XCTAssertTrue(html.contains("<header class=\"print-doc-title\"><h1>Quarterly Notes</h1></header>"))
        XCTAssertFalse(html.contains("class=\"note-title\""))

        let noTitle = MarkdownPDFExporter.renderPrintHTML(
            markdown: "Body text.",
            fileName: fileName,
            options: MarkdownPDFExportOptions(includeTitle: false)
        )
        XCTAssertFalse(noTitle.contains("<h1"))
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
        let h1Count = html.components(separatedBy: "<h1").count - 1
        XCTAssertEqual(h1Count, 1)
        XCTAssertTrue(html.contains("border-radius: 8px"))
        XCTAssertTrue(html.contains("break-inside: avoid"))
        XCTAssertTrue(html.contains("white-space: pre-wrap"))
        XCTAssertTrue(html.contains("font-size: 11.5px"))
        XCTAssertTrue(html.contains("line-height: 1.42"))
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
        XCTAssertEqual(pageText.components(separatedBy: "Export Verification").count - 1, 1)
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

    @MainActor
    func testPrintKeepsEveryLineOfLongParagraphsAndCodeBlocksIntact() async throws {
        let line = String(repeating: "█", count: 18)
        let lines = [String](repeating: line, count: 140)
        var options = MarkdownPDFExportOptions.default
        options.paperSize = .a5
        options.marginPreset = .narrow
        options.includeTitle = false
        options.showPageNumbers = false
        options.theme = .printFriendly

        let code = lines.joined(separator: "\n")
        let paragraph = lines.joined(separator: "  \n")
        for markdown in ["```\n\(code)\n```", paragraph] {
            let data = try await MarkdownPDFExporter.generatePDFData(
                markdown: markdown,
                fileName: "Long document.md",
                options: options
            )
            let document = try XCTUnwrap(PDFDocument(data: data))
            XCTAssertGreaterThan(document.pageCount, 2)

            // Text extraction can include glyphs outside the clip. Check the drawn pages.
            var lineHeights: [Int] = []
            for index in 0..<document.pageCount {
                let page = try XCTUnwrap(document.page(at: index))
                lineHeights += try darkLineHeights(in: page, x: 70)
            }
            XCTAssertEqual(lineHeights.count, lines.count)
            let fullHeight = try XCTUnwrap(lineHeights.max())
            XCTAssertTrue(lineHeights.allSatisfy { abs($0 - fullHeight) <= 2 })
        }
    }

    @MainActor
    func testPrintFitsWideTablesAndUnwrappedCodeWithinTheMargins() async throws {
        let cells = [String](repeating: "A", count: 34) + ["Ω"]
        let header = "| " + cells.joined(separator: " | ") + " |"
        let separator = "|" + String(repeating: " --- |", count: cells.count)
        let code = String(repeating: "0123456789", count: 20) + " END_OF_CODE"
        let markdown = "\(header)\n\(separator)\n\n```\n\(code)\n```"
        var options = MarkdownPDFExportOptions.default
        options.paperSize = .a5
        options.wrapCodeLines = false
        options.includeTitle = false
        let data = try await MarkdownPDFExporter.generatePDFData(
            markdown: markdown,
            fileName: "Wide content.md",
            options: options
        )
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let rightEdge = options.resolvedPaperSize.width - options.resolvedMarginsPoints.right
        let lastColumn = try XCTUnwrap(document.findString("Ω", withOptions: []).first)
        XCTAssertLessThanOrEqual(lastColumn.bounds(for: page).maxX, rightEdge + 1)
        XCTAssertGreaterThan(lastColumn.bounds(for: page).width, 0)
        let marker = try XCTUnwrap(document.findString("END_OF_CODE", withOptions: []).first)
        XCTAssertLessThanOrEqual(marker.bounds(for: page).maxX, rightEdge + 1)
        XCTAssertGreaterThan(marker.bounds(for: page).width, 0)
    }

    @MainActor
    func testPrintHeaderAndPageNumberAreDrawnInsidePaperMargins() async throws {
        var options = MarkdownPDFExportOptions.default
        options.marginPreset = .narrow
        options.includeTitle = false
        options.metadataTitle = "Running header"
        options.showHeaderWithTitle = true
        let data = try await MarkdownPDFExporter.generatePDFData(
            markdown: "Short note.",
            fileName: "Note.md",
            options: options
        )
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let footer = try XCTUnwrap(document.findString("1 / 1", withOptions: []).first).bounds(for: page)
        let header = try XCTUnwrap(document.findString("Running header", withOptions: []).first).bounds(for: page)
        XCTAssertGreaterThan(footer.minY, 0)
        XCTAssertLessThan(footer.maxY, options.resolvedMarginsPoints.bottom)
        XCTAssertGreaterThan(header.minY, options.resolvedPaperSize.height - options.resolvedMarginsPoints.top)
        XCTAssertLessThan(header.maxY, options.resolvedPaperSize.height)
    }

    @MainActor
    func testNativePrintOperationUsesThePreviewPaperAndOrientation() async throws {
        var options = MarkdownPDFExportOptions.default
        options.paperSize = .a4
        options.orientation = .landscape
        let data = try await MarkdownPDFExporter.generatePDFData(
            markdown: "Print this note.",
            fileName: "Note.md",
            options: options
        )
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let operation = try XCTUnwrap(MarkdownPrintSheetView.makePrintOperation(
            document: document, options: options, fileName: "Note.md"
        ))

        let printInfo = operation.printInfo
        let pageSize = page.bounds(for: .mediaBox).size
        XCTAssertTrue(operation.showsPrintPanel)
        XCTAssertEqual(operation.jobTitle, "Note")
        XCTAssertEqual(printInfo.orientation, .landscape)
        XCTAssertEqual(printInfo.paperSize.width, pageSize.width, accuracy: 1)
        XCTAssertEqual(printInfo.paperSize.height, pageSize.height, accuracy: 1)
        XCTAssertEqual(printInfo.topMargin, 0)
        XCTAssertEqual(printInfo.bottomMargin, 0)
        XCTAssertEqual(printInfo.leftMargin, 0)
        XCTAssertEqual(printInfo.rightMargin, 0)
    }

    private func darkLineHeights(in page: PDFPage, x: CGFloat) throws -> [Int] {
        let scale = 3
        let bounds = page.bounds(for: .mediaBox)
        let width = Int(ceil(bounds.width * CGFloat(scale)))
        let height = Int(ceil(bounds.height * CGFloat(scale)))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        page.draw(with: .mediaBox, to: context)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let start = Int(x * CGFloat(scale))
        var lines: [Int] = []
        var darkRows = 0
        for row in 0...height {
            if row < height, (start..<(start + 18)).contains(where: { pixels[row * context.bytesPerRow + $0] < 80 }) {
                darkRows += 1
            } else if darkRows > 0 {
                lines.append(darkRows)
                darkRows = 0
            }
        }
        return lines
    }
}
