import PDFKit
@testable import PreviewCore
@testable import PreviewPDF
import SwiftUI
import XCTest

/// PDFKit opens any link by default, including local programs and file servers.
final class PDFLinkSafetyTests: XCTestCase {
    @MainActor
    func testOnlyWebAndMailLinksLeaveTheApp() throws {
        let original = DocumentLink.opener
        defer { DocumentLink.opener = original }
        var opened: [String] = []
        DocumentLink.opener = {
            opened.append($0.absoluteString)
            return true
        }

        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let canvas = PDFCanvasView(
            document: document, currentPageIndex: .constant(0), zoomScale: .constant(1)
        )
        let coordinator = canvas.makeCoordinator()
        let reader = coordinator.makePDFView()
        defer { coordinator.tearDown(reader) }
        // Previews and embeds have no coordinator.
        let preview = PDFView()
        preview.delegate = PDFLinkGuard.shared

        let allowed = ["https://example.com/", "HTTP://example.com/a", "mailto:someone@example.com"]
        let blocked = ["file:///nonexistent/Program.app", "smb://127.0.0.1/share", "previewplusplus-test://open"]
        for view in [reader, preview] {
            view.document = document
            opened = []
            for link in allowed + blocked {
                view.perform(PDFActionURL(url: try XCTUnwrap(URL(string: link))))
            }
            XCTAssertEqual(opened, allowed)
        }
    }

    @MainActor
    func testLinksToOtherFilesGoToTheAppInsteadOfMacOS() throws {
        let original = DocumentLink.opener
        defer { DocumentLink.opener = original }
        DocumentLink.opener = {
            XCTFail("Opened outside the app: \($0)")
            return false
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var received: [URL] = []
        var canvas = PDFCanvasView(document: nil, currentPageIndex: .constant(0), zoomScale: .constant(1))
        canvas.onOpenFileLink = { url, _ in received.append(url) }
        let coordinator = canvas.makeCoordinator()
        let view = coordinator.makePDFView()
        defer { coordinator.tearDown(view) }

        let actions = [
            "<</S/URI/URI(two.pdf#page=3)>>", "<</S/URI/URI(file:///tmp/two.pdf)>>",
            "<</S/GoToR/F(two.pdf)/D[2/Fit]>>", "<</S/Launch/F(two.pdf)>>"
        ]
        for (index, action) in actions.enumerated() {
            let data = Self.pdf(linkAction: action)
            let file = folder.appendingPathComponent("\(index).pdf")
            try data.write(to: file)
            received = []
            view.document = try XCTUnwrap(PDFDocument(url: file))
            view.perform(try XCTUnwrap(view.document?.page(at: 0)?.annotations.first?.action))
            XCTAssertEqual(received.map(\.lastPathComponent), ["two.pdf"], action)

            // Without a file of its own, PDFKit cannot name the target of some links. That must not crash.
            view.document = try XCTUnwrap(PDFDocument(data: data))
            view.perform(try XCTUnwrap(view.document?.page(at: 0)?.annotations.first?.action))
        }
    }

    private static func pdf(linkAction: String) -> Data {
        var text = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in [
            "<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1>>",
            "<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]/Annots[4 0 R]>>",
            "<</Type/Annot/Subtype/Link/Rect[10 10 100 100]/A \(linkAction)>>"
        ].enumerated() {
            offsets.append(text.utf8.count)
            text += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        text += "xref\n0 5\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        return Data((text + "trailer<</Size 5/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF").utf8)
    }

    @MainActor
    func testHoverPreviewOfAPDFGuardsItsLinks() throws {
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(document.write(to: file))
        let view = try XCTUnwrap(FileHoverPreview.makePreviewContentView(for: file, frame: CGRect(x: 0, y: 0, width: 200, height: 200)) as? PDFView)
        XCTAssertTrue(view.delegate === PDFLinkGuard.shared)
    }
}
