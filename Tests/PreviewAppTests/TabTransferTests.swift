import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class TabTransferTests: XCTestCase {
    private var folder: URL!
    private var databaseURL: URL!
    private var coordinator: AppCoordinator!
    private var first: Workspace!
    private var second: Workspace!

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Transfer-\(UUID().uuidString)")
        for name in ["first", "second"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        for name in ["A", "B", "C"] {
            try Data("# \(name)".utf8).write(to: url("\(name).md"))
        }
        let pdf = PDFDocument()
        pdf.insert(PDFPage(), at: 0)
        pdf.insert(PDFPage(), at: 1)
        XCTAssertTrue(pdf.write(to: url("Paper.pdf")))
        databaseURL = folder.appendingPathComponent("store.sqlite")
        let store = try WorkspaceStore(databaseURL: databaseURL)
        first = Workspace(name: "First", rootPath: folder.appendingPathComponent("first").path)
        second = Workspace(name: "Second", rootPath: folder.appendingPathComponent("second").path)
        try store.saveWorkspace(first)
        try store.saveWorkspace(second)
        coordinator = AppCoordinator(
            store: store,
            foreignFileCache: ForeignFileCacheService(baseDirectoryURL: folder.appendingPathComponent("cache"))
        )
        coordinator.onRequestOpenWindow = { _ in }
    }

    override func tearDown() async throws {
        coordinator = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func url(_ name: String) -> URL {
        folder.appendingPathComponent("first").appendingPathComponent(name)
    }

    private var source: WorkspaceSessionController { coordinator.session(for: first.id) }
    private var destination: WorkspaceSessionController { coordinator.session(for: second.id) }

    @discardableResult
    private func open(_ name: String, in session: WorkspaceSessionController) throws -> UUID {
        session.openFile(url(name), inNewTab: true, allowOutsideWorkspacePrompt: false)
        return try XCTUnwrap(session.activeTab?.id)
    }

    // MARK: - State

    func testAMovedTabKeepsItsIdentityAndPlace() throws {
        let id = try open("A.md", in: source)
        source.tabs[0].zoomScale = 1.4
        source.tabs[0].scrollOffsetY = 220
        source.tabs[0].markdownLayout = .readOnly
        source.tabs[0].isPinned = true
        XCTAssertTrue(coordinator.moveTab(id, from: source, to: .window(destination)))
        XCTAssertTrue(source.tabs.isEmpty)
        let tab = try XCTUnwrap(destination.activeTab)
        XCTAssertEqual(tab.id, id)
        XCTAssertEqual(tab.workspaceID, second.id)
        XCTAssertEqual(tab.zoomScale, 1.4)
        XCTAssertEqual(tab.scrollOffsetY, 220)
        XCTAssertEqual(tab.markdownLayout, .readOnly)
        XCTAssertFalse(tab.isPinned)
        XCTAssertNil(source.markdownTexts[id])
    }

    func testAnUnsavedNoteKeepsItsTextAndUndoAndSavesFromItsNewWindow() throws {
        let id = try open("A.md", in: source)
        source.markdownController(for: id).recordDetachedEdit(from: "# A", to: "# A, edited")
        source.updateMarkdownText("# A, edited", for: id)
        XCTAssertTrue(coordinator.moveTab(id, from: source, to: .window(destination)))
        XCTAssertEqual(destination.markdownTexts[id], "# A, edited")
        XCTAssertTrue(destination.isDocumentDirty(id))
        destination.undoActiveDocument()
        XCTAssertEqual(destination.markdownTexts[id], "# A")
        destination.redoActiveDocument()
        XCTAssertEqual(destination.markdownTexts[id], "# A, edited")
        XCTAssertNil(source.markdownTexts[id])
        XCTAssertTrue(destination.saveDocument(id))
        XCTAssertEqual(try String(contentsOf: url("A.md"), encoding: .utf8), "# A, edited")
    }

    func testPDFEditsUndoInTheDestinationAfterTheSourceIsGone() throws {
        let id = try open("Paper.pdf", in: source)
        source.addStickyNote(text: "Note", at: CGPoint(x: 100, y: 100), onPageAt: 0)
        source.startFreeTextBox(at: CGPoint(x: 120, y: 200), onPageAt: 0)
        source.textBoxController.update(text: "Box")
        source.finishFreeTextEditing()
        let page = try XCTUnwrap(source.pdfDocuments[id]?.page(at: 0))
        XCTAssertEqual(page.annotations.filter { $0.type == "Text" || $0.type == "FreeText" }.count, 2)

        weak var released: WorkspaceSessionController?
        try autoreleasepool {
            let solo = coordinator.session(for: coordinator.createTemporaryWindowID())
            XCTAssertTrue(coordinator.moveTab(id, from: source, to: .window(solo)))
            released = solo
            XCTAssertTrue(coordinator.moveTab(id, from: solo, to: .window(destination)))
            XCTAssertTrue(solo.tabs.isEmpty)
        }
        coordinator.focusedSession = destination
        _ = released
        XCTAssertTrue(destination.isDocumentDirty(id))
        destination.undoActiveDocument()
        destination.undoActiveDocument()
        XCTAssertEqual(page.annotations.filter { $0.type == "Text" || $0.type == "FreeText" }.count, 0)
        destination.redoActiveDocument()
        destination.redoActiveDocument()
        XCTAssertEqual(page.annotations.filter { $0.type == "Text" || $0.type == "FreeText" }.count, 2)
    }

    func testAnUntitledNoteKeepsItsTextAndPastedImages() throws {
        source.createUntitledMarkdownNote()
        let id = try XCTUnwrap(source.activeTab?.id)
        source.updateMarkdownText("Draft", for: id)
        let assets = folder.appendingPathComponent("untitled-assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data([1]).write(to: assets.appendingPathComponent("image.png"))
        source.untitledAssetFolders[id] = assets
        XCTAssertTrue(coordinator.moveTab(id, from: source, to: .window(destination)))
        XCTAssertEqual(destination.markdownTexts[id], "Draft")
        XCTAssertEqual(destination.untitledAssetFolders[id], assets)
        XCTAssertTrue(FileManager.default.fileExists(atPath: assets.appendingPathComponent("image.png").path))
    }

    func testAForeignPDFWhoseOriginalIsGoneSurvivesTheSourceWindowClosing() throws {
        let outside = folder.appendingPathComponent("Outside.pdf")
        try FileManager.default.copyItem(at: url("Paper.pdf"), to: outside)
        let solo = coordinator.session(for: coordinator.createTemporaryWindowID())
        solo.openFile(url("A.md"), inNewTab: true, allowOutsideWorkspacePrompt: false)
        source.receiveDroppedPDF(outside)
        let id = try XCTUnwrap(source.activeTab?.id)
        XCTAssertNotNil(source.activeTab?.foreignCacheEntry)
        try FileManager.default.removeItem(at: outside)
        source.tabs[0].isOpenedFromMissingOriginalCache = true
        XCTAssertTrue(coordinator.moveTab(id, from: source, to: .window(solo)))
        coordinator.unregisterWindow(forSession: source)
        let entry = try XCTUnwrap(solo.activeTab?.foreignCacheEntry)
        let cached = try XCTUnwrap(coordinator.foreignFileCache.cacheFileURL(for: entry))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cached.path))
    }

    // MARK: - Rules

    func testATabArrivesAfterPinnedTabsAndNeverInsideASplit() throws {
        let a = try open("A.md", in: destination)
        let b = try open("B.md", in: destination)
        let group = UUID()
        for index in 0..<2 { destination.tabs[index].splitGroupID = group }
        XCTAssertEqual(destination.tabInsertionIndex(for: 1), 2)
        XCTAssertEqual(destination.tabInsertionIndex(for: 0), 0)
        XCTAssertEqual(destination.tabInsertionIndex(for: nil), 2)
        for index in 0..<2 { destination.tabs[index].splitGroupID = nil }
        destination.tabs[0].isPinned = true
        XCTAssertEqual(destination.tabInsertionIndex(for: 0), 1)
        let c = try open("C.md", in: source)
        XCTAssertTrue(coordinator.moveTab(c, from: source, to: .window(destination, index: 0)))
        XCTAssertEqual(destination.tabs.map(\.id), [a, c, b])
    }

    func testMovingOutOfATwoPaneSplitClearsTheSplit() throws {
        let a = try open("A.md", in: source)
        let b = try open("B.md", in: source)
        source.splitFocusedPane(withTabID: a)
        XCTAssertNotNil(source.tabs.first { $0.id == b }?.splitGroupID)
        XCTAssertTrue(coordinator.moveTab(b, from: source, to: .window(destination)))
        XCTAssertEqual(source.tabs.map(\.id), [a])
        XCTAssertNil(source.tabs[0].splitGroupID)
        XCTAssertNil(destination.activeTab?.splitGroupID)
    }

    func testAFileAlreadyOpenThereIsSelectedUnlessThatCopyHasUnsavedChanges() throws {
        let there = try open("A.md", in: destination)
        try open("B.md", in: destination)
        let here = try open("A.md", in: source)
        destination.updateMarkdownText("unsaved there", for: there)
        XCTAssertFalse(coordinator.moveTab(here, from: source, to: .window(destination)))
        XCTAssertEqual(source.tabs.map(\.id), [here])
        XCTAssertEqual(source.statusMessage, "“A.md” has unsaved changes in the other window.")
        XCTAssertTrue(destination.saveDocument(there))
        XCTAssertTrue(coordinator.moveTab(here, from: source, to: .window(destination)))
        XCTAssertTrue(source.tabs.isEmpty)
        XCTAssertEqual(destination.tabs.count, 2)
        XCTAssertEqual(destination.activeTab?.id, there)
    }

    func testAFileAlreadyOpenThereStaysWhenTheSourceCannotBeSaved() throws {
        try open("A.md", in: destination)
        let here = try open("A.md", in: source)
        source.updateMarkdownText("mine", for: here)
        try Data("# changed on disk".utf8).write(to: url("A.md"))
        XCTAssertFalse(coordinator.moveTab(here, from: source, to: .window(destination)))
        XCTAssertEqual(source.tabs.map(\.id), [here])
        XCTAssertEqual(source.markdownTexts[here], "mine")
    }

    func testASoloWindowThatStillListsAFileStaysOpen() throws {
        let solo = coordinator.session(for: coordinator.createTemporaryWindowID())
        let id = try open("A.md", in: solo)
        solo.externalFilePaths = [url("Unsupported.bin").path]
        XCTAssertTrue(coordinator.moveTab(id, from: solo, to: .window(source)))
        XCTAssertTrue(coordinator.sessions.values.contains { $0 === solo })
        XCTAssertEqual(solo.externalFilePaths, [url("Unsupported.bin").path])
        XCTAssertTrue(coordinator.closedRestoreHistory.isEmpty)
    }

    func testEmptiedWindowsAndRefusals() throws {
        let solo = coordinator.session(for: coordinator.createTemporaryWindowID())
        let only = try open("A.md", in: solo)
        XCTAssertFalse(coordinator.moveTab(only, from: solo, to: .newWindow()), "already alone in a Solo window")
        XCTAssertTrue(coordinator.moveTab(only, from: solo, to: .window(source)))
        XCTAssertFalse(coordinator.sessions.values.contains { $0 === solo }, "the empty Solo window closes")
        XCTAssertTrue(coordinator.moveTab(only, from: source, to: .window(destination)))
        XCTAssertTrue(source.tabs.isEmpty)
        XCTAssertTrue(coordinator.sessions.values.contains { $0 === source }, "a workspace window stays")

        destination.openGraphTab()
        let graph = try XCTUnwrap(destination.activeTab?.id)
        XCTAssertFalse(coordinator.moveTab(graph, from: destination, to: .window(source)))
        XCTAssertFalse(coordinator.moveTab(graph, from: destination, to: .newWindow()))
        XCTAssertFalse(coordinator.moveTab(only, from: destination, to: .window(destination)))
    }

    func testAnEmptiedGroupStaysAndGroupsKeepTheirTabsAcrossAReopen() throws {
        let one = coordinator.createGroup(name: "One", workspaceID: first.id, color: .amber)
        let two = coordinator.createGroup(name: "Two", workspaceID: second.id, color: .amber)
        source.switchToGroup(one)
        destination.switchToGroup(two)
        let id = try open("A.md", in: source)
        XCTAssertTrue(coordinator.moveTab(id, from: source, to: .window(destination)))
        XCTAssertTrue(coordinator.groups.contains { $0.id == one.id })
        XCTAssertEqual(destination.activeGroup?.filePaths.contains(url("A.md").path), true)
        let store = try WorkspaceStore(databaseURL: databaseURL)
        XCTAssertEqual(try store.fetchGroupTabs(for: one.id).map(\.id), [])
        XCTAssertEqual(try store.fetchGroupTabs(for: two.id).map(\.id), [id])
    }

    func testAMovedTranslationKeepsItsPageAndAddsNoFileToTheGroup() throws {
        coordinator.setAIEnabled(true)
        let pdf = try open("Paper.pdf", in: source)
        source.translateActiveDocument()
        let index = try XCTUnwrap(source.tabs.firstIndex { $0.kind == .translation })
        source.tabs[index].pdfPageIndex = 1
        let id = source.tabs[index].id
        let group = WorkspaceGroup(name: "Reading", workspaceID: second.id)
        coordinator.updateGroup(group)
        destination.activeGroup = group

        // The PDF being open there doesn't make them the same tab.
        XCTAssertTrue(coordinator.moveTab(pdf, from: source, to: .window(destination)))
        XCTAssertTrue(coordinator.moveTab(id, from: source, to: .window(destination)))
        XCTAssertEqual(destination.activeTab?.id, id)
        XCTAssertEqual(destination.activeTab?.pdfPageIndex, 1)
        XCTAssertEqual(destination.originalTab(for: try XCTUnwrap(destination.activeTab))?.id, pdf)
        XCTAssertNil(source.translations[id])
        XCTAssertEqual(destination.activeGroup?.filePaths, [url("Paper.pdf").standardizedFileURL.path])
        destination.translations[id]?.stop()
    }

    func testAMoveIsNotACloseAndIsSavedOnlyInTheDestination() throws {
        let id = try open("A.md", in: source)
        try open("B.md", in: source)
        let history = coordinator.closedRestoreHistory.count
        XCTAssertTrue(coordinator.moveTab(id, from: source, to: .window(destination)))
        XCTAssertEqual(coordinator.closedRestoreHistory.count, history)
        let store = try WorkspaceStore(databaseURL: databaseURL)
        XCTAssertFalse(try store.fetchTabs(for: first.id).contains { $0.id == id })
        XCTAssertEqual(try store.fetchTabs(for: second.id).map(\.id), [id])
    }

    func testPullingATabOutOpensASoloWindowWithIt() throws {
        var opened: [UUID] = []
        coordinator.onRequestOpenWindow = { opened.append($0) }
        let id = try open("A.md", in: source)
        XCTAssertTrue(coordinator.moveTab(id, from: source, to: .newWindow(at: NSPoint(x: 500, y: 500))))
        let windowID = try XCTUnwrap(opened.first)
        let solo = coordinator.session(for: windowID)
        XCTAssertTrue(solo.isTemporaryWindow)
        XCTAssertEqual(solo.tabs.map(\.id), [id])
        XCTAssertNotNil(coordinator.pendingWindowFrames[windowID])
        XCTAssertTrue(source.tabs.isEmpty)
    }
}

