import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import SwiftUI
import XCTest

/// Listing a PDF's links in the Highlights & Notes panel, or clicking one, must not change them.
@MainActor
final class PDFLinkPanelTests: XCTestCase {
    func testLinksStillWorkAfterThePanelListsThemAndTheFileIsSaved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Paper.pdf")
        try Self.paper().write(to: file)

        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Test", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: workspace.id)
        session.openFile(file)
        let tab = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(session.activePDFAnnotations().count, 3)

        let panel = NSHostingView(rootView: NotesAndHighlightsSpaceView(session: session))
        panel.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
        panel.layoutSubtreeIfNeeded()

        let page = try XCTUnwrap(session.pdfDocuments[tab.id]?.page(at: 0))
        page.addAnnotation(PDFAnnotation(bounds: CGRect(x: 10, y: 150, width: 50, height: 10), forType: .highlight, withProperties: nil))
        session.markPDFDirty(tab.id)
        XCTAssertTrue(session.saveDocument(tab.id))

        let saved = try XCTUnwrap(PDFDocument(url: file))
        let links = try XCTUnwrap(saved.page(at: 0)).annotations.filter { $0.type == "Link" }
        XCTAssertEqual(links.map { $0.destination?.page.map(saved.index(for:)) }, [2, 1, nil])
        XCTAssertEqual(links.last?.url?.absoluteString, "https://example.com/")
    }

    func testAClickedLinkJumpsAndStillWorksAfterSaving() throws {
        for (link, target) in [(0, 2), (1, 1)] {
            let document = try XCTUnwrap(PDFDocument(data: Self.paper()))
            let page = try XCTUnwrap(document.page(at: 0))
            let bounds = page.annotations[link].bounds
            XCTAssertEqual(try pageAfterClick(at: CGPoint(x: bounds.midX, y: bounds.midY), in: document), target)

            let saved = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(document.dataRepresentation())))
            let links = try XCTUnwrap(saved.page(at: 0)).annotations
            XCTAssertEqual(links.map { $0.destination?.page.map(saved.index(for:)) }, [2, 1, nil])
        }
    }

    /// Clicks the first page in the app's own reader.
    private func pageAfterClick(at point: CGPoint, in document: PDFDocument) throws -> Int? {
        let coordinator = PDFCanvasView(document: document, currentPageIndex: .constant(0), zoomScale: .constant(1)).makeCoordinator()
        let view = coordinator.makePDFView()
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 400), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = view
        window.orderFrontRegardless()
        defer {
            coordinator.tearDown(view)
            window.close()
        }
        view.document = document
        view.layoutDocumentView()
        RunLoop.current.run(until: Date() + 0.2)
        let location = view.convert(view.convert(point, from: try XCTUnwrap(document.page(at: 0))), to: nil)
        let events = try [NSEvent.EventType.leftMouseDown, .leftMouseUp].map { type in
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
        }
        // PDFKit waits inside the press for the button to come up, so that event has to be there already.
        // One left over from an earlier click would be taken first.
        while NSApplication.shared.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) != nil {}
        NSApplication.shared.postEvent(events[1], atStart: false)
        events.forEach(window.sendEvent)
        RunLoop.current.run(until: Date() + 0.2)
        return view.currentPage.map(document.index(for:))
    }

    func testLinkActionLeadsWhereTheLinkDoes() throws {
        let document = try XCTUnwrap(PDFDocument(data: Self.paper()))
        let before = try XCTUnwrap(document.page(at: 0)).annotations
        let targets = before.map { ($0.linkAction as? PDFActionGoTo)?.destination.page.map(document.index(for:)) }
        XCTAssertEqual(targets, [2, 1, nil])
        XCTAssertEqual((before.last?.linkAction as? PDFActionURL)?.url?.absoluteString, "https://example.com/")
        XCTAssertNil(PDFAnnotation(bounds: .zero, forType: .highlight, withProperties: nil).linkAction)

        let saved = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(document.dataRepresentation())))
        let first = try XCTUnwrap(saved.page(at: 0)?.annotations.first)
        XCTAssertEqual(first.destination?.page.map(saved.index(for:)), 2)
    }

    /// Three pages. The first links to page 3 with a destination, to page 2 with an action, and to a website.
    private static func paper() -> Data {
        let page = "<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]"
        let link = "<</Type/Annot/Subtype/Link/Rect"
        var text = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in [
            "<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R 4 0 R 5 0 R]/Count 3>>",
            page + "/Annots[6 0 R 7 0 R 8 0 R]>>", page + ">>", page + ">>",
            link + "[10 10 60 30]/Dest[5 0 R/XYZ 0 150 0]>>",
            link + "[10 40 60 60]/A<</S/GoTo/D[4 0 R/XYZ 0 150 0]>>>>",
            link + "[10 70 60 90]/A<</S/URI/URI(https://example.com/)>>>>"
        ].enumerated() {
            offsets.append(text.utf8.count)
            text += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        text += "xref\n0 9\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        return Data((text + "trailer<</Size 9/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF").utf8)
    }
}
