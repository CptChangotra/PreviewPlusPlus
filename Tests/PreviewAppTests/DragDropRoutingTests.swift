import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import XCTest

@MainActor
final class DragDropRoutingTests: XCTestCase {
    private func makePDF(at url: URL, marker: String, pageCount: Int = 1) throws {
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

    private func makeEnv(capBytes: Int64 = ForeignFileCacheService.defaultCapBytes, persistentStoreURL: URL? = nil) throws -> (
        coordinator: AppCoordinator,
        sessionA: WorkspaceSessionController,
        sessionB: WorkspaceSessionController,
        rootA: URL,
        rootB: URL,
        outside: URL,
        cacheBase: URL,
        cleanupURL: URL
    ) {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-dragdrop-\(UUID().uuidString)")
        let rootA = tempRoot.appendingPathComponent("WorkspaceA")
        let rootB = tempRoot.appendingPathComponent("WorkspaceB")
        let outside = tempRoot.appendingPathComponent("Outside")
        let cacheBase = tempRoot.appendingPathComponent("Caches/ForeignFiles")
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        let store = try persistentStoreURL.map { try WorkspaceStore(databaseURL: $0) } ?? WorkspaceStore(inMemory: true)
        let wsA = Workspace(name: "Alpha", rootPath: rootA.path)
        let wsB = Workspace(name: "Beta", rootPath: rootB.path)
        try store.saveWorkspace(wsA)
        try store.saveWorkspace(wsB)

        let cache = ForeignFileCacheService(baseDirectoryURL: cacheBase, capBytes: capBytes)
        let coordinator = AppCoordinator(store: store, foreignFileCache: cache)
        let sessionA = coordinator.session(for: wsA.id)
        let sessionB = coordinator.session(for: wsB.id)
        return (coordinator, sessionA, sessionB, rootA, rootB, outside, cacheBase, tempRoot)
    }

    private func markers(in doc: PDFDocument) -> [String] {
        (0..<doc.pageCount).compactMap { doc.page(at: $0)?.annotations.first?.contents }
    }

    func test_dragdrop_1_dropPDFOnGalleryMergesAtGapSourceIntactNoTabNoCache() throws {
        let env = try makeEnv()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.rootA.appendingPathComponent("Target.pdf")
        let srcURL = env.outside.appendingPathComponent("External.pdf")
        try makePDF(at: targetURL, marker: "T", pageCount: 2)
        try makePDF(at: srcURL, marker: "EXT", pageCount: 2)
        let beforeData = try Data(contentsOf: srcURL)

        env.sessionA.openFile(targetURL)
        let tabID = try XCTUnwrap(env.sessionA.activeTab?.id)
        let tabCountBefore = env.sessionA.tabs.count

        // Gallery drop inserts at gap index 1 (between T-1 and T-2)
        let inserted = env.sessionA.slideInPDFs(from: [srcURL], at: 1, tabID: tabID)
        XCTAssertEqual(inserted, 2)
        let doc = try XCTUnwrap(env.sessionA.pdfDocuments[tabID])
        XCTAssertEqual(markers(in: doc), ["T-1", "EXT-1", "EXT-2", "T-2"])
        XCTAssertEqual(env.sessionA.tabs.count, tabCountBefore)
        XCTAssertEqual(try Data(contentsOf: srcURL), beforeData)
        XCTAssertTrue(env.coordinator.foreignFileCache.sessionEntries(for: env.coordinator.windowKey(for: env.sessionA)).isEmpty)
    }

    func test_dragdrop_2_dropMultiplePDFsOnGalleryPreservesOrderOneUndoStep() throws {
        let env = try makeEnv()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.rootA.appendingPathComponent("Target.pdf")
        let src1 = env.outside.appendingPathComponent("One.pdf")
        let src2 = env.outside.appendingPathComponent("Two.pdf")
        try makePDF(at: targetURL, marker: "T", pageCount: 1)
        try makePDF(at: src1, marker: "P1", pageCount: 1)
        try makePDF(at: src2, marker: "P2", pageCount: 2)

        env.sessionA.openFile(targetURL)
        let tabID = try XCTUnwrap(env.sessionA.activeTab?.id)
        let undo = env.sessionA.undoManager(for: tabID)
        undo.groupsByEvent = false

        _ = env.sessionA.slideInPDFs(from: [src1, src2], at: 1, tabID: tabID)
        let doc = try XCTUnwrap(env.sessionA.pdfDocuments[tabID])
        XCTAssertEqual(markers(in: doc), ["T-1", "P1-1", "P2-1", "P2-2"])

        undo.undo()
        XCTAssertEqual(markers(in: doc), ["T-1"])
    }

    func test_dragdrop_3_dropPDFAnywhereElseOpensTabInDroppedWorkspaceOrGroupWithoutSwitching() throws {
        let env = try makeEnv()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        env.coordinator.focusedSession = env.sessionA
        let pdfB = env.outside.appendingPathComponent("DroppedIntoB.pdf")
        let pdfGroup = env.outside.appendingPathComponent("DroppedIntoGroup.pdf")
        try makePDF(at: pdfB, marker: "B")
        try makePDF(at: pdfGroup, marker: "G")

        // Drop PDF onto workspace B while workspace A stays focused
        env.sessionB.receiveDroppedFile(pdfB, openInTab: true)
        XCTAssertTrue(env.coordinator.focusedSession === env.sessionA)
        XCTAssertTrue(env.sessionA.tabs.isEmpty)
        XCTAssertEqual(env.sessionB.tabs.map(\.filePath), [pdfB.standardizedFileURL.path])

        // Also test dropping into a WorkspaceGroup inside workspace B
        let group = env.coordinator.createGroup(name: "Exam", workspaceID: env.sessionB.workspace.id, color: .amber)
        env.sessionB.switchToGroup(group)
        env.sessionB.receiveDroppedFile(pdfGroup, openInTab: false)
        XCTAssertTrue(env.coordinator.focusedSession === env.sessionA)
        XCTAssertEqual(env.sessionB.activeGroup?.id, group.id)
        XCTAssertTrue(env.sessionB.tabs.contains(where: { $0.filePath == pdfGroup.standardizedFileURL.path }))
    }

    func test_dragdrop_4_foreignFileWorkspaceFolderByteUnchangedAndHiddenCacheCreated() throws {
        let env = try makeEnv()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let initialAContents = try FileManager.default.contentsOfDirectory(atPath: env.rootA.path)
        let foreignPDF = env.outside.appendingPathComponent("ForeignDoc.pdf")
        try makePDF(at: foreignPDF, marker: "F")

        env.sessionA.receiveDroppedFile(foreignPDF, openInTab: true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: env.rootA.path), initialAContents)

        let sessionID = env.coordinator.windowKey(for: env.sessionA)
        let entries = env.coordinator.foreignFileCache.sessionEntries(for: sessionID)
        XCTAssertEqual(entries.count, 1)
        let cacheURL = try XCTUnwrap(env.coordinator.foreignFileCache.cacheFileURL(for: entries.first))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path))
        XCTAssertFalse(cacheURL.path.hasPrefix(env.rootA.path))
        let resValues = try cacheURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(resValues.isExcludedFromBackup, true)
    }

    func test_dragdrop_5_closeForeignTabDeleteOriginalCmdShiftTReopensFromCacheAndRequiresSaveAs() throws {
        let env = try makeEnv()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let foreignPDF = env.outside.appendingPathComponent("WillDelete.pdf")
        try makePDF(at: foreignPDF, marker: "DEL")

        env.sessionA.receiveDroppedFile(foreignPDF, openInTab: true)
        let tabID = try XCTUnwrap(env.sessionA.activeTab?.id)
        env.sessionA.closeTab(tabID)
        XCTAssertTrue(env.sessionA.tabs.isEmpty)

        // Delete original file on disk, then reopen via Cmd+Shift+T (restoreLastClosed)
        try FileManager.default.removeItem(at: foreignPDF)
        XCTAssertFalse(FileManager.default.fileExists(atPath: foreignPDF.path))

        XCTAssertTrue(env.coordinator.restoreLastClosed(preferringSession: env.sessionA))
        let reopenedTab = try XCTUnwrap(env.sessionA.activeTab)
        XCTAssertTrue(reopenedTab.isOpenedFromMissingOriginalCache)
        XCTAssertTrue(env.sessionA.requiresSaveAs(for: reopenedTab.id))
        XCTAssertTrue(env.sessionA.statusMessage?.contains("original file not found, opened from session cache") ?? false)
        let reopenedDoc = try XCTUnwrap(env.sessionA.pdfDocuments[reopenedTab.id])
        XCTAssertEqual(markers(in: reopenedDoc), ["DEL-1"])

        // Saving asks Save As (does not recreate the deleted original path!)
        let saveAsDest = env.outside.appendingPathComponent("SavedElsewhere.pdf")
        var prompted = false
        env.sessionA.onRequestSaveAsURL = { _ in
            prompted = true
            return saveAsDest
        }
        XCTAssertTrue(env.sessionA.saveDocument(reopenedTab.id))
        XCTAssertTrue(prompted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: foreignPDF.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: saveAsDest.path))
    }

    func test_dragdrop_6_closeForeignTabOriginalIntactCmdShiftTReopensFreshOriginal() throws {
        let env = try makeEnv()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let foreignPDF = env.outside.appendingPathComponent("LiveOriginal.pdf")
        try makePDF(at: foreignPDF, marker: "V1")

        env.sessionA.receiveDroppedFile(foreignPDF, openInTab: true)
        let tabID = try XCTUnwrap(env.sessionA.activeTab?.id)
        env.sessionA.closeTab(tabID)

        // Overwrite original on disk while tab is closed
        try makePDF(at: foreignPDF, marker: "V2")
        XCTAssertTrue(env.coordinator.restoreLastClosed(preferringSession: env.sessionA))

        let restoredTab = try XCTUnwrap(env.sessionA.activeTab)
        XCTAssertFalse(restoredTab.isOpenedFromMissingOriginalCache)
        let doc = try XCTUnwrap(env.sessionA.pdfDocuments[restoredTab.id])
        XCTAssertEqual(markers(in: doc), ["V2-1"])
    }

    func test_dragdrop_7_quitRelaunchRestoresForeignTabSessionClosePurgesOrphanSwept() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-relaunch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("db.sqlite")
        let env = try makeEnv(persistentStoreURL: dbURL)
        let group = env.coordinator.createGroup(name: "Reading", workspaceID: env.sessionA.workspace.id, color: .amber)
        env.sessionA.switchToGroup(group)
        let foreignPDF = env.outside.appendingPathComponent("PersistedForeign.pdf")
        try makePDF(at: foreignPDF, marker: "RELAUNCH")

        env.sessionA.receiveDroppedFile(foreignPDF, openInTab: true)
        XCTAssertEqual(env.sessionA.tabs.count, 1)

        // Session close purges session cache folder
        let sessionKey = env.coordinator.windowKey(for: env.sessionA)
        let sessionDir = env.cacheBase.appendingPathComponent(sessionKey.uuidString, isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sessionDir.path))
        env.coordinator.closeWindow(for: env.sessionA)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sessionDir.path))

        // Simulate crash-orphaned folder in ForeignFiles cache
        let orphanID = UUID()
        let orphanDir = env.cacheBase.appendingPathComponent(orphanID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: orphanDir, withIntermediateDirectories: true)
        let orphanFile = orphanDir.appendingPathComponent("stale.pdf")
        try Data("orphan".utf8).write(to: orphanFile)

        // Relaunch coordinator pointing to same SQLite store & cache dir -> orphan swept, foreign tab restored
        let relaunchedStore = try WorkspaceStore(databaseURL: dbURL)
        let relaunchedCache = ForeignFileCacheService(baseDirectoryURL: env.cacheBase)
        let relaunchedCoordinator = AppCoordinator(store: relaunchedStore, foreignFileCache: relaunchedCache)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanDir.path))

        let restoredSession = relaunchedCoordinator.session(for: env.sessionA.workspace.id)
        XCTAssertEqual(restoredSession.activeGroup?.id, group.id)
        XCTAssertEqual(restoredSession.tabs.map(\.filePath), [foreignPDF.standardizedFileURL.path])
    }

    func test_dragdrop_8_dedupeCapExceededAndInWorkspaceSkipsCache() throws {
        let env = try makeEnv(capBytes: 100) // tiny 100-byte cap
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let wsPDF = env.rootA.appendingPathComponent("Inside.pdf")
        try makePDF(at: wsPDF, marker: "IN")
        env.sessionA.receiveDroppedFile(wsPDF, openInTab: true)
        let sessionKey = env.coordinator.windowKey(for: env.sessionA)
        XCTAssertTrue(env.coordinator.foreignFileCache.sessionEntries(for: sessionKey).isEmpty)

        // Cap exceeded still opens foreign file with warning and 0 cache files
        let bigForeign = env.outside.appendingPathComponent("TooLargeForCap.pdf")
        try makePDF(at: bigForeign, marker: "BIG")
        env.sessionA.receiveDroppedFile(bigForeign, openInTab: true)
        XCTAssertTrue(env.sessionA.tabs.contains(where: { $0.filePath == bigForeign.standardizedFileURL.path }))
        XCTAssertTrue(env.coordinator.foreignFileCache.sessionEntries(for: sessionKey).isEmpty)
        XCTAssertTrue(env.sessionA.statusMessage?.contains("500 MB") ?? false)

        // Dedupe with normal cap
        let env2 = try makeEnv()
        defer { try? FileManager.default.removeItem(at: env2.cleanupURL) }
        let dup1 = env2.outside.appendingPathComponent("Dup1.pdf")
        let dup2 = env2.outside.appendingPathComponent("Dup2.pdf")
        try makePDF(at: dup1, marker: "DUP")
        try FileManager.default.copyItem(at: dup1, to: dup2)
        env2.sessionA.receiveDroppedFile(dup1, openInTab: true)
        env2.sessionA.receiveDroppedFile(dup2, openInTab: true)
        let entries2 = env2.coordinator.foreignFileCache.sessionEntries(for: env2.coordinator.windowKey(for: env2.sessionA))
        XCTAssertEqual(entries2.count, 1)
    }

    func test_dragdrop_9_pageReorderDragInGalleryNotTreatedAsFileDrop() throws {
        let env = try makeEnv()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.rootA.appendingPathComponent("Reorder.pdf")
        try makePDF(at: targetURL, marker: "R", pageCount: 3)
        env.sessionA.openFile(targetURL)
        let tabID = try XCTUnwrap(env.sessionA.activeTab?.id)
        let doc = try XCTUnwrap(env.sessionA.pdfDocuments[tabID])
        let p0 = try XCTUnwrap(doc.page(at: 0))

        env.sessionA.movePDFPage(p0, to: 2, in: tabID)
        XCTAssertEqual(markers(in: doc), ["R-2", "R-3", "R-1"])
        XCTAssertEqual(env.sessionA.tabs.count, 1)
    }

    func test_dragdrop_10_nonPDFDropIsCopied() async throws {
        let env = try makeEnv()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let note = env.outside.appendingPathComponent("DroppedNote.md")
        try Data("# Hello".utf8).write(to: note)

        env.sessionA.receiveDroppedFile(note, openInTab: true)
        let copy = env.rootA.appendingPathComponent("DroppedNote.md")
        for _ in 0..<300 where env.sessionA.activeTab?.filePath != copy.path { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
    }
}
