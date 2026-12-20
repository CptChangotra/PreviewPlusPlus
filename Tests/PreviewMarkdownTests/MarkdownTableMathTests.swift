import AppKit
@testable import PreviewMarkdown
import XCTest

@MainActor
final class MarkdownTableMathTests: XCTestCase {
    private func formulas(_ cell: NSAttributedString) -> [NSTextAttachment] {
        var found: [NSTextAttachment] = []
        cell.enumerateAttribute(.attachment, in: NSRange(location: 0, length: cell.length)) { value, _, _ in
            if let value = value as? NSTextAttachment { found.append(value) }
        }
        return found
    }

    func testFormulasInCellsAreRenderedInsteadOfShowingTheirSource() async throws {
        let markdown = #"""
        | Space | Formula |
        |---|---|
        | Sheaf $\mathscr{O}_X$ over **X** | $$\frac{a}{b}$$ |
        | `$\mathscr{O}$` in code | costs $5 |
        """#
        let table = try XCTUnwrap(MarkdownParsedTable.parse(markdown: markdown).first)
        let renderer = MarkdownLiveRenderer()
        let waiting = MarkdownTableLayout.measure(table: table, availableWidth: 500, isDark: true, renderer: renderer)
        XCTAssertEqual(waiting.pendingMath.map(\.source), [#"$\mathscr{O}_X$"#, #"$\frac{a}{b}$"#])
        try await renderer.render(waiting.pendingMath)

        let layout = MarkdownTableLayout.measure(table: table, availableWidth: 500, isDark: true, renderer: renderer)
        XCTAssertTrue(layout.pendingMath.isEmpty)
        let sheaf = layout.bodyCells[0][0]
        XCTAssertEqual(sheaf.string, "Sheaf \u{FFFC} over X")
        XCTAssertEqual(formulas(sheaf).count, 1)
        XCTAssertEqual(formulas(layout.bodyCells[0][1]).count, 1)
        XCTAssertEqual(layout.bodyCells[1].map(\.string), [#"$\mathscr{O}$ in code"#, "costs $5"], "Code and prices are left alone")
        let formula = try XCTUnwrap(formulas(sheaf).first)
        XCTAssertLessThan(formula.bounds.minY, 0, "The formula hangs from the text baseline")
        XCTAssertGreaterThanOrEqual(layout.rowHeights[1], try XCTUnwrap(formulas(layout.bodyCells[0][1]).first).bounds.height)
    }

    func testInvalidFormulaKeepsItsSourceAndIsNotRequestedAgain() async throws {
        let table = try XCTUnwrap(MarkdownParsedTable.parse(markdown: "| a |\n|---|\n| $\\frac{$ |").first)
        let renderer = MarkdownLiveRenderer()
        try await renderer.render(MarkdownTableLayout.measure(table: table, availableWidth: 300, isDark: false, renderer: renderer).pendingMath)
        let layout = MarkdownTableLayout.measure(table: table, availableWidth: 300, isDark: false, renderer: renderer)
        XCTAssertTrue(layout.pendingMath.isEmpty)
        XCTAssertTrue(layout.bodyCells[0][0].string.contains("\\frac"))
    }

    func testWideFormulaShrinksToItsColumn() {
        let attachment = NSTextAttachment()
        attachment.image = NSImage(size: NSSize(width: 400, height: 40))
        attachment.bounds = CGRect(x: 0, y: -10, width: 400, height: 40)
        let cell = MarkdownTableCellFormatter.fit(NSAttributedString(attachment: attachment), to: 100)
        XCTAssertEqual(formulas(cell).first?.bounds, CGRect(x: 0, y: -2.5, width: 100, height: 10))
    }

    func testReadingViewAndExportRenderFormulasInTables() {
        let html = MarkdownHTMLRenderer(context: MarkdownHTMLRenderContext(isInsideWorkspace: false))
            .renderBodyHTML("| a | b |\n|---|---|\n| $\\mathscr{O}$ | x |")
        XCTAssertTrue(html.contains("<td"))
        XCTAssertTrue(html.contains("data-preview-tex"), html)
    }
}
