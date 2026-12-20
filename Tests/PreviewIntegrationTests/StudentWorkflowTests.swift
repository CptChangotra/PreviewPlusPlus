import Foundation
import PDFKit
import PreviewAI
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import XCTest

/// Phase 1 Integration Tests & Phase 2 Stress/Memory Tests from spec.md.
final class StudentWorkflowTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewIntegrationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // Phase 1: Multi-workspace student workflow (PDFs, Markdown, Tags, Slide-in pages, Session Restore)
    func testTypicalStudentMultiWorkspaceWorkflow() throws {
        let dbURL = tempDir.appendingPathComponent("student.sqlite")
        let algoDir = tempDir.appendingPathComponent("Algorithms", isDirectory: true)
        let bioDir = tempDir.appendingPathComponent("Biology", isDirectory: true)
        try FileManager.default.createDirectory(at: algoDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bioDir, withIntermediateDirectories: true)

        let pdfEngine = PDFDocumentEngine()
        let fs = FileSystemService()
        let mdFormatter = MarkdownAutocompleteEngine()

        // Create two PDFs in Algorithms workspace
        let slidesURL = algoDir.appendingPathComponent("DP_Slides.pdf")
        let packetURL = algoDir.appendingPathComponent("Exam_Packet.pdf")

        let slidesDoc = PDFDocument()
        try pdfEngine.addPage(style: .blank, in: slidesDoc)
        try pdfEngine.addPage(style: .grid, in: slidesDoc)
        try pdfEngine.save(slidesDoc, to: slidesURL)

        let packetDoc = PDFDocument()
        try pdfEngine.addPage(style: .ruled, in: packetDoc)
        try pdfEngine.save(packetDoc, to: packetURL)

        // Slide page 2 of DP_Slides into Exam_Packet and save
        let openedPacket = try pdfEngine.openDocument(at: packetURL)
        let openedSlides = try pdfEngine.openDocument(at: slidesURL)
        pdfEngine.slideInPages(from: openedSlides, pageIndices: IndexSet([1]), into: openedPacket, at: 1)
        try pdfEngine.save(openedPacket, to: packetURL)

        // Create and auto-format a Markdown study note
        let noteURL = try fs.createMarkdownNote(named: "DP Summary", in: algoDir)
        let formattedNote = mdFormatter.formatDocument("#DP Summary\n- [ ] Review [[Exam_Packet]]\n")
        try formattedNote.write(to: noteURL, atomically: true, encoding: .utf8)

        // Create Biology workspace file
        let bioPDF = bioDir.appendingPathComponent("Genetics.pdf")
        let bioDoc = PDFDocument()
        try pdfEngine.addPage(style: .blank, in: bioDoc)
        try pdfEngine.save(bioDoc, to: bioPDF)

        let algoID = UUID()
        let bioID = UUID()
        let packetTabID = UUID()

        // Persist session
        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(Workspace(id: algoID, name: "Algorithms", rootPath: algoDir.path, color: .ocean))
            try store.saveWorkspace(Workspace(id: bioID, name: "Biology", rootPath: bioDir.path, color: .sage))

            try store.setTag(.doing, for: packetURL.path, in: algoID)
            try store.setTag(.todo, for: slidesURL.path, in: algoID)
            try store.setTag(.done, for: bioPDF.path, in: bioID)

            try store.saveTabs([
                TabState(id: packetTabID, workspaceID: algoID, filePath: packetURL.path, pdfPageIndex: 1, orderIndex: 0),
                TabState(workspaceID: algoID, filePath: noteURL.path, orderIndex: 1)
            ], for: algoID)
            try store.saveUIState(WorkspaceUIState(workspaceID: algoID, activeTabID: packetTabID))

            var settings = AppSettings(isAIEnabled: false, defaultMarkdownViewMode: .readOnly, lastActiveWorkspaceID: algoID)
            settings.isAIEnabled = false
            try store.saveSettings(settings)
        }

        // Simulate app relaunch
        let relaunchedStore = try WorkspaceStore(databaseURL: dbURL)
        let settings = try relaunchedStore.fetchSettings()
        XCTAssertFalse(settings.isAIEnabled)
        XCTAssertEqual(settings.lastActiveWorkspaceID, algoID)

        let algoTabs = try relaunchedStore.fetchTabs(for: algoID)
        XCTAssertEqual(algoTabs.count, 2)
        XCTAssertEqual(algoTabs[0].pdfPageIndex, 1)

        let restoredPacket = try pdfEngine.openDocument(at: algoTabs[0].fileURL)
        XCTAssertEqual(restoredPacket.pageCount, 2)

        let algoTags = try relaunchedStore.fetchTags(for: algoID)
        let filteredDoing = fs.buildTree(at: algoDir, tagMap: algoTags, filterTag: .doing)
        XCTAssertEqual(filteredDoing.map(\.name), ["Exam_Packet.pdf"])
    }

    // Phase 2: Stress test (large folder scan, multi-workspace tab persistence, 40-page PDF batch)
    func testWorkspaceStressAndPDFBatchPerformance() throws {
        let store = try WorkspaceStore(inMemory: true)
        let fs = FileSystemService()
        let pdfEngine = PDFDocumentEngine()

        // Create 200 markdown files across 10 folders
        for folderIdx in 0..<10 {
            let folder = tempDir.appendingPathComponent("Week_\(folderIdx)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for fileIdx in 0..<20 {
                let file = folder.appendingPathComponent("Note_\(fileIdx).md")
                try "# Note \(fileIdx)\n".write(to: file, atomically: true, encoding: .utf8)
            }
        }

        let startScan = CFAbsoluteTimeGetCurrent()
        let tree = fs.buildTree(at: tempDir)
        let scanDuration = CFAbsoluteTimeGetCurrent() - startScan
        XCTAssertEqual(tree.count, 10)
        XCTAssertLessThan(scanDuration, 2.0)

        // Persist 5 workspaces with 15 tabs each (75 tabs total)
        for wsIndex in 0..<5 {
            let ws = Workspace(name: "Course \(wsIndex)", rootPath: tempDir.path, color: .slate, sortOrder: wsIndex)
            try store.saveWorkspace(ws)
            let tabs = (0..<15).map { tabIndex in
                TabState(
                    workspaceID: ws.id,
                    filePath: tempDir.appendingPathComponent("Week_0/Note_\(tabIndex).md").path,
                    orderIndex: tabIndex
                )
            }
            try store.saveTabs(tabs, for: ws.id)
        }
        XCTAssertEqual(try store.fetchWorkspaces().count, 5)

        // Build & thumbnail a 40-page PDF
        let largeDoc = PDFDocument()
        for _ in 0..<40 {
            try pdfEngine.addPage(style: .ruled, in: largeDoc)
        }
        XCTAssertEqual(largeDoc.pageCount, 40)
        for i in 0..<40 {
            XCTAssertNotNil(pdfEngine.thumbnail(for: largeDoc, pageIndex: i, size: CGSize(width: 90, height: 120)))
        }
    }
}
