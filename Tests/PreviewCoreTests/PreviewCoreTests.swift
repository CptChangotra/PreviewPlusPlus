import Foundation
@testable import PreviewCore
import XCTest

final class PreviewCoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testWorkspaceAndTabPersistenceAcrossReopen() throws {
        let dbURL = tempDir.appendingPathComponent("test.sqlite")
        let wsID = UUID()
        let tab1ID = UUID()
        let tab2ID = UUID()

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            let ws = Workspace(id: wsID, name: "CS101", rootPath: tempDir.path, color: .ocean)
            try store.saveWorkspace(ws)

            let tabs = [
                TabState(id: tab1ID, workspaceID: wsID, filePath: "/tmp/lecture1.pdf", pdfPageIndex: 14, zoomScale: 1.25, orderIndex: 0),
                TabState(id: tab2ID, workspaceID: wsID, filePath: "/tmp/notes.md", scrollOffsetY: 320, orderIndex: 1)
            ]
            try store.saveTabs(tabs, for: wsID)
            try store.saveUIState(WorkspaceUIState(
                workspaceID: wsID,
                activeTabID: tab1ID,
                isLeftSidebarVisible: false,
                isRightInspectorVisible: true,
                activeTagFilter: .doing
            ))
        }

        // Reopen store from disk and verify exact restoration
        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let workspaces = try reopened.fetchWorkspaces()
        XCTAssertEqual(workspaces.count, 1)
        XCTAssertEqual(workspaces[0].name, "CS101")
        XCTAssertEqual(workspaces[0].color, .ocean)

        let restoredTabs = try reopened.fetchTabs(for: wsID)
        XCTAssertEqual(restoredTabs.count, 2)
        XCTAssertEqual(restoredTabs[0].pdfPageIndex, 14)
        XCTAssertEqual(restoredTabs[0].zoomScale, 1.25, accuracy: 0.001)
        XCTAssertEqual(restoredTabs[1].kind, .markdown)

        let ui = try reopened.fetchUIState(for: wsID)
        XCTAssertEqual(ui.activeTabID, tab1ID)
        XCTAssertFalse(ui.isLeftSidebarVisible)
        XCTAssertTrue(ui.isRightInspectorVisible)
        XCTAssertEqual(ui.activeTagFilter, .doing)
    }

    func testDocumentTagsPerWorkspace() throws {
        let store = try WorkspaceStore(inMemory: true)
        let wsA = Workspace(name: "Math", color: .sage)
        let wsB = Workspace(name: "Physics", color: .amber)
        try store.saveWorkspace(wsA)
        try store.saveWorkspace(wsB)

        let sharedPDF = "/tmp/syllabus.pdf"
        try store.setTag(.todo, for: sharedPDF, in: wsA.id)
        try store.setTag(.done, for: sharedPDF, in: wsB.id)

        XCTAssertEqual(try store.fetchTags(for: wsA.id)[sharedPDF], .todo)
        XCTAssertEqual(try store.fetchTags(for: wsB.id)[sharedPDF], .done)

        try store.setTag(.none, for: sharedPDF, in: wsA.id)
        XCTAssertNil(try store.fetchTags(for: wsA.id)[sharedPDF])
    }

    func testFileSystemServiceTreeFilteringAndNoteCreation() throws {
        let fs = FileSystemService()
        let sub = tempDir.appendingPathComponent("Lectures", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

        let pdfURL = sub.appendingPathComponent("Week1.pdf")
        let imgURL = tempDir.appendingPathComponent("diagram.png")
        let ignoredURL = tempDir.appendingPathComponent("random.bin")
        let hiddenURL = tempDir.appendingPathComponent(".DS_Store")

        try Data().write(to: pdfURL)
        try Data().write(to: imgURL)
        try Data().write(to: ignoredURL)
        try Data().write(to: hiddenURL)

        let note1 = try fs.createMarkdownNote(named: "Summary", in: tempDir)
        let note2 = try fs.createMarkdownNote(named: "Summary", in: tempDir)
        XCTAssertEqual(note1.lastPathComponent, "Summary.md")
        XCTAssertEqual(note2.lastPathComponent, "Summary 2.md")

        let tree = fs.buildTree(at: tempDir)
        XCTAssertEqual(tree.first?.isDirectory, true)
        XCTAssertEqual(tree.first?.name, "Lectures")
        XCTAssertFalse(tree.contains { $0.name == "random.bin" || $0.name == ".DS_Store" })

        let filtered = fs.buildTree(
            at: tempDir,
            tagMap: [pdfURL.standardizedFileURL.path: .todo],
            filterTag: .todo
        )
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered[0].children.map(\.name), ["Week1.pdf"])
    }

    func testSignatureAndSettingsPersistence() throws {
        let store = try WorkspaceStore(inMemory: true)
        let sigData = Data([0x89, 0x50, 0x4E, 0x47])
        let sig = SavedSignature(name: "Primary", pngData: sigData)
        try store.saveSignature(sig)

        let loaded = try store.fetchSignatures()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].pngData, sigData)

        var settings = try store.fetchSettings()
        XCTAssertFalse(settings.isAIEnabled)
        settings.isAIEnabled = true
        settings.defaultMarkdownViewMode = .preview
        try store.saveSettings(settings)

        let reloaded = try store.fetchSettings()
        XCTAssertTrue(reloaded.isAIEnabled)
        XCTAssertEqual(reloaded.defaultMarkdownViewMode, .preview)
    }

    func testSplitPaneDynamicFittingAndMinimumWidthClamping() {
        let calc = SplitPaneLayoutCalculator()
        let wsID = UUID()

        // Default minimum width is 340 pt (+ 1 pt divider)
        XCTAssertEqual(calc.maxVisiblePanes(for: 600), 1)
        XCTAssertEqual(calc.maxVisiblePanes(for: 700), 2)
        XCTAssertEqual(calc.maxVisiblePanes(for: 1050), 3)
        XCTAssertEqual(calc.maxVisiblePanes(for: 1400), 4)

        let p1 = SplitPaneState(workspaceID: wsID, weight: 0.1, orderIndex: 0) // very small ratio -> should clamp to min
        let p2 = SplitPaneState(workspaceID: wsID, weight: 0.6, orderIndex: 1)
        let p3 = SplitPaneState(workspaceID: wsID, weight: 0.3, orderIndex: 2)

        // At 1100 pt width, p1 and p3 both clamp to 340 pt and p2 takes the remaining 418 pt
        let tightLayout = calc.resolveLayout(
            panes: [p1, p2, p3],
            focusedPaneID: p3.id,
            availableWidth: 1100,
            minimumPaneWidth: 340,
            dividerWidth: 1
        )
        XCTAssertEqual(tightLayout.visiblePanes.count, 3)
        XCTAssertTrue(tightLayout.hiddenPanes.isEmpty)
        XCTAssertEqual(tightLayout.visiblePanes[0].width, 340, accuracy: 0.5)
        XCTAssertEqual(tightLayout.visiblePanes[1].width, 418, accuracy: 0.5)
        XCTAssertEqual(tightLayout.visiblePanes[2].width, 340, accuracy: 0.5)

        // At 1400 pt width, only p1 clamps to 340 pt while p2 & p3 share remaining width in exact 2:1 ratio
        let wideLayout = calc.resolveLayout(
            panes: [p1, p2, p3],
            focusedPaneID: p3.id,
            availableWidth: 1400,
            minimumPaneWidth: 340,
            dividerWidth: 1
        )
        XCTAssertEqual(wideLayout.visiblePanes[0].width, 340, accuracy: 0.5)
        XCTAssertEqual(
            wideLayout.visiblePanes[1].width / wideLayout.visiblePanes[2].width,
            2.0,
            accuracy: 0.01
        )

        // When narrowed to 720 pt, only 2 panes fit and focused p3 stays visible
        let narrowLayout = calc.resolveLayout(
            panes: [p1, p2, p3],
            focusedPaneID: p3.id,
            availableWidth: 720,
            minimumPaneWidth: 340,
            dividerWidth: 1
        )
        XCTAssertEqual(narrowLayout.visiblePanes.count, 2)
        XCTAssertTrue(narrowLayout.visiblePanes.contains { $0.id == p3.id })
        XCTAssertEqual(narrowLayout.hiddenPanes.map(\.id), [p1.id])

        // Dragging divider respects minimum width on both panes
        let draggedWeights = calc.updatedWeightsAfterDrag(
            visiblePanes: wideLayout.visiblePanes,
            leftIndex: 0,
            deltaX: -200,
            minimumPaneWidth: 340
        )
        XCTAssertEqual(draggedWeights.count, 3)
        XCTAssertGreaterThanOrEqual(draggedWeights[p1.id] ?? 0, 340.0 / 1398.0 - 0.001)
        XCTAssertGreaterThanOrEqual(draggedWeights[p2.id] ?? 0, 340.0 / 1398.0 - 0.001)
    }

    func testSplitPaneSQLitePersistence() throws {
        let dbURL = tempDir.appendingPathComponent("panes.sqlite")
        let wsID = UUID()
        let tab1 = UUID()
        let tab2 = UUID()
        let pane1 = SplitPaneState(workspaceID: wsID, tabID: tab1, weight: 0.65, orderIndex: 0)
        let pane2 = SplitPaneState(workspaceID: wsID, tabID: tab2, weight: 0.35, orderIndex: 1)

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(Workspace(id: wsID, name: "Split WS", color: .lavender))
            try store.saveSplitPanes([pane1, pane2], for: wsID)
            try store.saveUIState(WorkspaceUIState(workspaceID: wsID, activeTabID: tab2, focusedPaneID: pane2.id))
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let restoredPanes = try reopened.fetchSplitPanes(for: wsID)
        XCTAssertEqual(restoredPanes.count, 2)
        XCTAssertEqual(restoredPanes[0].tabID, tab1)
        XCTAssertEqual(restoredPanes[0].weight, 0.65, accuracy: 0.001)
        XCTAssertEqual(restoredPanes[1].tabID, tab2)
        XCTAssertEqual(restoredPanes[1].weight, 0.35, accuracy: 0.001)

        let restoredUI = try reopened.fetchUIState(for: wsID)
        XCTAssertEqual(restoredUI.focusedPaneID, pane2.id)
    }
}
