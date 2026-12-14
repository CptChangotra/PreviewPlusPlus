import AppKit
import PDFKit
@testable import PreviewMarkdown
import XCTest

@MainActor
final class EmbeddedPDFCrashSafetyTests: XCTestCase {
    func testEmbeddedPDFKitViewContextMenuOnStickyNoteDoesNotCrash() throws {
        _ = NSApplication.shared
        let doc = PDFDocument()
        let image = NSImage(size: NSSize(width: 400, height: 300), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        let page = try XCTUnwrap(PDFPage(image: image))
        doc.insert(page, at: 0)

        let note = PDFAnnotation(bounds: CGRect(x: 80, y: 120, width: 24, height: 24), forType: .text, withProperties: nil)
        note.contents = "Sticky"
        page.addAnnotation(note)

        let block = EmbeddedPDFBlockView(frame: CGRect(x: 0, y: 0, width: 420, height: 320))
        let pdfView = EmbeddedPDFKitView(frame: CGRect(x: 0, y: 0, width: 400, height: 280))
        pdfView.block = block
        pdfView.document = doc
        pdfView.layoutDocumentView()

        let pointInView = pdfView.convert(CGPoint(x: 92, y: 132), from: page)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: pointInView,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        ))

        let menu = pdfView.menu(for: event)
        XCTAssertNotNil(menu)
        XCTAssertTrue(menu?.items.contains(where: { $0.title == "Open PDF in Tab" }) == true)
    }

    func testMarkdownEditorControllerFallbackUndoWithOutOfBoundsTextDoesNotCrash() {
        let textView = NSTextView()
        textView.allowsUndo = false
        textView.string = "hello world"
        textView.setSelectedRange(NSRange(location: 0, length: 5))

        let controller = MarkdownEditorController()
        controller.textView = textView
        controller.toggleBold()
        XCTAssertEqual(textView.string, "**hello** world")

        // Shrink the document behind the fallback undo manager's back before undoing.
        textView.string = ""
        controller.undo()
        XCTAssertEqual(textView.string, "")
    }
}