// MARK: - Drag

extension TabTransferTests {
    /// The line used to be drawn only between tabs, so a window without any showed nothing.
    func testAnEmptyStripShowsWhereADroppedTabWillLand() async throws {
        let session = destination
        let view = NSHostingView(
            rootView: TopTabBarView(session: session, onRequestNewWorkspace: {}).environment(coordinator)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 44), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        func picture() async throws -> Data {
            try await Task.sleep(for: .milliseconds(200))
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.tiffRepresentation)
        }
        XCTAssertTrue(session.tabs.isEmpty)
        let plain = try await picture()
        session.tabDragController.setIncomingEntry(0)
        let marked = try await picture()
        XCTAssertNotEqual(marked, plain)
        session.tabDragController.setIncomingEntry(nil)
        let cleared = try await picture()
        XCTAssertEqual(cleared, plain)
    }

    func testATabIsPulledOutOnlyPastTheMargin() {
        let frame = CGRect(x: 100, y: 100, width: 800, height: 600)
        func destination(_ x: CGFloat, _ y: CGFloat, under: Int?) -> TabDragDestination {
            TabStripDragMath.destination(pointer: CGPoint(x: x, y: y), sourceFrame: frame, windowUnderPointer: under)
        }
        XCTAssertEqual(destination(400, 400, under: 7), .source)
        XCTAssertEqual(destination(400, 735, under: nil), .source)
        XCTAssertEqual(destination(400, 737, under: nil), .newWindow)
        XCTAssertEqual(destination(1_200, 400, under: 7), .window(7))
    }

    func testTheInsertionIndexFollowsTheEntriesMiddles() {
        let entries = [CGRect(x: 0, y: 0, width: 100, height: 30), CGRect(x: 102, y: 0, width: 200, height: 30)]
        XCTAssertEqual(TabStripDragMath.insertionIndex(at: 20, entryFrames: entries), 0)
        XCTAssertEqual(TabStripDragMath.insertionIndex(at: 120, entryFrames: entries), 1)
        XCTAssertEqual(TabStripDragMath.insertionIndex(at: 400, entryFrames: entries), 2)
        XCTAssertEqual(TabStripDragMath.insertionIndex(at: 400, entryFrames: []), 0)
    }

    func testDraggingATabOutOfItsWindowOpensItInANewOne() async throws {
        var opened: [UUID] = []
        coordinator.onRequestOpenWindow = { opened.append($0) }
        let a = try open("A.md", in: source)
        let b = try open("B.md", in: source)
        let window = WorkspaceWindow(
            contentRect: NSRect(x: 60, y: 60, width: 1_200, height: 700),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: WorkspaceWindowView(session: source).environment(coordinator))
        window.orderFrontRegardless()
        defer {
            window.contentView = nil
            window.close()
        }
        try await Task.sleep(for: .milliseconds(600))
        let controller = source.tabDragController
        let tabs = controller.restingEntryFrames().map(\.frame)
        XCTAssertEqual(tabs.count, 2)
        func screen(_ point: CGPoint) -> NSPoint {
            window.convertPoint(toScreen: NSPoint(x: point.x, y: window.frame.height - point.y))
        }
        let start = CGPoint(x: tabs[0].midX - 20, y: tabs[0].midY)
        XCTAssertTrue(controller.handleMouseDown(atTitleBarPoint: start, screenPoint: screen(start), window: window, session: source))
        let outside = NSPoint(x: window.frame.maxX + 200, y: window.frame.midY)

        controller.handleMouseDragged(screenPoint: outside, window: window, session: source)
        XCTAssertTrue(controller.isOutsideWindow)
        XCTAssertNotNil(controller.dragLabel)
        XCTAssertTrue(controller.cancelDrag(session: source))
        XCTAssertNil(controller.dragLabel)
        XCTAssertEqual(source.tabs.map(\.id), [a, b])
        controller.handleMouseUp(session: source)
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertTrue(controller.handleMouseDown(atTitleBarPoint: start, screenPoint: screen(start), window: window, session: source))
        controller.handleMouseDragged(screenPoint: outside, window: window, session: source)
        controller.handleMouseUp(session: source)
        XCTAssertNil(controller.dragLabel)
        XCTAssertFalse(controller.isDragging)
        XCTAssertEqual(source.tabs.map(\.id), [b])
        XCTAssertEqual(coordinator.session(for: try XCTUnwrap(opened.first)).tabs.map(\.id), [a])
    }

    func testDroppingOnAnotherWindowsStripPlacesTheTabThereAndElsewherePutsItLast() async throws {
        let a = try open("A.md", in: source)
        try open("B.md", in: source)
        let c = try open("C.md", in: destination)
        var windows: [WorkspaceWindow] = []
        defer {
            for window in windows {
                window.contentView = nil
                window.close()
            }
        }
        for (session, x) in [(source, 0.0), (destination, 700.0)] {
            let window = WorkspaceWindow(
                contentRect: NSRect(x: x, y: 80, width: 640, height: 500),
                styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: WorkspaceWindowView(session: session).environment(coordinator))
            coordinator.registerWindow(window, forSession: session)
            window.orderFrontRegardless()
            windows.append(window)
        }
        try await Task.sleep(for: .milliseconds(800))
        let (from, to) = (windows[0], windows[1])
        try XCTSkipUnless(to.frame.minX - from.frame.maxX > TabStripDragMath.windowExitMargin, "the windows overlap here")
        let controller = source.tabDragController
        let tab = controller.restingEntryFrames()[0].frame
        func screen(_ point: CGPoint, in window: NSWindow) -> NSPoint {
            window.convertPoint(toScreen: NSPoint(x: point.x, y: window.frame.height - point.y))
        }
        let start = CGPoint(x: tab.midX - 20, y: tab.midY)
        XCTAssertTrue(controller.handleMouseDown(
            atTitleBarPoint: start, screenPoint: screen(start, in: from), window: from, session: source
        ))
        let there = destination.tabDragController.restingEntryFrames()[0].frame
        let onStrip = screen(CGPoint(x: there.minX + 10, y: there.midY), in: to)
        controller.handleMouseDragged(screenPoint: onStrip, window: from, session: source)
        try XCTSkipUnless(controller.outsideDrag?.target === destination, "another app's window is in the way")
        XCTAssertEqual(controller.outsideDrag?.index, 0)
        XCTAssertEqual(destination.tabDragController.incomingEntry, 0)
        let inDocument = screen(CGPoint(x: there.minX + 10, y: 300), in: to)
        controller.handleMouseDragged(screenPoint: inDocument, window: from, session: source)
        XCTAssertNil(controller.outsideDrag?.index)
        XCTAssertEqual(destination.tabDragController.incomingEntry, 1)
        controller.handleMouseDragged(screenPoint: onStrip, window: from, session: source)
        controller.handleMouseUp(session: source)
        XCTAssertNil(destination.tabDragController.incomingEntry)
        XCTAssertEqual(destination.tabs.map(\.id), [a, c])
    }
}
