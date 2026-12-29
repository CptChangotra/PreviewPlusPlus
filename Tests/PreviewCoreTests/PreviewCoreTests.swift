import AppKit
import Foundation
import PDFKit
@testable import PreviewCore
import WebKit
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

    func testLeftPaneSpacesDefaultToVisibleAndCanBeHiddenPersistently() throws {
        let url = tempDir.appendingPathComponent("sidebar.sqlite")
        do {
            let store = try WorkspaceStore(databaseURL: url)
            var settings = try store.fetchSettings()
            XCTAssertEqual(settings.visibleSidebarSpaces, SidebarSpace.allCases)
            settings.hiddenSidebarSpaces = [.directory, .notes, .verticalTabs]
            try store.saveSettings(settings)
        }

        let store = try WorkspaceStore(databaseURL: url)
        var settings = try store.fetchSettings()
        XCTAssertEqual(settings.visibleSidebarSpaces, [.pdfPages, .outline])
        XCTAssertEqual(settings.visibleSidebarSpace(preferred: .directory), .pdfPages)
        XCTAssertEqual(settings.visibleSidebarSpace(preferred: .outline), .outline)
        settings.hiddenSidebarSpaces = Set(SidebarSpace.allCases)
        try store.saveSettings(settings)
        XCTAssertNil(try store.fetchSettings().visibleSidebarSpace(preferred: .directory))
    }

    @MainActor
    func testDocumentClicksReachOnlyTheNativeViewUnderThePointer() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 100),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let markdownEditor = NSScrollView()
        markdownEditor.documentView = NSTextView(frame: NSRect(x: 0, y: 0, width: 90, height: 100))
        let documents: [NSView] = [PDFView(), markdownEditor, WKWebView(), WKWebView()]
        var clicked: [Int] = []
        let monitors = documents.enumerated().map { index, view in
            view.frame = NSRect(x: index * 100, y: 0, width: 90, height: 100)
            content.addSubview(view)
            return DocumentClickMonitor(view: view, onClick: { clicked.append(index) })
        }

        for (index, document) in documents.enumerated() {
            let point = document.convert(NSPoint(x: 40, y: 40), to: nil)
            let click = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: index, clickCount: 1, pressure: 1
            ))
            for monitor in monitors {
                XCTAssertTrue(monitor.handle(click) === click)
            }
            XCTAssertEqual(clicked, Array(0...index))
        }

        // A control above a reader owns the click at that location.
        let overlay = NSButton(frame: NSRect(x: 325, y: 25, width: 30, height: 30))
        content.addSubview(overlay)
        let point = overlay.convert(NSPoint(x: 15, y: 15), to: nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 4, clickCount: 1, pressure: 1
        ))
        XCTAssertTrue(monitors[3].handle(click) === click)
        XCTAssertEqual(clicked, [0, 1, 2, 3])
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
        let binaryURL = tempDir.appendingPathComponent("random.bin")
        let hiddenURL = tempDir.appendingPathComponent(".DS_Store")

        try Data().write(to: pdfURL)
        try Data().write(to: imgURL)
        try Data().write(to: binaryURL)
        try Data().write(to: hiddenURL)

        let note1 = try fs.createMarkdownNote(named: "Summary", in: tempDir)
        let note2 = try fs.createMarkdownNote(named: "Summary", in: tempDir)
        XCTAssertEqual(note1.lastPathComponent, "Summary.md")
        XCTAssertEqual(note2.lastPathComponent, "Summary 2.md")

        let tree = fs.buildTree(at: tempDir)
        XCTAssertEqual(tree.first?.isDirectory, true)
        XCTAssertEqual(tree.first?.name, "Lectures")
        XCTAssertEqual(tree.first { $0.name == "random.bin" }?.kind, .unsupported)
        XCTAssertFalse(tree.contains { $0.name == ".DS_Store" })
        XCTAssertFalse(fs.listSupportedFiles(at: tempDir).contains(binaryURL))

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
        XCTAssertNil(settings.askProviderID)
        try store.saveSettings(settings)
        XCTAssertNil(try store.fetchSettings().askProviderID)
        settings.isAIEnabled = true
        settings.defaultMarkdownViewMode = .readOnly
        try store.saveSettings(settings)

        let reloaded = try store.fetchSettings()
        XCTAssertTrue(reloaded.isAIEnabled)
        XCTAssertEqual(reloaded.defaultMarkdownViewMode, .readOnly)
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

    func testSidebarExpandedFoldersDefaultCollapsedAndPersist() throws {
        let dbURL = tempDir.appendingPathComponent("folders.sqlite")
        let wsID = UUID()
        let folderA = tempDir.appendingPathComponent("Week1", isDirectory: true).path
        let folderB = tempDir.appendingPathComponent("Week2", isDirectory: true).path

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(Workspace(id: wsID, name: "CS", color: .sage))
            // Default on first run: all folders collapsed
            XCTAssertTrue(try store.fetchExpandedFolders(for: wsID).isEmpty)

            try store.setFolderExpanded(true, folderPath: folderA, in: wsID)
            try store.setFolderExpanded(true, folderPath: folderB, in: wsID)
            try store.setFolderExpanded(false, folderPath: folderA, in: wsID)
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let expanded = try reopened.fetchExpandedFolders(for: wsID)
        XCTAssertEqual(expanded, [URL(fileURLWithPath: folderB).standardizedFileURL.path])
    }

    func testWorkspaceScopedQuickOpenSearch() throws {
        let fs = FileSystemService()
        let wsA = tempDir.appendingPathComponent("WS_A", isDirectory: true)
        let wsB = tempDir.appendingPathComponent("WS_B", isDirectory: true)
        let subA = wsA.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: subA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsB, withIntermediateDirectories: true)

        try "# Algo\n".write(to: subA.appendingPathComponent("Algorithms.md"), atomically: true, encoding: .utf8)
        try Data().write(to: wsA.appendingPathComponent("Algebra.pdf"))
        try "# Bio\n".write(to: wsB.appendingPathComponent("Biology.md"), atomically: true, encoding: .utf8)

        let results = fs.searchWorkspaceFiles(query: "alg", in: wsA)
        XCTAssertEqual(results.map(\.fileName), ["Algebra.pdf", "Algorithms.md"])
        XCTAssertFalse(results.contains { $0.fileName == "Biology.md" })

        let fuzzy = fs.searchWorkspaceFiles(query: "lgr", in: wsA)
        XCTAssertTrue(fuzzy.contains { $0.fileName == "Algorithms.md" })
    }

    func testWorkspaceAndIndependentGroupsPersistenceAndTitles() throws {
        let dbURL = tempDir.appendingPathComponent("groups.sqlite")
        let wsID = UUID()
        let wsGroupID = UUID()
        let indGroupID = UUID()

        let file1 = tempDir.appendingPathComponent("lecture.pdf").path
        let file2 = tempDir.appendingPathComponent("summary.md").path

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(Workspace(id: wsID, name: "CS101", rootPath: tempDir.path, color: .ocean))

            let wsGroup = WorkspaceGroup(
                id: wsGroupID,
                name: "Midterm Prep",
                workspaceID: wsID,
                color: .sage,
                filePaths: [file1, file2]
            )
            let indGroup = WorkspaceGroup(
                id: indGroupID,
                name: "Reading List",
                workspaceID: nil,
                color: .lavender,
                filePaths: [file2]
            )

            XCTAssertFalse(wsGroup.isIndependent)
            XCTAssertEqual(wsGroup.headerTitle(parentWorkspaceName: "CS101"), "CS101 >> Midterm Prep")

            XCTAssertTrue(indGroup.isIndependent)
            XCTAssertEqual(indGroup.headerTitle(parentWorkspaceName: "CS101"), "Reading List")

            try store.saveGroup(wsGroup)
            try store.saveGroup(indGroup)

            let tab = TabState(workspaceID: wsGroupID, filePath: file1, pdfPageIndex: 5)
            try store.saveGroupTabs([tab], for: wsGroupID)
            try store.saveGroupUIState(WorkspaceUIState(workspaceID: wsGroupID, activeTabID: tab.id), for: wsGroupID)
            try store.setGroupTag(.doing, for: file1, in: wsGroupID)

            let settings = AppSettings(isAIEnabled: false, defaultMarkdownViewMode: .readOnly, lastActiveWorkspaceID: wsID, lastActiveGroupID: indGroupID)
            try store.saveSettings(settings)
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let groups = try reopened.fetchGroups()
        XCTAssertEqual(groups.count, 2)

        let restoredWSGroup = try XCTUnwrap(groups.first { $0.id == wsGroupID })
        XCTAssertEqual(restoredWSGroup.workspaceID, wsID)
        XCTAssertEqual(restoredWSGroup.filePaths.count, 2)
        XCTAssertEqual(try reopened.fetchGroupTabs(for: wsGroupID).first?.pdfPageIndex, 5)
        XCTAssertEqual(try reopened.fetchGroupTags(for: wsGroupID)[URL(fileURLWithPath: file1).standardizedFileURL.path], .doing)

        let restoredIndGroup = try XCTUnwrap(groups.first { $0.id == indGroupID })
        XCTAssertNil(restoredIndGroup.workspaceID)
        XCTAssertTrue(restoredIndGroup.isIndependent)

        let settings = try reopened.fetchSettings()
        XCTAssertEqual(settings.lastActiveGroupID, indGroupID)
    }

    func testCLIPhase1ArgumentParsingAndCommandQueue() throws {
        let cwd = "/tmp/student-dir"

        // 1. Base command
        XCTAssertEqual(try CLIArgumentParser.parse(arguments: [], currentDirectoryPath: cwd), .openApp)

        // 2-3. Single and multiple files
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["notes.md"], currentDirectoryPath: cwd),
            .openFiles(paths: ["/tmp/student-dir/notes.md"])
        )
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["a.pdf", "b.md"], currentDirectoryPath: cwd),
            .openFiles(paths: ["/tmp/student-dir/a.pdf", "/tmp/student-dir/b.md"])
        )

        // 4 & 9. Independent group (persistent & temporary)
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["a.pdf", "b.md", "-g"], currentDirectoryPath: cwd),
            .openGroup(paths: ["/tmp/student-dir/a.pdf", "/tmp/student-dir/b.md"], workspaceName: nil, temporary: false)
        )
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["a.pdf", "-g", "-t"], currentDirectoryPath: cwd),
            .openGroup(paths: ["/tmp/student-dir/a.pdf"], workspaceName: nil, temporary: true)
        )

        // 5 & 10. Group in existing workspace (persistent & temporary)
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["a.pdf", "-g", "-CS101"], currentDirectoryPath: cwd),
            .openGroup(paths: ["/tmp/student-dir/a.pdf"], workspaceName: "CS101", temporary: false)
        )
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["a.pdf", "-g", "-t", "-StudySpace"], currentDirectoryPath: cwd),
            .openGroup(paths: ["/tmp/student-dir/a.pdf"], workspaceName: "StudySpace", temporary: true)
        )

        // 6-8. Directory & current-directory workspaces (persistent & temporary)
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["lectures", "-w"], currentDirectoryPath: cwd),
            .openWorkspace(directoryPath: "/tmp/student-dir/lectures", temporary: false)
        )
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["lectures", "-w", "-t"], currentDirectoryPath: cwd),
            .openWorkspace(directoryPath: "/tmp/student-dir/lectures", temporary: true)
        )
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["-w"], currentDirectoryPath: cwd),
            .openWorkspace(directoryPath: "/tmp/student-dir", temporary: false)
        )
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["-w", "-t"], currentDirectoryPath: cwd),
            .openWorkspace(directoryPath: "/tmp/student-dir", temporary: true)
        )

        // 11-12. New pdf / md here
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["-n", "pdf"], currentDirectoryPath: cwd),
            .newDocument(kind: .pdf, directoryPath: "/tmp/student-dir", fileName: nil)
        )
        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["-n", "md"], currentDirectoryPath: cwd),
            .newDocument(kind: .markdown, directoryPath: "/tmp/student-dir", fileName: nil)
        )

        XCTAssertEqual(
            try CLIArgumentParser.parse(arguments: ["-n", "rtf", "Plan"], currentDirectoryPath: cwd),
            .newDocument(kind: .rtf, directoryPath: "/tmp/student-dir", fileName: "Plan")
        )

        // Workspace fuzzy matching
        let ws1 = Workspace(name: "Study Space", color: .lavender)
        let ws2 = Workspace(name: "CS101", color: .sage)
        XCTAssertEqual(CLIArgumentParser.matchWorkspace(named: "StudySpace", in: [ws1, ws2])?.id, ws1.id)
        XCTAssertEqual(CLIArgumentParser.matchWorkspace(named: "cs101", in: [ws1, ws2])?.id, ws2.id)
        XCTAssertNil(CLIArgumentParser.matchWorkspace(named: "Missing", in: [ws1, ws2]))

        // Error cases
        XCTAssertThrowsError(try CLIArgumentParser.parse(arguments: ["-g"], currentDirectoryPath: cwd))
        XCTAssertThrowsError(try CLIArgumentParser.parse(arguments: ["-w", "-g", "a.pdf"], currentDirectoryPath: cwd))
        XCTAssertThrowsError(try CLIArgumentParser.parse(arguments: ["-n", "txt"], currentDirectoryPath: cwd))

        // IPC queue round-trip
        let tempQueueDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewCLIQueueTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempQueueDir) }

        let queue = CLICommandQueue(directoryURL: tempQueueDir)
        let expected = CLICommand.openGroup(paths: ["/tmp/a.pdf"], workspaceName: "CS101", temporary: true)
        try queue.enqueue(expected)
        let dequeued = queue.dequeueAll()
        XCTAssertEqual(dequeued.map(\.command), [expected])
        XCTAssertTrue(queue.dequeueAll().isEmpty)
    }

    func testPermissionDeniedDetection() {
        let cocoaRead = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
        let cocoaWrite = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        let posixPerm = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let posixAccess = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [NSUnderlyingErrorKey: posixAccess])
        let notFound = NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)

        XCTAssertTrue(FileSystemService.isPermissionDenied(cocoaRead))
        XCTAssertTrue(FileSystemService.isPermissionDenied(cocoaWrite))
        XCTAssertTrue(FileSystemService.isPermissionDenied(posixPerm))
        XCTAssertTrue(FileSystemService.isPermissionDenied(posixAccess))
        XCTAssertTrue(FileSystemService.isPermissionDenied(wrapped))
        XCTAssertFalse(FileSystemService.isPermissionDenied(notFound))
    }

    func testPersistentExternalFilesPerWorkspace() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewExternalFilesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("test.sqlite")
        let wsID = UUID()
        let extPath1 = "/tmp/external_one.pdf"
        let extPath2 = "/tmp/external_two.md"

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(Workspace(id: wsID, name: "Physics", rootPath: "/tmp/physics", color: .ocean))
            try store.addExternalFilePath(extPath1, to: wsID)
            try store.addExternalFilePath(extPath2, to: wsID)
            try store.addExternalFilePath(extPath1, to: wsID) // duplicate insert ignored
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let fetched = try reopened.fetchExternalFilePaths(for: wsID)
        XCTAssertEqual(fetched.count, 2)
        XCTAssertTrue(fetched.contains(URL(fileURLWithPath: extPath1).standardizedFileURL.path))
        XCTAssertTrue(fetched.contains(URL(fileURLWithPath: extPath2).standardizedFileURL.path))

        try reopened.removeExternalFilePath(extPath1, from: wsID)
        let remaining = try reopened.fetchExternalFilePaths(for: wsID)
        XCTAssertEqual(remaining, [URL(fileURLWithPath: extPath2).standardizedFileURL.path])
    }

    func testSearchFormatsApplyBeforeTheResultLimitAndToAdditionalFiles() throws {
        let root = tempDir.appendingPathComponent("formats", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let files = ["Study.pdf", "Study.mkd", "Study.EPUB", "Study.png"].map { root.appendingPathComponent($0) }
        for file in files { try Data().write(to: file) }

        let fs = FileSystemService()
        let defaultNames = Set(fs.searchFiles(query: "study", in: [root], kinds: DocumentKind.defaultSearchKinds).map(\.fileName))
        XCTAssertEqual(defaultNames, ["Study.pdf", "Study.mkd", "Study.EPUB"])
        XCTAssertEqual(fs.searchFiles(query: "", in: [root], kinds: [.epub], limit: 1).map(\.kind), [.epub])
        XCTAssertEqual(fs.searchWorkspaceFiles(query: "", in: root, additionalURLs: files, kinds: [.image], limit: 1).map(\.kind), [.image])
        XCTAssertEqual(fs.searchWorkspaceFiles(query: "", in: nil, additionalURLs: files, kinds: [.markdown]).map(\.kind), [.markdown])
        XCTAssertTrue(fs.searchFiles(query: "", in: [root], kinds: []).isEmpty)
    }

    func testSearchPreferencesPersistIncludingAnEmptySelection() throws {
        let url = tempDir.appendingPathComponent("search-settings.sqlite")
        let store = try WorkspaceStore(databaseURL: url)
        XCTAssertEqual(try store.fetchSettings().searchKinds, [.pdf, .markdown, .epub])
        try store.saveSettings(AppSettings(searchKinds: [.epub, .image]))
        let reopened = try WorkspaceStore(databaseURL: url)
        XCTAssertEqual(try reopened.fetchSettings().searchKinds, [.epub, .image])
        try reopened.saveSettings(AppSettings(searchKinds: []))
        XCTAssertTrue(try store.fetchSettings().searchKinds.isEmpty)
    }

    func testMacSearchRespectsMaxDepthAndSkippedFolders() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewMacSearchDepth-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let shallowDir = root.appendingPathComponent("Courses/Math", isDirectory: true) // level 2
        let edgeDir = root.appendingPathComponent("A/B/C", isDirectory: true) // level 3 (files at level 4)
        let tooDeepDir = root.appendingPathComponent("A/B/C/D/E", isDirectory: true) // level 5 -> deeper than maxDepth 4
        let skippedDir = root.appendingPathComponent("node_modules/pkg", isDirectory: true)
        for dir in [shallowDir, edgeDir, tooDeepDir, skippedDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let shallowMD = shallowDir.appendingPathComponent("notes.md")
        let edgeMD = edgeDir.appendingPathComponent("edge.md")
        let deepMD = tooDeepDir.appendingPathComponent("deep.md")
        let hiddenPackageMD = skippedDir.appendingPathComponent("ignored.md")
        for file in [shallowMD, edgeMD, deepMD, hiddenPackageMD] {
            try "# doc".write(to: file, atomically: true, encoding: .utf8)
        }

        let fs = FileSystemService()
        let results = fs.searchFiles(query: "", in: [root], kinds: [.pdf, .markdown], limit: 20, maxDepth: 4)
        let names = Set(results.map(\.fileName))

        XCTAssertTrue(names.contains("notes.md"))
        XCTAssertTrue(names.contains("edge.md"))
        XCTAssertFalse(names.contains("deep.md"))
        XCTAssertFalse(names.contains("ignored.md"))

        XCTAssertFalse(FileSystemService.shouldSkipSearchPath(shallowMD, relativeTo: root, maxDepth: 4))
        XCTAssertTrue(FileSystemService.shouldSkipSearchPath(deepMD, relativeTo: root, maxDepth: 4))
        XCTAssertTrue(FileSystemService.shouldSkipSearchPath(hiddenPackageMD, relativeTo: root, maxDepth: 4))
    }

    func testSidebarScrollPositionsPersistInSQLite() throws {
        let dbURL = tempDir.appendingPathComponent("scroll-state.sqlite")
        let wsID = UUID()
        let groupID = UUID()

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(Workspace(id: wsID, name: "ScrollWS", color: .ocean))
            try store.saveGroup(WorkspaceGroup(id: groupID, name: "ScrollGroup", workspaceID: wsID, color: .sage))

            try store.saveUIState(
                WorkspaceUIState(
                    workspaceID: wsID,
                    leftScrollOffsetY: 312.5,
                    rightScrollOffsetY: 148.25
                )
            )
            try store.saveGroupUIState(
                WorkspaceUIState(
                    workspaceID: groupID,
                    leftScrollOffsetY: 84.0,
                    rightScrollOffsetY: 229.75
                ),
                for: groupID
            )
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let wsState = try reopened.fetchUIState(for: wsID)
        XCTAssertEqual(wsState.leftScrollOffsetY, 312.5, accuracy: 0.01)
        XCTAssertEqual(wsState.rightScrollOffsetY, 148.25, accuracy: 0.01)

        let groupState = try reopened.fetchGroupUIState(for: groupID)
        XCTAssertEqual(groupState.leftScrollOffsetY, 84.0, accuracy: 0.01)
        XCTAssertEqual(groupState.rightScrollOffsetY, 229.75, accuracy: 0.01)
    }

    func testVerticalTabsSidebarSpaceMetadata() {
        XCTAssertTrue(SidebarSpace.allCases.contains(.verticalTabs))
        XCTAssertEqual(SidebarSpace.verticalTabs.title, "Tabs")
        XCTAssertEqual(SidebarSpace.verticalTabs.symbolName, "eye")
    }

    func testSidebarSpacesHaveTheirOwnNameAndShortcut() {
        XCTAssertEqual(
            SidebarSpace.allCases.map(\.fullTitle),
            ["Files", "Pages Grid", "Highlights & Notes", "Table of Sections", "Vertical Tabs"]
        )
        XCTAssertEqual(SidebarSpace.allCases.map(\.shortcutKey), ["1", "2", "3", "4", "5"])
    }

    func testCLIWorkspaceAndGroupIDParsing() throws {
        let wsID = UUID()
        let grpID = UUID()

        let wsCmd = try CLIArgumentParser.parse(arguments: ["--workspace-id", wsID.uuidString])
        XCTAssertEqual(wsCmd, .openWorkspaceByID(workspaceID: wsID, newWindow: false))

        let wsNewWin = try CLIArgumentParser.parse(arguments: ["--workspace-id", wsID.uuidString, "--new-window"])
        XCTAssertEqual(wsNewWin, .openWorkspaceByID(workspaceID: wsID, newWindow: true))

        let grpCmd = try CLIArgumentParser.parse(arguments: ["--group-id", grpID.uuidString])
        XCTAssertEqual(grpCmd, .openGroupByID(groupID: grpID, newWindow: false))

        XCTAssertThrowsError(try CLIArgumentParser.parse(arguments: ["--workspace-id", "not-a-uuid"])) { err in
            XCTAssertEqual(err as? CLIParseError, .invalidUUID("not-a-uuid"))
        }
    }

    func testDefaultPanelSettingsPersistence() throws {
        let dbURL = tempDir.appendingPathComponent("panel-settings.sqlite")
        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveSettings(
                AppSettings(
                    isAIEnabled: true,
                    askProviderID: "claude",
                    defaultMarkdownViewMode: .readOnly,
                    defaultWorkspaceSidebarSpace: .verticalTabs,
                    defaultIndependentSidebarSpace: .notes,
                    defaultShowLeftSidebar: false,
                    defaultShowRightInspector: true,
                    defaultPDFDisplayMode: .twoUpContinuous,
                    portraitPDFOpenZoom: .fitWidth,
                    landscapePDFOpenZoom: .originalSize,
                    defaultShowPDFThumbnails: true
                )
            )
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let restored = try reopened.fetchSettings()
        XCTAssertTrue(restored.isAIEnabled)
        XCTAssertEqual(restored.askProviderID, "claude")
        XCTAssertEqual(restored.defaultMarkdownViewMode, .readOnly)
        XCTAssertEqual(restored.defaultWorkspaceSidebarSpace, .verticalTabs)
        XCTAssertEqual(restored.defaultIndependentSidebarSpace, .notes)
        XCTAssertFalse(restored.defaultShowLeftSidebar)
        XCTAssertTrue(restored.defaultShowRightInspector)
        XCTAssertEqual(restored.defaultPDFDisplayMode, .twoUpContinuous)
        XCTAssertEqual(restored.portraitPDFOpenZoom, .fitWidth)
        XCTAssertEqual(restored.landscapePDFOpenZoom, .originalSize)
        XCTAssertTrue(restored.defaultShowPDFThumbnails)
    }

    func testWorkspaceNumbersFollowManualOrderAndCloseGapsAfterDeletion() throws {
        let url = tempDir.appendingPathComponent("workspace-numbers.sqlite")
        let first = Workspace(name: "First")
        let second = Workspace(name: "Second")
        do {
            let store = try WorkspaceStore(databaseURL: url)
            try store.saveWorkspace(first)
            try store.saveWorkspace(second)
            try store.moveWorkspace(id: second.id, by: -1)
            let reordered = try store.fetchWorkspaces()
            XCTAssertEqual(reordered.map(\.id), [second.id, first.id])
            XCTAssertEqual(reordered.compactMap(\.number), [1, 2])
        }
        let reopened = try WorkspaceStore(databaseURL: url)
        try reopened.saveWorkspace(Workspace(name: "Alpha"))
        XCTAssertEqual(try reopened.fetchWorkspaces().map(\.name), ["Second", "First", "Alpha"])
        try reopened.deleteWorkspace(id: second.id)
        XCTAssertEqual(try reopened.fetchWorkspaces().compactMap(\.number), [1, 2])
        var renamed = first
        renamed.name = "Zebra"
        try reopened.saveWorkspace(renamed)
        XCTAssertEqual(try reopened.fetchWorkspaces().map(\.name), ["Zebra", "Alpha"])
    }

    func testWorkspaceNumberMigrationRepairsGapsInSavedOrder() throws {
        let url = tempDir.appendingPathComponent("workspace-number-migration.sqlite")
        do {
            let store = try WorkspaceStore(databaseURL: url)
            try store.saveWorkspace(Workspace(name: "Module 2"))
            try store.saveWorkspace(Workspace(name: "module 10"))
            try store.db.execute("UPDATE workspaces SET workspace_number = 13 + workspace_number;")
            try store.db.execute("INSERT INTO app_settings (key, value) VALUES ('last_workspace_number', '15');")
            try store.db.execute("DELETE FROM schema_version WHERE version > 9;")
        }
        let migrated = try WorkspaceStore(databaseURL: url)
        let workspaces = try migrated.fetchWorkspaces()
        XCTAssertEqual(workspaces.map(\.name), ["Module 2", "module 10"])
        XCTAssertEqual(workspaces.compactMap(\.number), [1, 2])
        try migrated.saveWorkspace(Workspace(name: "Alpha"))
        XCTAssertEqual(try migrated.fetchWorkspaces().compactMap(\.number), [1, 2, 3])
    }

    func testWorkspaceOrderMigrationRevertsOnlyAutomaticNameOrder() throws {
        for usedManualOrder in [false, true] {
            let url = tempDir.appendingPathComponent("workspace-order-\(usedManualOrder).sqlite")
            let first = Workspace(name: "Zebra", createdAt: Date(timeIntervalSince1970: 1))
            let second = Workspace(name: "Alpha", createdAt: Date(timeIntervalSince1970: 2))
            do {
                let store = try WorkspaceStore(databaseURL: url)
                try store.saveWorkspace(first)
                try store.saveWorkspace(second)
                try store.moveWorkspace(id: second.id, by: -1)
                try store.db.execute("DELETE FROM schema_version WHERE version >= 11;")
                try store.db.execute("INSERT INTO schema_version (version) VALUES (10);")
                if usedManualOrder {
                    try store.db.execute("INSERT INTO app_settings (key, value) VALUES ('workspace_manual_order', '1');")
                }
            }
            let workspaces = try WorkspaceStore(databaseURL: url).fetchWorkspaces()
            XCTAssertEqual(workspaces.map(\.id), usedManualOrder ? [second.id, first.id] : [first.id, second.id])
            XCTAssertEqual(workspaces.compactMap(\.number), [1, 2])
        }
    }

    func testWindowPlacementStaggersNoticeablyWithoutMovingExistingWindows() {
        let wideScreen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let firstWide = WindowPlacementCalculator.nextFrame(existingFrames: [], visibleScreens: [wideScreen])
        XCTAssertEqual(firstWide.size, WindowPlacementCalculator.defaultPreferredSize)

        let secondWide = WindowPlacementCalculator.nextFrame(
            existingFrames: [firstWide],
            anchorFrame: firstWide,
            visibleScreens: [wideScreen]
        )
        XCTAssertEqual(secondWide.size, WindowPlacementCalculator.defaultPreferredSize)
        XCTAssertTrue(wideScreen.contains(secondWide))
        XCTAssertGreaterThanOrEqual(secondWide.minX - firstWide.minX, 60)
        XCTAssertGreaterThanOrEqual(firstWide.maxY - secondWide.maxY, 40)

        let thirdWide = WindowPlacementCalculator.nextFrame(
            existingFrames: [firstWide, secondWide],
            anchorFrame: secondWide,
            visibleScreens: [wideScreen]
        )
        XCTAssertTrue(wideScreen.contains(thirdWide))
        XCTAssertGreaterThanOrEqual(hypot(thirdWide.minX - firstWide.minX, thirdWide.maxY - firstWide.maxY), 48)
        XCTAssertGreaterThanOrEqual(hypot(thirdWide.minX - secondWide.minX, thirdWide.maxY - secondWide.maxY), 48)

        // Laptop display (1512x906 visibleFrame): multiple windows stagger noticeably inside screen bounds
        // without overlapping identically or moving previous windows.
        let laptopScreen = CGRect(x: 0, y: 39, width: 1512, height: 906)
        let firstLaptop = WindowPlacementCalculator.nextFrame(existingFrames: [], visibleScreens: [laptopScreen])
        var laptopFrames = [firstLaptop]
        for _ in 0..<4 {
            let next = WindowPlacementCalculator.nextFrame(
                existingFrames: laptopFrames,
                anchorFrame: laptopFrames.last,
                visibleScreens: [laptopScreen]
            )
            XCTAssertTrue(laptopScreen.contains(next))
            XCTAssertEqual(next.size, WindowPlacementCalculator.defaultPreferredSize)
            for existing in laptopFrames {
                let topLeftSeparation = hypot(next.minX - existing.minX, next.maxY - existing.maxY)
                XCTAssertGreaterThanOrEqual(topLeftSeparation, WindowPlacementCalculator.minimumNoticeableSeparation)
            }
            laptopFrames.append(next)
        }

        // Window already docked in bottom-right corner still staggers cleanly up-left without colliding.
        let cornerWindow = CGRect(
            x: laptopScreen.maxX - 1180,
            y: laptopScreen.minY,
            width: 1180,
            height: 760
        )
        let afterCorner = WindowPlacementCalculator.nextFrame(
            existingFrames: [cornerWindow],
            anchorFrame: cornerWindow,
            visibleScreens: [laptopScreen]
        )
        XCTAssertTrue(laptopScreen.contains(afterCorner))
        XCTAssertGreaterThanOrEqual(hypot(afterCorner.minX - cornerWindow.minX, afterCorner.maxY - cornerWindow.maxY), 48)
    }

    func testUnqueriedMultiRootSearchIncludesEPUBFromLaterRoot() throws {
        let docsRoot = tempDir.appendingPathComponent("Docs", isDirectory: true)
        let booksRoot = tempDir.appendingPathComponent("Books", isDirectory: true)
        try FileManager.default.createDirectory(at: docsRoot, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: booksRoot, withIntermediateDirectories: false)

        for idx in 1...4 {
            try Data().write(to: docsRoot.appendingPathComponent("Lecture\(idx).pdf"))
        }
        try Data().write(to: booksRoot.appendingPathComponent("Textbook.epub"))

        let results = FileSystemService().searchFiles(
            query: "",
            in: [docsRoot, booksRoot],
            kinds: DocumentKind.defaultSearchKinds,
            limit: 4
        )
        XCTAssertEqual(results.count, 4)
        XCTAssertTrue(results.contains { $0.kind == .epub && $0.fileName == "Textbook.epub" })
    }

    func testClosedRestoreHistoryPersistsAcrossStoreReopen() throws {
        let dbURL = tempDir.appendingPathComponent("restore-history.sqlite")
        let tabEntry = ClosedRestoreEntry.tab(
            sessionID: UUID(),
            workspaceID: UUID(),
            isTemporaryWindow: true,
            group: nil,
            tab: ClosedTabSnapshot(
                filePath: "/tmp/Slides.pdf",
                title: "Slides.pdf",
                kind: .pdf,
                pdfPageIndex: 12,
                scrollOffsetY: 44,
                zoomScale: 1.5,
                orderIndex: 1
            )
        )
        let sessionEntry = ClosedRestoreEntry.session(
            ClosedSessionSnapshot(
                sessionID: UUID(),
                workspace: Workspace(name: "Independent", color: .amber),
                isTemporaryWindow: true,
                tabs: [
                    ClosedTabSnapshot(filePath: "/tmp/Note.md", title: "Note.md", kind: .markdown, orderIndex: 0)
                ],
                activeTabIndex: 0
            )
        )

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveClosedRestoreHistory([tabEntry, sessionEntry])
        }
        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let fetched = try reopened.fetchClosedRestoreHistory()
        XCTAssertEqual(fetched, [tabEntry, sessionEntry])
    }

    func testNavigationHistoryStackPerTabBackForwardAndReset() {
        var stack = NavigationHistoryStack(initialLocation: NavigationLocation(pageIndex: 0))
        XCTAssertFalse(stack.canGoBack)
        XCTAssertFalse(stack.canGoForward)

        let loc12 = NavigationLocation(pageIndex: 12)
        let loc25 = NavigationLocation(pageIndex: 25)
        stack.visit(loc12)
        stack.visit(loc25)
        XCTAssertTrue(stack.canGoBack)
        XCTAssertFalse(stack.canGoForward)

        // Back goes to page 12, then page 0
        XCTAssertEqual(stack.goBack(), loc12)
        XCTAssertTrue(stack.canGoBack)
        XCTAssertTrue(stack.canGoForward)
        XCTAssertEqual(stack.goBack(), NavigationLocation(pageIndex: 0))
        XCTAssertFalse(stack.canGoBack)
        XCTAssertTrue(stack.canGoForward)

        // Forward goes back to page 12
        XCTAssertEqual(stack.goForward(), loc12)

        // Visiting a new location clears forward stack
        let loc40 = NavigationLocation(pageIndex: 40)
        stack.visit(loc40)
        XCTAssertFalse(stack.canGoForward)

        stack.reset(to: NavigationLocation(pageIndex: 0))
        XCTAssertFalse(stack.canGoBack)
        XCTAssertFalse(stack.canGoForward)
    }

    func testAutoFitCalculatorBoundsMonotonicityAndPersistence() throws {
        // Fit math: monotonic across viewport width sweep 400 -> 1600
        let pageSize = CGSize(width: 612, height: 792)
        var lastScale = 0.0
        for width in stride(from: 400.0, through: 1600.0, by: 200.0) {
            let scale = try XCTUnwrap(AutoFitCalculator.fitWidthScale(
                viewportSize: CGSize(width: width, height: 900),
                pageSize: pageSize
            ))
            XCTAssertGreaterThan(scale, lastScale)
            lastScale = scale
        }

        // Fit page is bounded by min(fitWidth, fitHeight)
        let pageScale = try XCTUnwrap(AutoFitCalculator.fitPageScale(
            viewportSize: CGSize(width: 1200, height: 420),
            pageSize: pageSize
        ))
        let widthScale = try XCTUnwrap(AutoFitCalculator.fitWidthScale(
            viewportSize: CGSize(width: 1200, height: 420),
            pageSize: pageSize
        ))
        XCTAssertLessThan(pageScale, widthScale)

        // Zero / collapsed viewport returns nil safely; clamping guards NaN
        XCTAssertNil(AutoFitCalculator.fitWidthScale(viewportSize: .zero, pageSize: pageSize))
        XCTAssertEqual(AutoFitCalculator.clampScale(.nan), 1.0)
        XCTAssertEqual(AutoFitCalculator.clampScale(25.0), AutoFitCalculator.maxScale)

        // Persistence of TabZoomMode across SQLite reopen
        let dbURL = tempDir.appendingPathComponent("zoom-mode.sqlite")
        let ws = Workspace(name: "FitTest", color: .slate)
        let tab = TabState(workspaceID: ws.id, filePath: "/tmp/a.pdf", zoomScale: 1.42, zoomMode: .custom)
        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(ws)
            try store.saveTabs([tab], for: ws.id)
        }
        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let fetched = try reopened.fetchTabs(for: ws.id)
        XCTAssertEqual(fetched.first?.zoomMode, .custom)
        XCTAssertEqual(fetched.first?.zoomScale ?? 0, 1.42, accuracy: 0.001)
    }

    func testDocumentFileVersionDefersDigestForLargeFilesAndDetectsRealModifications() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dfv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let largeURL = dir.appendingPathComponent("large.bin")
        let initialData = Data(repeating: 0x41, count: 300 * 1024)
        try initialData.write(to: largeURL)

        let (readLen, version) = try DocumentFileVersion.checkedRead(at: largeURL) {
            try Data(contentsOf: largeURL).count
        }
        XCTAssertEqual(readLen, initialData.count)
        XCTAssertFalse(version.hasContentDigest)

        let hashed = version.withComputedDigest(at: largeURL)
        XCTAssertTrue(hashed.hasContentDigest)
        XCTAssertEqual(hashed, version)

        // Modifying bytes on disk must reject a stale save via replacing(at:write:)
        var modified = initialData
        modified[0] = 0x42
        try modified.write(to: largeURL)

        XCTAssertThrowsError(try hashed.replacing(at: largeURL) { target in
            try Data(repeating: 0x43, count: 16).write(to: target)
        })
    }

    func testMarkdownContentWidthSettingsAndPerFileOverridesPersistAcrossReopen() throws {
        let dbURL = tempDir.appendingPathComponent("md-width.sqlite")
        let fileA = tempDir.appendingPathComponent("a.md").path
        let fileB = tempDir.appendingPathComponent("b.md").path

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            var settings = try store.fetchSettings()
            XCTAssertEqual(settings.defaultMarkdownContentWidth, .readable)
            settings.defaultMarkdownContentWidth = .fullWidth
            try store.saveSettings(settings)

            try store.saveMarkdownContentWidth(.readable, forFilePath: fileA)
            try store.saveMarkdownContentWidth(.fullWidth, forFilePath: fileB)
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        XCTAssertEqual(try reopened.fetchSettings().defaultMarkdownContentWidth, .fullWidth)
        XCTAssertEqual(try reopened.fetchMarkdownContentWidth(forFilePath: fileA), .readable)
        XCTAssertEqual(try reopened.fetchMarkdownContentWidth(forFilePath: fileB), .fullWidth)
        let all = try reopened.fetchAllMarkdownContentWidths()
        XCTAssertEqual(all[URL(fileURLWithPath: fileA).standardizedFileURL.path], .readable)
        XCTAssertEqual(all[URL(fileURLWithPath: fileB).standardizedFileURL.path], .fullWidth)

        try reopened.saveMarkdownContentWidth(nil, forFilePath: fileA)
        XCTAssertNil(try reopened.fetchMarkdownContentWidth(forFilePath: fileA))

        var updated = try reopened.fetchSettings()
        XCTAssertTrue(updated.renderHTMLInMarkdown)
        updated.renderHTMLInMarkdown = false
        try reopened.saveSettings(updated)

        let reopenedAgain = try WorkspaceStore(databaseURL: dbURL)
        XCTAssertFalse(try reopenedAgain.fetchSettings().renderHTMLInMarkdown)
    }

    func testMarkdownPDFExportOptionsPersistPerWorkspaceAcrossReopen() throws {
        let dbURL = tempDir.appendingPathComponent("md-pdf-export-options.sqlite")
        let wsA = Workspace(name: "Alpha")
        let wsB = Workspace(name: "Beta")

        var custom = MarkdownPDFExportOptions(
            paperSize: .a4,
            orientation: .landscape,
            marginPreset: .custom,
            customMarginTopInches: 0.75,
            customMarginBottomInches: 1.25,
            customMarginLeftInches: 0.6,
            customMarginRightInches: 0.6,
            includeTitle: false,
            titleSource: .firstHeading,
            scaleTablesToFit: false,
            tableScalePercent: 80,
            wrapCodeLines: false,
            fontSize: .large,
            theme: .printFriendly,
            showPageNumbers: false,
            showHeaderWithTitle: true,
            metadataTitle: "Quarterly Report",
            metadataAuthor: "Preview User",
            showURLsAsFootnotes: true
        )

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(wsA)
            try store.saveWorkspace(wsB)
            XCTAssertEqual(try store.fetchMarkdownPDFExportOptions(for: wsA.id), .default)
            try store.saveMarkdownPDFExportOptions(custom, for: wsA.id)

            // Verify migration bumped schema_version to at least 14.
            let versions = try store.db.query("SELECT MAX(version) FROM schema_version;") { $0.int(at: 0) }
            XCTAssertGreaterThanOrEqual(versions.first ?? 0, 14)
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let loadedA = try reopened.fetchMarkdownPDFExportOptions(for: wsA.id)
        XCTAssertEqual(loadedA, custom)
        XCTAssertEqual(try reopened.fetchMarkdownPDFExportOptions(for: wsB.id), .default)

        custom.paperSize = .letter
        XCTAssertEqual(custom.resolvedPaperSize.width, 792, accuracy: 0.1)
        XCTAssertEqual(custom.resolvedPaperSize.height, 612, accuracy: 0.1)
    }

    func testAllEPUBThemesMeetWCAGContrastAndAppearanceRules() throws {
        XCTAssertEqual(EPUBTheme.allCases.count, 9)
        for isDark in [false, true] {
            for theme in EPUBTheme.allCases {
                let palette = theme.palette(isSystemDark: isDark)
                let highlightContrast = EPUBTheme.contrastRatio(hex1: palette.highlightHex, hex2: palette.highlightTextHex)
                let bodyContrast = EPUBTheme.contrastRatio(hex1: palette.backgroundHex, hex2: palette.textHex)
                XCTAssertGreaterThanOrEqual(
                    highlightContrast, 4.5,
                    "Theme \(theme.rawValue) highlight contrast too low: \(highlightContrast)"
                )
                XCTAssertGreaterThanOrEqual(
                    bodyContrast, 4.5,
                    "Theme \(theme.rawValue) body contrast too low: \(bodyContrast)"
                )
            }
        }
        XCTAssertEqual(EPUBTheme.auto.resolvedTheme(isSystemDark: false), .original)
        XCTAssertEqual(EPUBTheme.auto.resolvedTheme(isSystemDark: true), .night)
        XCTAssertEqual(EPUBTheme.night.palette().backgroundHex, "#1E1E1E")

        var appearance = EPUBAppearanceSettings.default
        appearance.selectTheme(.paper)
        XCTAssertFalse(appearance.useBookStyles)
        appearance.selectTheme(.original)
        XCTAssertTrue(appearance.useBookStyles)

        let bookState = EPUBBookState(
            displayMode: .twoUp,
            zoomScale: 1.25,
            chapterIndex: 3,
            cfi: "epubcfi(/4!1/2:0)",
            appearanceOverride: appearance,
            showCoverAlone: false
        )
        let data = try JSONEncoder().encode(bookState)
        let decoded = try JSONDecoder().decode(EPUBBookState.self, from: data)
        XCTAssertEqual(decoded, bookState)
    }

    func testEPUBBookStateAndGlobalAppearancePersistAcrossReopen() throws {
        let dbURL = tempDir.appendingPathComponent("epub-prefs.sqlite")
        let bookA = tempDir.appendingPathComponent("BookA.epub").path
        let bookB = tempDir.appendingPathComponent("BookB.epub").path

        var globalAppearance = EPUBAppearanceSettings.default
        globalAppearance.selectTheme(.calm)
        globalAppearance.fontSizePoints = 19
        globalAppearance.fontFamily = .georgia

        var stateA = EPUBBookState(
            displayMode: .twoUpContinuous,
            zoomScale: 1.4,
            chapterIndex: 4,
            cfi: "epubcfi(/4!2/3:12)",
            appearanceOverride: EPUBAppearanceSettings(
                theme: .midnight,
                fontFamily: .palatino,
                fontSizePoints: 21,
                lineSpacing: 1.8,
                marginPreset: .wide,
                justified: true,
                hyphenation: false,
                useBookStyles: false,
                showCoverAlone: false
            ),
            showCoverAlone: false
        )

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            XCTAssertEqual(try store.fetchEPUBGlobalAppearance(), .default)
            try store.saveEPUBGlobalAppearance(globalAppearance)
            try store.saveEPUBBookState(stateA, forFilePath: bookA)

            let versions = try store.db.query("SELECT MAX(version) FROM schema_version;") { $0.int(at: 0) }
            XCTAssertGreaterThanOrEqual(versions.first ?? 0, 15)
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        XCTAssertEqual(try reopened.fetchEPUBGlobalAppearance(), globalAppearance)
        let restoredA = try reopened.fetchEPUBBookState(forFilePath: bookA)
        XCTAssertEqual(restoredA, stateA)
        XCTAssertNil(try reopened.fetchEPUBBookState(forFilePath: bookB))

        stateA.chapterIndex = 5
        try reopened.saveEPUBBookState(stateA, forFilePath: bookA)
        let reopenedAgain = try WorkspaceStore(databaseURL: dbURL)
        XCTAssertEqual(try reopenedAgain.fetchEPUBBookState(forFilePath: bookA)?.chapterIndex, 5)
    }

    func testWorkspaceUIStateFrameWidthsFullScreenAndScreenClamping() throws {
        let dbURL = tempDir.appendingPathComponent("layout-state.sqlite")
        let wsID = UUID()
        let groupID = UUID()
        let savedFrame = CGRect(x: 140, y: 90, width: 1280, height: 820)
        let groupFrame = CGRect(x: 240, y: 120, width: 960, height: 700)

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(Workspace(id: wsID, name: "Layout"))
            try store.saveGroup(WorkspaceGroup(id: groupID, name: "Reading"))

            try store.saveUIState(WorkspaceUIState(
                workspaceID: wsID,
                isLeftSidebarVisible: true,
                isRightInspectorVisible: true,
                windowFrame: savedFrame,
                isFullScreen: true,
                leftSidebarWidth: 310,
                rightInspectorWidth: 290
            ))
            try store.saveGroupUIState(WorkspaceUIState(
                workspaceID: groupID,
                windowFrame: groupFrame,
                isFullScreen: false,
                leftSidebarWidth: 215,
                rightInspectorWidth: 265
            ), for: groupID)
            try store.saveLastWindowFrame(savedFrame)
            try store.saveOpenWorkspaceWindowIDs([wsID])

            let versions = try store.db.query("SELECT MAX(version) FROM schema_version;") { $0.int(at: 0) }
            XCTAssertGreaterThanOrEqual(versions.first ?? 0, 16)
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        let ui = try reopened.fetchUIState(for: wsID)
        XCTAssertEqual(ui.windowFrame, savedFrame)
        XCTAssertTrue(ui.isFullScreen)
        XCTAssertEqual(ui.leftSidebarWidth, 310, accuracy: 0.1)
        XCTAssertEqual(ui.rightInspectorWidth, 290, accuracy: 0.1)

        let groupUI = try reopened.fetchGroupUIState(for: groupID)
        XCTAssertEqual(groupUI.windowFrame, groupFrame)
        XCTAssertFalse(groupUI.isFullScreen)
        XCTAssertEqual(groupUI.leftSidebarWidth, 215, accuracy: 0.1)
        XCTAssertEqual(groupUI.rightInspectorWidth, 265, accuracy: 0.1)

        XCTAssertEqual(try reopened.fetchLastWindowFrame(), savedFrame)
        XCTAssertEqual(try reopened.fetchOpenWorkspaceWindowIDs(), [wsID])

        // Disconnected external monitor frame (off-screen) clamps onto nearest laptop screen and respects minimum size.
        let laptop = CGRect(x: 0, y: 39, width: 1512, height: 906)
        let disconnectedExternal = CGRect(x: 2600, y: 300, width: 1800, height: 1100)
        let clamped = WindowPlacementCalculator.clampedFrame(disconnectedExternal, visibleScreens: [laptop])
        XCTAssertTrue(laptop.contains(clamped))
        XCTAssertEqual(clamped.width, laptop.width)
        XCTAssertEqual(clamped.height, laptop.height)

        // Sub-minimum saved dimensions clamp up to defaultMinimumSize when screen permits.
        let tinySaved = CGRect(x: -500, y: -200, width: 200, height: 150)
        let clampedTiny = WindowPlacementCalculator.clampedFrame(tinySaved, visibleScreens: [laptop])
        XCTAssertTrue(laptop.contains(clampedTiny))
        XCTAssertGreaterThanOrEqual(clampedTiny.width, WindowPlacementCalculator.defaultMinimumSize.width)
        XCTAssertGreaterThanOrEqual(clampedTiny.height, WindowPlacementCalculator.defaultMinimumSize.height)
    }

    func testEPUBAnnotationsPersistUpdateAndDeleteAcrossReopen() throws {
        let dbURL = tempDir.appendingPathComponent("epub-annotations.sqlite")
        let epubPath = tempDir.appendingPathComponent("Book.epub").standardizedFileURL.path
        let ann1 = EPUBAnnotation(
            filePath: epubPath,
            chapterIndex: 0,
            startCFI: "epubcfi(/4!1/0:0)",
            endCFI: "epubcfi(/4!1/0:12)",
            quotedText: "First quote",
            kind: .highlight,
            color: .yellow,
            noteText: "Important point"
        )
        let ann2 = EPUBAnnotation(
            filePath: epubPath,
            chapterIndex: 2,
            startCFI: "epubcfi(/4!3/0:2)",
            endCFI: "epubcfi(/4!3/0:10)",
            quotedText: "Second",
            kind: .underline,
            color: .blue,
            noteText: nil
        )

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            let version = try store.db.query("SELECT MAX(version) FROM schema_version;") { $0.int(at: 0) }.first ?? 0
            XCTAssertGreaterThanOrEqual(version, 17)
            try store.saveEPUBAnnotation(ann1)
            try store.saveEPUBAnnotation(ann2)
        }

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        var fetched = try reopened.fetchEPUBAnnotations(forFilePath: epubPath)
        XCTAssertEqual(fetched.count, 2)
        XCTAssertEqual(fetched[0].id, ann1.id)
        XCTAssertEqual(fetched[0].quotedText, ann1.quotedText)
        XCTAssertEqual(fetched[0].noteText, ann1.noteText)
        XCTAssertEqual(fetched[1].id, ann2.id)
        XCTAssertEqual(fetched[1].kind, .underline)

        var edited = fetched[0]
        edited.color = .pink
        edited.noteText = "Updated note"
        try reopened.saveEPUBAnnotation(edited)
        try reopened.deleteEPUBAnnotation(id: ann2.id)

        let finalStore = try WorkspaceStore(databaseURL: dbURL)
        fetched = try finalStore.fetchEPUBAnnotations(forFilePath: epubPath)
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].color, .pink)
        XCTAssertEqual(fetched[0].noteText, "Updated note")
    }

    func testDocumentKindDetectsTextJSONAndSourceCode() {
        for name in ["run.command", "run.tool"] {
            XCTAssertEqual(DocumentKind.detect(for: URL(fileURLWithPath: "/tmp/\(name)")), .unsupported, name)
        }
        XCTAssertEqual(DocumentKind.detect(for: URL(fileURLWithPath: "/tmp/notes.txt")), .text)
        XCTAssertEqual(DocumentKind.detect(for: URL(fileURLWithPath: "/tmp/readme.text")), .text)
        XCTAssertEqual(DocumentKind.detect(for: URL(fileURLWithPath: "/tmp/data.json")), .json)
        for name in ["App.swift", "main.PY", "data.csv", "run.sh", "page.html", "config.yaml", "paper.tex", "index.ts", "Cargo.toml"] {
            XCTAssertEqual(DocumentKind.detect(for: URL(fileURLWithPath: "/tmp/" + name)), .text, name)
            XCTAssertTrue(DocumentKind.isSourceText(URL(fileURLWithPath: "/tmp/" + name)), name)
        }
        for name in ["movie.mov", "archive.zip", "Letter.docx", "Rich.rtfd", "LICENSE", "App.app"] {
            XCTAssertEqual(DocumentKind.detect(for: URL(fileURLWithPath: "/tmp/" + name)), .unsupported, name)
        }
        XCTAssertEqual(DocumentKind.detect(for: URL(fileURLWithPath: "/tmp/logo.svg")), .image)
        XCTAssertFalse(DocumentKind.isSourceText(URL(fileURLWithPath: "/tmp/notes.txt")))
        XCTAssertFalse(DocumentKind.isSourceText(URL(fileURLWithPath: "/tmp/notes.md")))
        XCTAssertTrue(DocumentKind.markdown.isEditableText)
        XCTAssertTrue(DocumentKind.text.isEditableText)
        XCTAssertTrue(DocumentKind.json.isEditableText)
        XCTAssertFalse(DocumentKind.pdf.isEditableText)
        XCTAssertTrue(DocumentKind.searchableKinds.contains(.text))
        XCTAssertTrue(DocumentKind.searchableKinds.contains(.json))
    }

    func testLegacyPreviewMarkdownModeMigratesToEditAndDefaultIsEdit() throws {
        XCTAssertEqual(MarkdownViewMode.allCases, [.edit, .readOnly])
        XCTAssertEqual(AppSettings().defaultMarkdownViewMode, .edit)
        XCTAssertEqual(MarkdownViewMode.migrating(rawValue: "preview"), .edit)
        XCTAssertEqual(MarkdownViewMode.migrating(rawValue: "edit"), .edit)
        XCTAssertEqual(MarkdownViewMode.migrating(rawValue: "split"), .edit)
        XCTAssertNil(MarkdownViewMode.migrating(rawValue: "unknown"))

        // ClosedTabSnapshot JSON decoding migrates legacy "preview" -> .edit
        let json = """
        {
          "filePath": "/tmp/note.md",
          "title": "note.md",
          "kind": "markdown",
          "pdfPageIndex": 0,
          "scrollOffsetY": 0,
          "zoomScale": 1.0,
          "orderIndex": 0,
          "markdownLayout": "preview"
        }
        """
        let decoded = try JSONDecoder().decode(ClosedTabSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.markdownLayout, .edit)

        // SQLite v17 -> v18 migration rewrites persisted 'preview' rows to 'edit'
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("migrate_v18.sqlite")

        let store = try WorkspaceStore(databaseURL: dbURL)
        let ws = Workspace(name: "LegacyMD", rootPath: dir.path)
        try store.saveWorkspace(ws)
        let group = WorkspaceGroup(name: "GroupMD")
        try store.saveGroup(group)
        let wsTabID = UUID().uuidString
        let grpTabID = UUID().uuidString
        let db = try SQLiteDatabase(path: dbURL.path)
        try db.execute("DELETE FROM schema_version WHERE version >= 18;")
        try db.execute("""
            INSERT INTO workspace_tabs (
                id, workspace_id, file_path, title, kind, pdf_page_index, scroll_offset_y,
                zoom_scale, is_pinned, order_index, last_accessed_at, markdown_layout
            ) VALUES (?, ?, ?, ?, 'markdown', 0, 0, 1.0, 0, 0, 0, 'preview');
            """, bindings: [.text(wsTabID), .text(ws.id.uuidString), .text("/tmp/a.md"), .text("a.md")])
        try db.execute("""
            INSERT INTO group_tabs (
                id, group_id, file_path, title, kind, pdf_page_index, scroll_offset_y,
                zoom_scale, is_pinned, order_index, last_accessed_at, markdown_layout
            ) VALUES (?, ?, ?, ?, 'markdown', 0, 0, 1.0, 0, 0, 0, 'preview');
            """, bindings: [.text(grpTabID), .text(group.id.uuidString), .text("/tmp/b.md"), .text("b.md")])
        try db.execute("INSERT OR REPLACE INTO app_settings (key, value) VALUES ('md_view_mode', 'preview');")

        let reopened = try WorkspaceStore(databaseURL: dbURL)
        XCTAssertEqual(try reopened.fetchSettings().defaultMarkdownViewMode, .edit)
        XCTAssertEqual(try reopened.fetchTabs(for: ws.id).first?.markdownLayout, .edit)
        XCTAssertEqual(try reopened.fetchGroupTabs(for: group.id).first?.markdownLayout, .edit)
    }

    func testDarkPagesStayWithTheirTabAcrossReopenAndUpgradeFromV18() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("v19.sqlite")
        let ws = Workspace(name: "Dark", rootPath: dir.path)
        let group = WorkspaceGroup(name: "DarkGroup")
        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(ws)
            try store.saveGroup(group)
            for table in ["workspace_tabs", "group_tabs"] {
                try store.db.execute("ALTER TABLE \(table) DROP COLUMN pdf_dark_pages;")
            }
            try store.db.execute("DELETE FROM schema_version WHERE version >= 19;")
        }
        let tabs = [true, false, nil].enumerated().map { index, dark in
            TabState(workspaceID: ws.id, filePath: "/tmp/\(index).pdf", kind: .pdf, pdfDarkPages: dark, orderIndex: index)
        }
        do {
            let upgraded = try WorkspaceStore(databaseURL: dbURL)
            try upgraded.saveTabs(tabs, for: ws.id)
            try upgraded.saveGroupTabs(tabs, for: group.id)
        }
        let reopened = try WorkspaceStore(databaseURL: dbURL)
        XCTAssertEqual(try reopened.fetchTabs(for: ws.id).map(\.pdfDarkPages), [true, false, nil])
        XCTAssertEqual(try reopened.fetchGroupTabs(for: group.id).map(\.pdfDarkPages), [true, false, nil])
    }

    func testFocusModeSurvivesReopenAndUpgradeFromV20() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("v20.sqlite")
        let ws = Workspace(name: "Focus", rootPath: dir.path)
        let group = WorkspaceGroup(name: "FocusGroup")
        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            try store.saveWorkspace(ws)
            try store.saveGroup(group)
            try store.saveUIState(WorkspaceUIState(workspaceID: ws.id, leftSidebarWidth: 300))
            try store.saveGroupUIState(WorkspaceUIState(workspaceID: group.id, isFullScreen: true), for: group.id)
            for table in ["workspace_ui_state", "group_ui_state"] {
                try store.db.execute("ALTER TABLE \(table) DROP COLUMN is_focus_mode;")
            }
            try store.db.execute("DELETE FROM schema_version WHERE version >= 21;")
        }
        do {
            let upgraded = try WorkspaceStore(databaseURL: dbURL)
            var state = try upgraded.fetchUIState(for: ws.id)
            XCTAssertFalse(state.isFocusMode)
            XCTAssertEqual(state.leftSidebarWidth, 300)
            var groupState = try upgraded.fetchGroupUIState(for: group.id)
            XCTAssertFalse(groupState.isFocusMode)
            XCTAssertTrue(groupState.isFullScreen)
            state.isFocusMode = true
            groupState.isFocusMode = true
            try upgraded.saveUIState(state)
            try upgraded.saveGroupUIState(groupState, for: group.id)
        }
        for _ in 0..<2 {
            let reopened = try WorkspaceStore(databaseURL: dbURL)
            XCTAssertTrue(try reopened.fetchUIState(for: ws.id).isFocusMode)
            XCTAssertTrue(try reopened.fetchGroupUIState(for: group.id).isFocusMode)
        }
    }
}
