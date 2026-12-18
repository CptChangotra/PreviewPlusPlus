import AppKit
import PDFKit
import UniformTypeIdentifiers
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import XCTest

@MainActor
final class PDFPagesDragDropTests: XCTestCase {
    private func makePDF(at url: URL, marker: String, pageCount: Int = 3) throws {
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
            let ann = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 160, height: 30), forType: .freeText, withProperties: nil)
            ann.contents = "\(marker)-\(i + 1)"
            page.addAnnotation(ann)
            doc.insert(page, at: i)
        }
        XCTAssertTrue(doc.write(to: url))
    }

    private func makeSession() throws -> (
        coordinator: AppCoordinator,
        session: WorkspaceSessionController,
        root: URL,
        outside: URL,
        cleanupURL: URL
    ) {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-pdf-pages-dnd-\(UUID().uuidString)")
        let root = tempRoot.appendingPathComponent("Workspace")
        let outside = tempRoot.appendingPathComponent("Outside")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(ws)

        let cache = ForeignFileCacheService(baseDirectoryURL: tempRoot.appendingPathComponent("ForeignCache"))
        let coordinator = AppCoordinator(store: store, foreignFileCache: cache)
        let session = coordinator.session(for: ws.id)
        return (coordinator, session, root, outside, tempRoot)
    }

    private func markers(in doc: PDFDocument) -> [String] {
        (0..<doc.pageCount).compactMap { doc.page(at: $0)?.annotations.first?.contents }
    }

    func testResolvedMoveDestinationHandlesForwardBackwardEndAndNoOps() {
        XCTAssertNil(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 1, gapIndex: 1, pageCount: 4))
        XCTAssertNil(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 1, gapIndex: 2, pageCount: 4))
        XCTAssertEqual(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 0, gapIndex: 3, pageCount: 4), 2)
        XCTAssertEqual(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 0, gapIndex: 4, pageCount: 4), 3)
        XCTAssertEqual(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 3, gapIndex: 0, pageCount: 4), 0)
        XCTAssertEqual(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 3, gapIndex: 2, pageCount: 4), 2)
    }

    func testReorderMoveUpdatesDocumentIncrementsRevisionAndSupportsUndoRedo() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.root.appendingPathComponent("Reorder.pdf")
        try makePDF(at: targetURL, marker: "P", pageCount: 4)
        env.session.openFile(targetURL)
        let tabID = try XCTUnwrap(env.session.activeTab?.id)
        let doc = try XCTUnwrap(env.session.pdfDocuments[tabID])

        // Move page 0 to gap 3 -> lands at index 2
        let page0 = try XCTUnwrap(doc.page(at: 0))
        let dest1 = try XCTUnwrap(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 0, gapIndex: 3, pageCount: doc.pageCount))
        let revBefore = env.session.pdfRevisions[tabID, default: 0]
        env.session.movePDFPage(page0, to: dest1, in: tabID)
        XCTAssertEqual(markers(in: doc), ["P-2", "P-3", "P-1", "P-4"])
        XCTAssertGreaterThan(env.session.pdfRevisions[tabID, default: 0], revBefore)

        // Move page 3 ("P-4") backward to gap 0 -> lands at index 0
        let pageEnd = try XCTUnwrap(doc.page(at: 3))
        let dest2 = try XCTUnwrap(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 3, gapIndex: 0, pageCount: doc.pageCount))
        env.session.movePDFPage(pageEnd, to: dest2, in: tabID)
        XCTAssertEqual(markers(in: doc), ["P-4", "P-2", "P-3", "P-1"])

        // Undo & Redo
        env.session.undoActiveDocument()
        XCTAssertEqual(markers(in: doc), ["P-2", "P-3", "P-1", "P-4"])
        env.session.redoActiveDocument()
        XCTAssertEqual(markers(in: doc), ["P-4", "P-2", "P-3", "P-1"])

        // End-to-end provider payload round-trip
        let provider = PDFPageReorderDrag.provider(for: 0, in: tabID)
        XCTAssertTrue(provider.hasItemConformingToTypeIdentifier(PDFPageReorderDrag.contentType.identifier))
        let accepted = PDFPageDropSupport.handlePageReorderDrop(providers: [provider], gapIndex: 4, tabID: tabID, session: env.session)
        XCTAssertTrue(accepted)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(markers(in: doc), ["P-2", "P-3", "P-1", "P-4"])
    }

    func testSlideInAcceptsFinderFileReferenceURLs() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.root.appendingPathComponent("Base.pdf")
        let mergeURL = env.outside.appendingPathComponent("Extra.pdf")
        try makePDF(at: targetURL, marker: "B", pageCount: 1)
        try makePDF(at: mergeURL, marker: "E", pageCount: 2)

        env.session.openFile(targetURL)
        let tabID = try XCTUnwrap(env.session.activeTab?.id)
        let tabsBefore = env.session.tabs.count

        let fileRefURL = try XCTUnwrap((mergeURL as NSURL).fileReferenceURL())
        let inserted = env.session.slideInPDFs(from: [fileRefURL], at: 1, tabID: tabID)
        XCTAssertEqual(inserted, 2)
        XCTAssertEqual(env.session.tabs.count, tabsBefore)
        let doc = try XCTUnwrap(env.session.pdfDocuments[tabID])
        XCTAssertEqual(markers(in: doc), ["B-1", "E-1", "E-2"])
    }

    func testLeftSidebarDropMergesOnlyInPDFPagesSpaceAndOpensNewTabOtherwise() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.root.appendingPathComponent("Base.pdf")
        let extraInWorkspace = env.root.appendingPathComponent("Inside.pdf")
        let extraOutside = env.outside.appendingPathComponent("Outside.pdf")
        try makePDF(at: targetURL, marker: "B", pageCount: 1)
        try makePDF(at: extraInWorkspace, marker: "IN", pageCount: 1)
        try makePDF(at: extraOutside, marker: "OUT", pageCount: 1)

        env.session.openFile(targetURL)
        let baseTabID = try XCTUnwrap(env.session.activeTab?.id)
        let doc = try XCTUnwrap(env.session.pdfDocuments[baseTabID])

        // Case 1: PDF Pages space open -> left sidebar drop merges into active PDF, no new tab
        env.session.selectSidebarSpace(.pdfPages)
        let acceptedMerge = PDFPageDropSupport.acceptLeftSidebarDrop(
            providers: [NSItemProvider(object: extraOutside as NSURL)],
            session: env.session
        )
        XCTAssertTrue(acceptedMerge)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(markers(in: doc), ["B-1", "OUT-1"])
        XCTAssertEqual(env.session.tabs.count, 1)

        // A drop in Notes opens the PDF in a tab.
        env.session.selectSidebarSpace(.notes)
        let acceptedOpen = PDFPageDropSupport.acceptLeftSidebarDrop(
            providers: [NSItemProvider(object: extraInWorkspace as NSURL)],
            session: env.session
        )
        XCTAssertTrue(acceptedOpen)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(env.session.tabs.count, 2)
        XCTAssertEqual(markers(in: doc), ["B-1", "OUT-1"])
    }

    func testFinderPDFDropOnDirectoryCopiesIntoWorkspaceAndKeepsSource() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }
        env.session.selectSidebarSpace(.directory)
        let source = env.outside.appendingPathComponent("Lecture notes.pdf")
        let destination = env.root.appendingPathComponent(source.lastPathComponent)
        try makePDF(at: source, marker: "SOURCE", pageCount: 1)
        let original = try Data(contentsOf: source)

        XCTAssertTrue(PDFPageDropSupport.acceptLeftSidebarDrop(
            providers: [NSItemProvider(object: source as NSURL)], session: env.session
        ))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try Data(contentsOf: destination), original)
        XCTAssertTrue(env.session.fileTree.contains { $0.url.path == destination.path })
        XCTAssertTrue(env.session.tabs.isEmpty)
    }

    func testDroppingWorkspacePDFOnFolderMovesItAndKeepsTheOpenTab() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }
        env.session.selectSidebarSpace(.directory)
        let folder = env.root.appendingPathComponent("Reading", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let source = env.root.appendingPathComponent("Lecture.pdf")
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        try makePDF(at: source, marker: "PDF", pageCount: 1)
        env.session.openFile(source)
        let tabID = try XCTUnwrap(env.session.activeTab?.id)

        XCTAssertTrue(WorkspaceFileDrop.acceptInDirectory([NSItemProvider(object: source as NSURL)], in: env.session, folder: folder))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(markers(in: try XCTUnwrap(PDFDocument(url: destination))), ["PDF-1"])
        XCTAssertEqual(env.session.activeTab?.id, tabID)
        XCTAssertEqual(env.session.activeTab?.filePath, destination.path)
        XCTAssertTrue(env.session.isFolderExpanded(folder))
    }

    func testNativePasteboardExtractionHandlesFileURLsAndDeduplicates() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let pdf1 = env.outside.appendingPathComponent("One.pdf")
        let pdf2 = env.outside.appendingPathComponent("Two.pdf")
        try makePDF(at: pdf1, marker: "ONE", pageCount: 1)
        try makePDF(at: pdf2, marker: "TWO", pageCount: 1)

        let ref1 = try XCTUnwrap((pdf1 as NSURL).fileReferenceURL())
        let item1 = NSPasteboardItem()
        item1.setString(ref1.absoluteString, forType: .fileURL)
        let item2 = NSPasteboardItem()
        item2.setData(Data(pdf2.absoluteString.utf8), forType: .fileURL)

        let extracted = PDFPageDropSupport.extractFileURLs(
            items: [item1, item2],
            directURLs: [pdf1],
            filenamePaths: [pdf2.path]
        )
        XCTAssertEqual(extracted.map(\.path), [pdf1.standardizedFileURL.path, pdf2.standardizedFileURL.path])
    }

    func testInsertionIndexCalculationMatchesCardHalvesAndAppendZone() {
        let frames: [Int: CGRect] = [
            0: CGRect(x: 10, y: 10, width: 90, height: 120),
            1: CGRect(x: 110, y: 10, width: 90, height: 120),
            2: CGRect(x: 10, y: 140, width: 90, height: 120),
        ]

        // Left half & right half of card 0
        XCTAssertEqual(PDFPageDropSupport.insertionIndex(for: CGPoint(x: 25, y: 60), cardFrames: frames, pageCount: 3), 0)
        XCTAssertEqual(PDFPageDropSupport.insertionIndex(for: CGPoint(x: 80, y: 60), cardFrames: frames, pageCount: 3), 1)
        // Right half of card 1 inserts after card 1 (index 2)
        XCTAssertEqual(PDFPageDropSupport.insertionIndex(for: CGPoint(x: 175, y: 60), cardFrames: frames, pageCount: 3), 2)
        // Gap right of row 1 card 2
        XCTAssertEqual(PDFPageDropSupport.insertionIndex(for: CGPoint(x: 150, y: 180), cardFrames: frames, pageCount: 3), 3)
        // Below grid in append drop zone
        XCTAssertEqual(PDFPageDropSupport.insertionIndex(for: CGPoint(x: 60, y: 310), cardFrames: frames, pageCount: 3), 3)
        // Above grid
        XCTAssertEqual(PDFPageDropSupport.insertionIndex(for: CGPoint(x: 60, y: 0), cardFrames: frames, pageCount: 3), 0)
    }

    func testWindowFallbackMergesFinderFileReferenceOverPDFPagesAndOpensOtherDrops() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.root.appendingPathComponent("Base.pdf")
        let source = env.outside.appendingPathComponent("Finder Source.pdf")
        let openOutside = env.root.appendingPathComponent("Open.pdf")
        try makePDF(at: targetURL, marker: "B", pageCount: 2)
        try makePDF(at: source, marker: "SOURCE", pageCount: 1)
        try makePDF(at: openOutside, marker: "OPEN", pageCount: 1)
        env.session.openFile(targetURL)
        let tabID = try XCTUnwrap(env.session.activeTab?.id)
        let frames = DropTargetFramesBox()
        frames.leftSidebarFrame = CGRect(x: 10, y: 10, width: 244, height: 700)
        let delegate = WorkspaceWindowFileDropDelegate(session: env.session, dropTargetFrames: frames)
        let reference = try XCTUnwrap((source as NSURL).fileReferenceURL())
        let finderProvider = NSItemProvider(item: Data(reference.absoluteString.utf8) as NSData, typeIdentifier: UTType.fileURL.identifier)
        let original = try Data(contentsOf: source)

        env.session.selectSidebarSpace(.pdfPages)
        XCTAssertTrue(delegate.accept([finderProvider], at: CGPoint(x: 120, y: 300)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let doc = try XCTUnwrap(env.session.pdfDocuments[tabID])
        XCTAssertEqual(markers(in: doc), ["B-1", "B-2", "SOURCE-1"])
        XCTAssertEqual(env.session.tabs.count, 1)
        XCTAssertEqual(try Data(contentsOf: source), original)

        XCTAssertTrue(delegate.accept([NSItemProvider(object: openOutside as NSURL)], at: CGPoint(x: 420, y: 300)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(env.session.tabs.count, 2)
        XCTAssertEqual(env.session.activeTab?.filePath, openOutside.path)
        XCTAssertEqual(markers(in: doc), ["B-1", "B-2", "SOURCE-1"])
    }

    func testDirectGestureReorderMovesPagesAndSupportsUndoRedo() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.root.appendingPathComponent("ReorderGesture.pdf")
        try makePDF(at: targetURL, marker: "P", pageCount: 4)
        env.session.openFile(targetURL)
        let tabID = try XCTUnwrap(env.session.activeTab?.id)
        let doc = try XCTUnwrap(env.session.pdfDocuments[tabID])

        let dropState = PDFPagesDropState()
        dropState.cardFrames = [
            0: CGRect(x: 10, y: 10, width: 90, height: 120),
            1: CGRect(x: 110, y: 10, width: 90, height: 120),
            2: CGRect(x: 10, y: 140, width: 90, height: 120),
            3: CGRect(x: 110, y: 140, width: 90, height: 120),
        ]

        // Drag card 0 over right half of card 2 (gap 3 -> move to index 2)
        let dropPoint = CGPoint(x: 80, y: 200)
        dropState.updateReorderDrag(
            sourceIndex: 0,
            tabID: tabID,
            location: dropPoint,
            translation: CGSize(width: 40, height: 130),
            pageCount: 4
        )
        XCTAssertEqual(dropState.reorderingSourceIndex, 0)
        XCTAssertEqual(dropState.dropGapIndex, 3)

        let moved = dropState.commitReorderDrag(at: dropPoint, pageCount: 4, tabID: tabID, session: env.session)
        XCTAssertTrue(moved)
        XCTAssertNil(dropState.reorderingSourceIndex)
        XCTAssertNil(dropState.dropGapIndex)
        XCTAssertEqual(dropState.dragTranslation, .zero)
        XCTAssertEqual(markers(in: doc), ["P-2", "P-3", "P-1", "P-4"])

        // Undo & Redo
        env.session.undoActiveDocument()
        XCTAssertEqual(markers(in: doc), ["P-1", "P-2", "P-3", "P-4"])
        env.session.redoActiveDocument()
        XCTAssertEqual(markers(in: doc), ["P-2", "P-3", "P-1", "P-4"])

        // Dropping back onto own slot is a no-op and clears drag state cleanly
        let selfDropPoint = CGPoint(x: 30, y: 60)
        dropState.updateReorderDrag(
            sourceIndex: 0,
            tabID: tabID,
            location: selfDropPoint,
            translation: CGSize(width: 8, height: 8),
            pageCount: 4
        )
        let noOpMoved = dropState.commitReorderDrag(at: selfDropPoint, pageCount: 4, tabID: tabID, session: env.session)
        XCTAssertFalse(noOpMoved)
        XCTAssertNil(dropState.reorderingSourceIndex)
        XCTAssertNil(dropState.dropGapIndex)
        XCTAssertEqual(dropState.dragTranslation, .zero)
        XCTAssertEqual(markers(in: doc), ["P-2", "P-3", "P-1", "P-4"])
    }
}
