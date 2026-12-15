import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import XCTest

@MainActor
final class SplitPaneOpenBehaviorTests: XCTestCase {
    private func makePDF(at url: URL, pageCount: Int = 1) throws {
        let doc = PDFDocument()
        let engine = PDFDocumentEngine()
        for _ in 0..<pageCount {
            try engine.addPage(style: .blank, in: doc)
        }
        XCTAssertTrue(doc.write(to: url))
    }

    private func makeMarkdown(at url: URL, content: String) throws {
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    private func makeSession(in dir: URL) throws -> (WorkspaceSessionController, AppCoordinator) {
        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "SplitOpenWS", rootPath: dir.path)
        try store.saveWorkspace(ws)
        let coordinator = AppCoordinator(store: store)
        return (coordinator.session(for: ws.id), coordinator)
    }

    private func openSplitPair(
        session: WorkspaceSessionController,
        left: URL,
        right: URL
    ) throws -> (leftID: UUID, rightID: UUID) {
        session.openFile(left, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let leftID = try XCTUnwrap(session.activeTab?.id)
        session.openFile(right, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let rightID = try XCTUnwrap(session.activeTab?.id)
        session.splitFocusedPane(withTabID: leftID)
        XCTAssertEqual(session.panes.count, 2)
        return (leftID, rightID)
    }

    func testSingleClickReplacesFocusedPaneAndPreservesOtherPaneAndTabCount() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appendingPathComponent("A.md")
        let b = dir.appendingPathComponent("B.md")
        let c = dir.appendingPathComponent("C.md")
        let d = dir.appendingPathComponent("D.md")
        try makeMarkdown(at: a, content: "# A")
        try makeMarkdown(at: b, content: "# B")
        try makeMarkdown(at: c, content: "# C")
        try makeMarkdown(at: d, content: "# D")

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator
        let (leftID, rightID) = try openSplitPair(session: session, left: a, right: b)

        // Focus left pane and single-click C.md
        session.focusPane(leftID)
        session.openFile(c, inNewTab: false, allowOutsideWorkspacePrompt: false)

        XCTAssertEqual(session.tabs.count, 2)
        XCTAssertEqual(session.panes.count, 2)
        let panePaths = session.panes.compactMap { pane in
            session.tabs.first(where: { $0.id == pane.tabID })?.filePath
        }
        XCTAssertTrue(panePaths.contains(c.standardizedFileURL.path))
        XCTAssertTrue(panePaths.contains(b.standardizedFileURL.path))
        XCTAssertFalse(panePaths.contains(a.standardizedFileURL.path))

        // Focus right pane and single-click D.md
        session.focusPane(rightID)
        session.openFile(d, inNewTab: false, allowOutsideWorkspacePrompt: false)

        XCTAssertEqual(session.tabs.count, 2)
        XCTAssertEqual(session.panes.count, 2)
        let updatedPaths = session.panes.compactMap { pane in
            session.tabs.first(where: { $0.id == pane.tabID })?.filePath
        }
        XCTAssertTrue(updatedPaths.contains(c.standardizedFileURL.path))
        XCTAssertTrue(updatedPaths.contains(d.standardizedFileURL.path))
        XCTAssertFalse(updatedPaths.contains(b.standardizedFileURL.path))
    }

    func testCmdClickInSplitViewOpensNewTabRightAfterSplitGroupEvenIfOpenInOtherPane() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appendingPathComponent("A.md")
        let b = dir.appendingPathComponent("B.md")
        let e = dir.appendingPathComponent("E.md")
        let z = dir.appendingPathComponent("Z.md")
        try makeMarkdown(at: a, content: "# A")
        try makeMarkdown(at: b, content: "# B")
        try makeMarkdown(at: e, content: "# E")
        try makeMarkdown(at: z, content: "# Z")

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator
        session.openFile(z, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let (leftID, _) = try openSplitPair(session: session, left: a, right: b)
        session.focusPane(leftID)

        // Move split group tabs before trailing standalone tab Z if needed; find group's last index
        let splitGroupID = try XCTUnwrap(session.tabs.first(where: { $0.id == leftID })?.splitGroupID)
        let groupLastIdx = try XCTUnwrap(session.tabs.lastIndex(where: { $0.splitGroupID == splitGroupID }))

        // Cmd+click E.md opens new standalone tab immediately after the split group
        session.openFile(e, inNewTab: true, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.tabs.count, 4)
        XCTAssertEqual(session.tabs[groupLastIdx + 1].filePath, e.standardizedFileURL.path)
        XCTAssertNil(session.tabs[groupLastIdx + 1].splitGroupID)
        XCTAssertEqual(session.tabs.filter { $0.splitGroupID == splitGroupID }.count, 2)

        // Return focus to split group, then cmd+click B.md (open in other pane) -> opens another tab
        session.selectTab(leftID)
        session.openFile(b, inNewTab: true, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.tabs.count, 5)
        XCTAssertEqual(session.activeTab?.filePath, b.standardizedFileURL.path)
        XCTAssertNil(session.activeTab?.splitGroupID)
    }

    func testSingleClickFileOpenInOtherOrActivePaneFocusesWithoutDuplicate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appendingPathComponent("A.md")
        let b = dir.appendingPathComponent("B.md")
        try makeMarkdown(at: a, content: "# A")
        try makeMarkdown(at: b, content: "# B")

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator
        let (leftID, rightID) = try openSplitPair(session: session, left: a, right: b)

        // Clicking A when left is active does nothing
        session.focusPane(leftID)
        session.openFile(a, inNewTab: false, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.uiState.focusedPaneID, leftID)
        XCTAssertEqual(session.tabs.count, 2)

        // Clicking B while left is active focuses right pane instead of duplicating
        session.openFile(b, inNewTab: false, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.uiState.focusedPaneID, rightID)
        XCTAssertEqual(session.activeTab?.id, rightID)
        XCTAssertEqual(session.tabs.count, 2)
    }

