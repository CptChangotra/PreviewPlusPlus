import AppKit
import CoreGraphics
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import UniformTypeIdentifiers
import XCTest

@MainActor
final class ImagePastePDFSessionTests: XCTestCase {
    private func makePDFFile(in root: URL) throws -> URL {
        let pdfURL = root.appendingPathComponent("sample.pdf")
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &media, nil))
        ctx.beginPDFPage(nil)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(media)
        ctx.endPDFPage()
        ctx.closePDF()
        try (data as Data).write(to: pdfURL, options: .atomic)
        return pdfURL
    }

    private func makePNGData(width: Int = 100, height: Int = 80) throws -> Data {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(NSColor.systemBlue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    func test_img_pdf_2_and_12_sessionDirtyClearAndCancelPaths() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-img-pdf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let root = directory.appendingPathComponent("Workspace")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: workspace.id)

        let pdfURL = try makePDFFile(in: root)
        session.openFile(pdfURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        let doc = try XCTUnwrap(session.pdfDocuments[tabID])
        let undo = session.undoManager(for: tabID)
        undo.groupsByEvent = false
        let initialData = try Data(contentsOf: pdfURL)

        XCTAssertFalse(session.isDocumentDirty(tabID))

        let payload = try ImagePasteboardReader.decodeData(makePNGData(), sourceType: .png)
        session.pastePDFImages([payload], onPageAt: 0, centerInPage: CGPoint(x: 306, y: 396), tabID: tabID)
        XCTAssertTrue(session.isDocumentDirty(tabID))
        XCTAssertEqual(doc.page(at: 0)?.annotations.count, 1)

        // Undo restores baseline snapshot -> clears dirty flag
        undo.undo()
        XCTAssertEqual(doc.page(at: 0)?.annotations.count, 0)
        XCTAssertFalse(session.isDocumentDirty(tabID))

        // Cancel during transform/crop leaves PDF clean and disk bytes unchanged
        let pasted = try XCTUnwrap(session.imageObjectController.paste(
            payloads: [payload], tabID: tabID, document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 306, y: 396), undoManager: undo
        ) {}.first)
        XCTAssertTrue(session.imageObjectController.beginCrop(annotation: pasted, tabID: tabID, document: doc))
        session.imageObjectController.updateDraft { $0.applyCrop(CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5), clampedTo: CGRect(x: 0, y: 0, width: 612, height: 792)) }

        session.reloadDocument(tabID)
        XCTAssertNil(session.imageObjectController.activeSession)
        XCTAssertEqual(session.imageObjectController.phase, .idle)
        XCTAssertEqual(try Data(contentsOf: pdfURL), initialData)
    }
}
