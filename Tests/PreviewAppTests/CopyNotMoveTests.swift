import AppKit
import CryptoKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import XCTest

@MainActor
final class CopyNotMoveTests: XCTestCase {
    private func createPDF(at url: URL, markerPrefix: String, pageCount: Int, userPassword: String? = nil) throws -> PDFDocument {
        let doc = PDFDocument()
        for i in 0..<pageCount {
            var media = CGRect(x: 0, y: 0, width: 612, height: 792)
            let data = NSMutableData()
            let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
            let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &media, nil))
            ctx.beginPDFPage(nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(media)
            ctx.endPDFPage()
            ctx.closePDF()
            let page = try XCTUnwrap(PDFDocument(data: data as Data)?.page(at: 0))
            let ann = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 150, height: 30), forType: .freeText, withProperties: nil)
            ann.contents = "\(markerPrefix)-\(i + 1)"
            page.addAnnotation(ann)
            doc.insert(page, at: i)
        }
        if let userPassword {
            let ok = doc.write(to: url, withOptions: [
                .userPasswordOption: userPassword,
                .ownerPasswordOption: "owner-\(userPassword)"
            ])
            XCTAssertTrue(ok)
        } else {
            XCTAssertTrue(doc.write(to: url))
        }
        return doc
    }

    private func sha256Hex(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func makeSession() throws -> (WorkspaceSessionController, AppCoordinator, URL, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-copymove-\(UUID().uuidString)")
        let root = dir.appendingPathComponent("Workspace")
        let outside = dir.appendingPathComponent("Outside")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: workspace.id)
        return (session, coordinator, root, outside)
    }

    func test_copy_not_move_1_slideInCopiesFileHashAndMtimeUnchanged() throws {
        let (session, coordinator, root, outside) = try makeSession()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

        let targetURL = root.appendingPathComponent("Target.pdf")
        let sourceURL = outside.appendingPathComponent("SourceSlide.pdf")
        _ = try createPDF(at: targetURL, markerPrefix: "T", pageCount: 2)
        _ = try createPDF(at: sourceURL, markerPrefix: "S", pageCount: 3)

        let beforeHash = try sha256Hex(of: sourceURL)
        let fixedMtime = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: fixedMtime], ofItemAtPath: sourceURL.path)

        session.openFile(targetURL, inNewTab: true)
        session.slideInPDFs(from: [sourceURL], at: 1)

        let tabID = try XCTUnwrap(session.activeTab?.id)
        let doc = try XCTUnwrap(session.pdfDocuments[tabID])
        XCTAssertEqual(doc.pageCount, 5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertEqual(try sha256Hex(of: sourceURL), beforeHash)
        let afterAttrs = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
        XCTAssertEqual((afterAttrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0, fixedMtime.timeIntervalSince1970, accuracy: 1.0)
    }

    func test_copy_not_move_2_mergeMultipleSourcesPreservesAllSourceFiles() throws {
        let (session, coordinator, root, outside) = try makeSession()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

        let targetURL = root.appendingPathComponent("Target.pdf")
        let src1 = outside.appendingPathComponent("Src1.pdf")
        let src2 = outside.appendingPathComponent("Src2.pdf")
        _ = try createPDF(at: targetURL, markerPrefix: "T", pageCount: 1)
        _ = try createPDF(at: src1, markerPrefix: "A", pageCount: 2)
        _ = try createPDF(at: src2, markerPrefix: "B", pageCount: 2)

        let h1 = try sha256Hex(of: src1)
        let h2 = try sha256Hex(of: src2)
        let mtime = Date(timeIntervalSince1970: 1_700_000_500)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: src1.path)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: src2.path)

        session.openFile(targetURL, inNewTab: true)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        let doc = try XCTUnwrap(session.pdfDocuments[tabID])
        let inserted = session.slideInPDFs(from: [src1, src2], at: doc.pageCount, tabID: tabID)

        XCTAssertEqual(inserted, 4)
        XCTAssertEqual(doc.pageCount, 5)
        XCTAssertEqual(try sha256Hex(of: src1), h1)
        XCTAssertEqual(try sha256Hex(of: src2), h2)
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: src1.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0, mtime.timeIntervalSince1970, accuracy: 1.0)
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: src2.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0, mtime.timeIntervalSince1970, accuracy: 1.0)
    }

    func test_copy_not_move_3_sourceOpenInAnotherTabRemainsOpenAndIntact() throws {
        let (session, coordinator, root, _) = try makeSession()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

        let targetURL = root.appendingPathComponent("Target.pdf")
        let sourceURL = root.appendingPathComponent("OpenSource.pdf")
        _ = try createPDF(at: targetURL, markerPrefix: "T", pageCount: 1)
        _ = try createPDF(at: sourceURL, markerPrefix: "OS", pageCount: 3)

        session.openFile(sourceURL)
        let sourceTabID = try XCTUnwrap(session.activeTab?.id)
        let openSourceDoc = try XCTUnwrap(session.pdfDocuments[sourceTabID])
        let originalSourcePages = (0..<openSourceDoc.pageCount).compactMap { openSourceDoc.page(at: $0) }

        session.openFile(targetURL, inNewTab: true)
        session.slideInPages(from: openSourceDoc, indices: IndexSet([0, 2]), afterCurrentPage: true)

        XCTAssertTrue(session.tabs.contains(where: { $0.id == sourceTabID }))
        XCTAssertEqual(openSourceDoc.pageCount, 3)
        for (idx, p) in originalSourcePages.enumerated() {
            XCTAssertTrue(openSourceDoc.page(at: idx) === p)
        }
    }

    func test_copy_not_move_4_sourceEqualsDestinationDuplicatesPagesAndFileIntact() throws {
        let (session, coordinator, root, _) = try makeSession()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

        let targetURL = root.appendingPathComponent("Self.pdf")
        _ = try createPDF(at: targetURL, markerPrefix: "SELF", pageCount: 2)
        let beforeHash = try sha256Hex(of: targetURL)

        session.openFile(targetURL, inNewTab: true)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        let doc = try XCTUnwrap(session.pdfDocuments[tabID])

        let inserted = session.slideInPDFs(from: [targetURL], at: doc.pageCount, tabID: tabID)
        XCTAssertEqual(inserted, 2)
        XCTAssertEqual(doc.pageCount, 4)
        XCTAssertEqual(try sha256Hex(of: targetURL), beforeHash)
    }

    func test_copy_not_move_5_encryptedAndCorruptSourcesHandledWithoutDestinationLoss() throws {
        let (session, coordinator, root, outside) = try makeSession()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

        let targetURL = root.appendingPathComponent("Target.pdf")
        let lockedURL = outside.appendingPathComponent("Locked.pdf")
        let corruptURL = outside.appendingPathComponent("Corrupt.pdf")
        let goodURL = outside.appendingPathComponent("Good.pdf")

        _ = try createPDF(at: targetURL, markerPrefix: "T", pageCount: 2)
        _ = try createPDF(at: lockedURL, markerPrefix: "L", pageCount: 2, userPassword: "secret")
        try Data("not a valid pdf %%%".utf8).write(to: corruptURL)
        _ = try createPDF(at: goodURL, markerPrefix: "G", pageCount: 1)

        session.openFile(targetURL, inNewTab: true)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        let doc = try XCTUnwrap(session.pdfDocuments[tabID])

        // Locked without password + corrupt -> destination unchanged, clear status message
        let failedCount = session.slideInPDFs(from: [lockedURL, corruptURL], at: doc.pageCount, tabID: tabID, passwordProvider: { _ in nil })
        XCTAssertEqual(failedCount, 0)
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertFalse(session.statusMessage?.isEmpty ?? true)

        // With password -> locked source copies alongside valid source, corrupt skipped
        let partialCount = session.slideInPDFs(from: [corruptURL, lockedURL, goodURL], at: doc.pageCount, tabID: tabID, passwordProvider: { _ in "secret" })
        XCTAssertEqual(partialCount, 3)
        XCTAssertEqual(doc.pageCount, 5)
    }

    func test_copy_not_move_6_undoRedoOnlyAffectsInsertedPagesInOneStep() throws {
        let (session, coordinator, root, outside) = try makeSession()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

        let targetURL = root.appendingPathComponent("Target.pdf")
        let src1 = outside.appendingPathComponent("S1.pdf")
        let src2 = outside.appendingPathComponent("S2.pdf")
        _ = try createPDF(at: targetURL, markerPrefix: "T", pageCount: 2)
        _ = try createPDF(at: src1, markerPrefix: "S1", pageCount: 2)
        _ = try createPDF(at: src2, markerPrefix: "S2", pageCount: 2)

        session.openFile(targetURL, inNewTab: true)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        let doc = try XCTUnwrap(session.pdfDocuments[tabID])
        let undo = session.undoManager(for: tabID)
        undo.groupsByEvent = false

        let original0 = doc.page(at: 0)
        let original1 = doc.page(at: 1)

        _ = session.slideInPDFs(from: [src1, src2], at: 1, tabID: tabID)
        XCTAssertEqual(doc.pageCount, 6)
        XCTAssertTrue(session.isDocumentDirty(tabID))

        undo.undo()
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertTrue(doc.page(at: 0) === original0)
        XCTAssertTrue(doc.page(at: 1) === original1)
        XCTAssertFalse(session.isDocumentDirty(tabID))

        undo.redo()
        XCTAssertEqual(doc.pageCount, 6)
        XCTAssertTrue(session.isDocumentDirty(tabID))
    }
}