    func testSinglePaneBehaviorRemainsUnchanged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appendingPathComponent("A.md")
        let b = dir.appendingPathComponent("B.md")
        let c = dir.appendingPathComponent("C.md")
        try makeMarkdown(at: a, content: "# A")
        try makeMarkdown(at: b, content: "# B")
        try makeMarkdown(at: c, content: "# C")

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator
        session.openFile(a, inNewTab: false, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.tabs.count, 1)

        // Clean single-pane tab is replaced on single click
        session.openFile(b, inNewTab: false, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.tabs.count, 1)
        XCTAssertEqual(session.activeTab?.filePath, b.standardizedFileURL.path)

        // Dirty single-pane tab is kept and opens a new tab (existing behavior)
        guard let dirtyID = session.activeTab?.id else { return XCTFail() }
        session.updateMarkdownText("# Edited B", for: dirtyID)
        session.openFile(c, inNewTab: false, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.tabs.count, 2)
        XCTAssertEqual(session.activeTab?.filePath, c.standardizedFileURL.path)
    }

    func testAutosavesDirtyPDFAndMarkdownAndUntitledNoteOnSplitReplace() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("Doc.pdf")
        let mdURL = dir.appendingPathComponent("Note.md")
        let targetURL = dir.appendingPathComponent("Target.md")
        try makePDF(at: pdfURL)
        try makeMarkdown(at: mdURL, content: "# Original")
        try makeMarkdown(at: targetURL, content: "# Target")

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator
        let (leftPDFID, rightMDID) = try openSplitPair(session: session, left: pdfURL, right: mdURL)

        // Modify PDF annotations in left pane without manually saving
        let pdfDoc = try XCTUnwrap(session.pdfDocuments[leftPDFID])
        let page = try XCTUnwrap(pdfDoc.page(at: 0))
        let annotation = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 80, height: 30), forType: .highlight, withProperties: nil)
        page.addAnnotation(annotation)
        session.pdfDirtyTabs.insert(leftPDFID)

        session.focusPane(leftPDFID)
        session.openFile(targetURL, inNewTab: false, allowOutsideWorkspacePrompt: false)

        // PDF annotation must be persisted to disk
        let reloadedPDF = try XCTUnwrap(PDFDocument(url: pdfURL))
        XCTAssertFalse((reloadedPDF.page(at: 0)?.annotations ?? []).isEmpty)

        // Modify Markdown in right pane without saving manually
        session.focusPane(rightMDID)
        session.updateMarkdownText("# Autosaved Markdown", for: rightMDID)
        XCTAssertTrue(session.markdownDirtyTabs.contains(rightMDID))

        session.openFile(pdfURL, inNewTab: false, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(try String(contentsOf: mdURL, encoding: .utf8), "# Autosaved Markdown")

        // Untitled note in a fresh split pair autosaves cleanly before being replaced
        let partnerURL = dir.appendingPathComponent("Partner.md")
        try makeMarkdown(at: partnerURL, content: "# Partner")
        session.openFile(partnerURL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let partnerID = try XCTUnwrap(session.activeTab?.id)

        let untitled = session.openUntitledMarkdownTab(title: "Untitled.md", initialText: "# Untitled Draft")
        session.splitFocusedPane(withTabID: partnerID)
        XCTAssertEqual(session.panes.count, 2)
        XCTAssertTrue(session.panes.contains(where: { $0.tabID == untitled.id }))
        session.focusPane(untitled.id)

        let extraURL = dir.appendingPathComponent("Extra.md")
        try makeMarkdown(at: extraURL, content: "# Extra")
        session.openFile(extraURL, inNewTab: false, allowOutsideWorkspacePrompt: false)

        let mdFiles = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Untitled") && $0.pathExtension == "md" }
        XCTAssertEqual(mdFiles.count, 1)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(mdFiles.first), encoding: .utf8), "# Untitled Draft")
    }

    func testBackForwardHistoryWorksAcrossReplacedDocumentsInSplitPane() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appendingPathComponent("A.md")
        let b = dir.appendingPathComponent("B.md")
        let c = dir.appendingPathComponent("C.pdf")
        try makeMarkdown(at: a, content: "# A")
        try makeMarkdown(at: b, content: "# B")
        try makePDF(at: c)

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator
        let (leftID, _) = try openSplitPair(session: session, left: a, right: b)
        session.focusPane(leftID)

        session.openFile(c, inNewTab: false, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.activeTab?.filePath, c.standardizedFileURL.path)
        XCTAssertTrue(session.canGoBack)

        XCTAssertTrue(session.navigateBack())
        XCTAssertEqual(session.activeTab?.filePath, a.standardizedFileURL.path)
        XCTAssertEqual(session.activeTab?.kind, .markdown)
        XCTAssertTrue(session.canGoForward)

        XCTAssertTrue(session.navigateForward())
        XCTAssertEqual(session.activeTab?.filePath, c.standardizedFileURL.path)
        XCTAssertEqual(session.activeTab?.kind, .pdf)
    }

    func testDropTargetPaneDetectionOpensInDroppedPane() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = dir.appendingPathComponent("A.md")
        let b = dir.appendingPathComponent("B.md")
        let c = dir.appendingPathComponent("C.md")
        try makeMarkdown(at: a, content: "# A")
        try makeMarkdown(at: b, content: "# B")
        try makeMarkdown(at: c, content: "# C")

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator
        let (leftID, rightID) = try openSplitPair(session: session, left: a, right: b)

        let paneFrames: [UUID: CGRect] = [
            leftID: CGRect(x: 0, y: 0, width: 400, height: 600),
            rightID: CGRect(x: 400, y: 0, width: 400, height: 600)
        ]
        let droppedPane = WorkspaceWindowFileDropDelegate.targetPaneID(
            at: CGPoint(x: 600, y: 300),
            paneFrames: paneFrames,
            session: session
        )
        XCTAssertEqual(droppedPane, rightID)

        session.focusPane(leftID)
        session.receiveDroppedFile(c, openInTab: false, targetPaneID: droppedPane)
        let panePaths = session.panes.compactMap { pane in
            session.tabs.first(where: { $0.id == pane.tabID })?.filePath
        }
        XCTAssertTrue(panePaths.contains(a.standardizedFileURL.path))
        XCTAssertTrue(panePaths.contains(c.standardizedFileURL.path))
        XCTAssertFalse(panePaths.contains(b.standardizedFileURL.path))
    }
}
