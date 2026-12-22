import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewImage
@testable import PreviewMarkdown
import SwiftUI
import XCTest

/// Vim's window keys, the ⌃Tab keys, dropping a tab on a document, and splits of three and four panes.
@MainActor
final class PaneNavigationTests: XCTestCase {
    private var folder: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var window: NSWindow!
    private var savedVim: Any?

    override func setUp() async throws {
        _ = NSApplication.shared
        savedVim = UserDefaults.standard.object(forKey: WorkspaceSessionController.vimKey)
        UserDefaults.standard.set(true, forKey: WorkspaceSessionController.vimKey)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Nav-\(UUID().uuidString)").standardizedFileURL
        let lectures = folder.appendingPathComponent("Lectures")
        try FileManager.default.createDirectory(at: lectures, withIntermediateDirectories: true)
        try Data("# One".utf8).write(to: lectures.appendingPathComponent("One.md"))
        for name in ["A", "B", "C", "D", "E"] {
            try Data("# \(name)".utf8).write(to: folder.appendingPathComponent("\(name).md"))
        }
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Nav", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        coordinator = AppCoordinator(store: store)
        session = coordinator.session(for: workspace.id)
        session.availableCanvasWidth = 1400
        session.sidebarSpace = .directory
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedVim, forKey: WorkspaceSessionController.vimKey)
        window.close()
        try? FileManager.default.removeItem(at: folder)
    }

    private func event(_ key: String, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                         characters: key, charactersIgnoringModifiers: key, isARepeat: isRepeat, keyCode: 0)!
    }

    private func press(_ keys: String) { for key in keys { XCTAssertNil(session.handleVimKey(event(String(key)), in: window)) } }

    private func pane(_ key: String) {
        XCTAssertNil(session.handleVimKey(event("w", .control), in: window))
        XCTAssertNil(session.handleVimKey(event(key), in: window))
    }

    @discardableResult
    private func openTabs(_ names: String) -> [UUID] {
        names.map { name in
            session.openFile(folder.appendingPathComponent("\(name).md"), inNewTab: true, allowOutsideWorkspacePrompt: false)
            return session.activeTab!.id
        }
    }

    private func waitForTree() async throws {
        session.refreshFileTree()
        for _ in 0..<100 where session.visibleSidebarRows().count < 6 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(session.visibleSidebarRows().count, 6)
    }

    private var selectedName: String? { session.lastSelectedSidebarPath.map { URL(fileURLWithPath: $0).lastPathComponent } }

    // MARK: - Vim

    /// `/` in Visual mode stretches the selection to the match, Enter returns to the text, Esc goes back, and `n`
    /// counts from the cursor.
    func testVimSearchThroughTheFindBar() throws {
        let id = openTabs("A")[0]
        let controller = session.markdownController(for: id)
        let view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.isRichText = false
        view.string = "one two one two"
        window.contentView = view
        controller.textView = view
        view.setVim(true)
        let vim = try XCTUnwrap(view.vim)
        vim.onFind = { controller.onFindRequest?($0) }
        vim.onFindStep = { controller.onFindStep?($0) }
        view.setSelectedRange(NSRange(location: 4, length: 0))

        vim.press("v/")
        XCTAssertTrue(session.isFindPresented)
        XCTAssertEqual(session.vimSearch, VimSearch(from: 4, forward: true))
        session.findQuery = "one"
        session.submitFind()
        XCTAssertNil(session.vimSearch)
        XCTAssertTrue(session.isFindPresented, "the matches stay marked for n and N")
        XCTAssertEqual(session.findMatchIndex, 1)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 4, length: 5), "up to the first letter of the match")
        XCTAssertEqual(vim.mode, .visual)

        vim.press("\u{1B}N")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 0))
        XCTAssertEqual(session.findMatchIndex, 0)

        vim.press("w/")
        controller.revealTextMatch(NSRange(location: 8, length: 3))
        XCTAssertEqual(view.selectedRange(), NSRange(location: 8, length: 0))
        session.closeFind()
        XCTAssertFalse(session.isFindPresented)
        XCTAssertNil(session.vimSearch)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 4, length: 0), "Esc puts the cursor back")

        vim.press("n")
        XCTAssertTrue(session.isFindPresented, "n searches for the last text again")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 8, length: 0))
        XCTAssertEqual(vim.mode, .normal)

        // ⌘F opens the bar without a Vim search, so Enter keeps stepping through the matches.
        session.closeFind()
        session.openFind()
        XCTAssertNil(session.vimSearch)
        session.findMatchCount = 2
        let before = session.findMatchIndex
        session.submitFind()
        XCTAssertEqual(session.findMatchIndex, (before + 1) % 2)
    }

    func testWindowKeysWalkFromTheLeftPaneThroughFourPanes() {
        let ids = openTabs("ABCD")
        for (left, right) in zip(ids, ids.dropFirst()) { XCTAssertTrue(session.splitTab(right, beside: left, after: true)) }
        XCTAssertEqual(session.panes.map(\.id), ids)
        session.uiState.isLeftSidebarVisible = true
        for expected in [ids[2], ids[1], ids[0]] { pane("h"); XCTAssertEqual(session.activeTab?.id, expected) }
        XCTAssertFalse(session.isSidebarFocused)
        pane("h")
        XCTAssertTrue(session.isSidebarFocused)
        pane("h")
        XCTAssertTrue(session.isSidebarFocused)
        pane("l")
        XCTAssertFalse(session.isSidebarFocused)
        XCTAssertEqual(session.activeTab?.id, ids[0])
        pane("w")
        XCTAssertEqual(session.activeTab?.id, ids[1])
        pane("c")
        XCTAssertEqual(session.panes.count, 3)
        XCTAssertEqual(session.tabs.count, 4)
        pane("o")
        XCTAssertEqual(session.panes.count, 1)
    }

    func testWindowKeysSkipAHiddenLeftPane() {
        openTabs("A")
        session.uiState.isLeftSidebarVisible = false
        pane("h")
        XCTAssertFalse(session.isSidebarFocused)
    }

    func testListKeysOpenCloseAndLeaveFolders() async throws {
        openTabs("A")
        try await waitForTree()
        session.focusSidebar()
        XCTAssertEqual(selectedName, "A.md")
        press("gg")
        XCTAssertEqual(selectedName, "Lectures")
        press("l")
        XCTAssertEqual(session.visibleSidebarRows().count, 7)
        press("j")
        XCTAssertEqual(selectedName, "One.md")
        press("h")
        XCTAssertEqual(selectedName, "Lectures")
        press("h")
        XCTAssertEqual(session.visibleSidebarRows().count, 6)
        press("G")
        XCTAssertEqual(selectedName, "E.md")
        press("jk")
        XCTAssertEqual(selectedName, "D.md")
        press("l")
        XCTAssertEqual(session.activeTab?.title, "D.md")
        XCTAssertFalse(session.isSidebarFocused)
    }

    func testKeysAreLeftAloneWithoutVimInAPaletteOrWhileTyping() {
        openTabs("AB")
        let window = window!
        func passes(_ key: String, _ modifiers: NSEvent.ModifierFlags = []) -> Bool {
            session.handleVimKey(event(key, modifiers), in: window)?.charactersIgnoringModifiers == key
        }
        session.focusSidebar()
        session.isQuickOpenPresented = true
        XCTAssertTrue(passes("j"))
        XCTAssertTrue(passes("w", .control))
        session.isQuickOpenPresented = false
        session.presentNewDocumentPanel()
        XCTAssertTrue(passes("j"))
        session.isNewDocumentPanelPresented = false
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        XCTAssertTrue(passes("j"))
        XCTAssertTrue(passes("w", .control))
        window.makeFirstResponder(nil)
        UserDefaults.standard.set(false, forKey: WorkspaceSessionController.vimKey)
        XCTAssertTrue(passes("j"))
        XCTAssertTrue(passes("w", .control))
    }

    func testInsertModeKeepsControlWInEveryTextEditor() {
        for view in [MarkdownNSTextView(frame: .zero), PlainTextNSTextView(frame: .zero)] as [VimTextView] {
            XCTAssertTrue(MarkdownEditorController.isTyping(in: view), "there are no modes while Vim is off")
            view.setVim(true)
            XCTAssertFalse(MarkdownEditorController.isTyping(in: view))
            XCTAssertNil(session.handleVimKey(event("w", .control), in: focused(view)))
            session.pendingVimPrefix = nil
            view.vim?.press("i")
            XCTAssertTrue(MarkdownEditorController.isTyping(in: view))
            XCTAssertNotNil(session.handleVimKey(event("w", .control), in: focused(view)))
            view.setVim(false)
            XCTAssertNil(view.vim)
        }
    }

    private func focused(_ view: NSView) -> NSWindow {
        if view.window !== window { window.contentView?.addSubview(view) }
        window.makeFirstResponder(view)
        return window
    }

    // MARK: - Documents without a cursor

    func testKeysScrollAnImage() throws {
        let url = URL(fileURLWithPath: "/tmp/picture.png")
        let tab = TabState(workspaceID: session.workspace.id, filePath: url.path, kind: .image)
        session.tabs = [tab]
        session.uiState.activeTabID = tab.id
        let picture = SelectableImageView(url: url, image: NSImage(size: NSSize(width: 1000, height: 3000)))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        scroll.documentView = NSHostingView(rootView: picture.frame(width: 1000, height: 3000))
        scroll.documentView?.frame = NSRect(x: 0, y: 0, width: 1000, height: 3000)
        window.contentView?.addSubview(scroll)
        scroll.layoutSubtreeIfNeeded()
        window.makeFirstResponder(nil)
        func press(_ keys: String, _ modifiers: NSEvent.ModifierFlags = []) -> NSPoint {
            for key in keys { XCTAssertNil(session.handleVimKey(event(String(key), modifiers), in: window)) }
            return scroll.contentView.bounds.origin
        }
        let top = scroll.contentView.bounds.minY
        XCTAssertEqual(abs(press("j").y - top), 60)
        XCTAssertEqual(abs(press("4j").y - top), 300)
        XCTAssertEqual(press("3l").x, 180)
        XCTAssertEqual(press("9h").x, 0, "stops at the edge")
        XCTAssertEqual(abs(press("d", .control).y - top), 430)
        XCTAssertEqual(abs(press("G").y - top), 2700)
        XCTAssertEqual(press("gg").y, top)
        XCTAssertEqual(press("12").y, top)
        XCTAssertEqual(session.pendingVimPrefix, "12")
        XCTAssertNotNil(session.handleVimKey(event("\u{1B}"), in: window))
        XCTAssertNil(session.pendingVimPrefix, "Esc forgets the count")
    }

    func testKeysTurnToAPDFPage() throws {
        let document = PDFDocument()
        for index in 0..<20 { document.insert(PDFPage(), at: index) }
        let tab = TabState(workspaceID: session.workspace.id, filePath: "/tmp/paper.pdf", kind: .pdf)
        session.tabs = [tab]
        session.uiState.activeTabID = tab.id
        session.pdfDocuments[tab.id] = document
        func page(after keys: String) -> Int {
            for key in keys { _ = session.handleVimKey(event(String(key)), in: window) }
            return session.tabs[0].pdfPageIndex
        }
        XCTAssertEqual(page(after: "12G"), 11)
        XCTAssertEqual(page(after: "3l"), 14)
        XCTAssertEqual(page(after: "10h"), 4)
        XCTAssertEqual(page(after: "G"), 19)
        XCTAssertEqual(page(after: "999999999999G"), 19)
        XCTAssertEqual(page(after: "7gg"), 6)
        XCTAssertEqual(page(after: "gx"), 6)
        XCTAssertEqual(page(after: "gg"), 0)
    }

    func testShortcutGuideListsVimKeysOnlyWhileVimIsOn() {
        let vim = ShortcutGuideCatalog.entries(from: nil).filter { $0.section == "Vim" }
        XCTAssertFalse(vim.isEmpty)
        XCTAssertTrue(vim.allSatisfy { $0.title.hasPrefix("Vim: ") })
        XCTAssertEqual(KeycapShortcutView.tokens(for: "⌃W H"), ["⌃", "W", "H"])
        XCTAssertEqual(KeycapShortcutView.tokens(for: "Page Up"), ["Page Up"])
        UserDefaults.standard.set(false, forKey: WorkspaceSessionController.vimKey)
        XCTAssertFalse(ShortcutGuideCatalog.entries(from: nil).contains { $0.title.contains("Vim") })
    }

    // MARK: - ⌃Tab

    func testSwitcherClosesTheHighlightedTabOncePerPress() {
        let ids = openTabs("ABC")
        XCTAssertFalse(session.handleTabSwitcherKey(event("w", .control)))
        session.stepTabSwitcher(backward: false)
        XCTAssertEqual(session.tabSwitcherSelectedID, ids[1])
        XCTAssertTrue(session.handleTabSwitcherKey(event("w", .control)))
        XCTAssertTrue(session.handleTabSwitcherKey(event("w", .control, isRepeat: true)))
        XCTAssertEqual(Set(session.tabs.map(\.id)), [ids[0], ids[2]])
        XCTAssertEqual(session.tabSwitcherSelectedID, ids[0])
        session.commitTabSwitcherSelection()
        XCTAssertEqual(session.activeTab?.id, ids[0])
        session.stepTabSwitcher(backward: false)
        session.closeTabSwitcherSelection()
        session.closeTabSwitcherSelection()
        XCTAssertTrue(session.tabs.isEmpty)
        XCTAssertFalse(session.isTabSwitcherPresented)
    }

    func testSwitcherSplitsWithTheHighlightedTab() {
        let ids = openTabs("ABC")
        session.stepTabSwitcher(backward: false)
        XCTAssertTrue(session.handleTabSwitcherKey(event("s", .control)))
        XCTAssertFalse(session.isTabSwitcherPresented)
        XCTAssertEqual(session.panes.map(\.id), [ids[2], ids[1]])
        XCTAssertEqual(session.activeTab?.id, ids[1])
    }

    // MARK: - Three and four panes

    func testPanesFillTheWindowAndTheExtraOnesWaitWhenItShrinks() {
        let ids = openTabs("ABCDE")
        session.selectTab(ids[0])
        for id in ids[1...3].reversed() { XCTAssertTrue(session.splitTab(id, beside: ids[0], after: true)) }
        XCTAssertEqual(session.panes.map(\.id), Array(ids[0...3]))
        let layout = session.resolvedSplitLayout
        XCTAssertEqual(layout.visiblePanes.count, 4)
        XCTAssertEqual(layout.visiblePanes.reduce(0) { $0 + $1.width } + 3, 1400, accuracy: 0.5)
        XCTAssertFalse(session.splitTab(ids[4], beside: ids[0], after: true))
        XCTAssertNil(session.tabs.first { $0.id == ids[4] }?.splitGroupID)
        session.availableCanvasWidth = 1040
        session.focusPane(ids[3])
        XCTAssertEqual(session.resolvedSplitLayout.visiblePanes.count, 3)
        XCTAssertTrue(session.resolvedSplitLayout.visiblePanes.contains { $0.id == ids[3] })
        session.closeTab(ids[3])
        XCTAssertEqual(session.panes.count, 3)
    }

    func testDividerFollowsThePointerBackFromAPanesSmallestWidth() {
        let ids = openTabs("ABC")
        session.splitTab(ids[1], beside: ids[0], after: true)
        session.splitTab(ids[2], beside: ids[1], after: true)
        let start = session.resolvedSplitLayout.visiblePanes
        session.updatePaneWeightsAfterDrag(leftIndex: 1, deltaX: -500, from: start, commit: false)
        XCTAssertEqual(session.resolvedSplitLayout.visiblePanes[1].width, 340, accuracy: 0.5)
        session.updatePaneWeightsAfterDrag(leftIndex: 1, deltaX: 20, from: start, commit: true)
        let end = session.resolvedSplitLayout.visiblePanes
        XCTAssertEqual(end[1].width, start[1].width + 20, accuracy: 0.5)
        XCTAssertEqual(end[0].width, start[0].width, accuracy: 0.5)
    }

    func testSplitTabMovesWithinAndBetweenSplitsAndUnpins() {
        let ids = openTabs("ABCDE")
        session.splitTab(ids[1], beside: ids[0], after: false)
        XCTAssertEqual(session.panes.map(\.id), [ids[1], ids[0]])
        session.splitTab(ids[1], beside: ids[0], after: true)
        XCTAssertEqual(session.panes.map(\.id), [ids[0], ids[1]])
        session.splitTab(ids[3], beside: ids[2], after: true)
        // The pane it leaves behind is an ordinary tab again.
        session.splitTab(ids[1], beside: ids[3], after: true)
        XCTAssertEqual(session.panes.map(\.id), [ids[2], ids[3], ids[1]])
        XCTAssertNil(session.tabs.first { $0.id == ids[0] }?.splitGroupID)
        session.togglePinTab(ids[4])
        session.splitTab(ids[4], beside: ids[3], after: false)
        XCTAssertEqual(session.panes.map(\.id), [ids[2], ids[4], ids[3], ids[1]])
        XCTAssertFalse(session.tabs.contains(where: \.isPinned))
        XCTAssertEqual(session.tabs.map(\.orderIndex), Array(0..<5))
    }

    // MARK: - Dropping a tab on a document

    func testDropZonesAreTheOuterThirdsOfEachPane() throws {
        let left = UUID(), right = UUID()
        let panes = [(id: left, frame: CGRect(x: 0, y: 40, width: 400, height: 600)),
                     (id: right, frame: CGRect(x: 401, y: 40, width: 400, height: 600))]
        let zone = try XCTUnwrap(TabStripDragMath.splitZone(at: CGPoint(x: 790, y: 630), panes: panes))
        XCTAssertEqual(zone, PaneDropZone(paneID: right, after: true, rect: CGRect(x: 601, y: 40, width: 200, height: 600)))
        XCTAssertEqual(TabStripDragMath.splitZone(at: CGPoint(x: 5, y: 50), panes: panes)?.after, false)
        XCTAssertNil(TabStripDragMath.splitZone(at: CGPoint(x: 200, y: 300), panes: panes))
        XCTAssertNil(TabStripDragMath.splitZone(at: CGPoint(x: 5, y: 10), panes: panes))
    }

    private func startDrag(of tab: UUID, boxes: DropTargetFramesBox) -> (CGPoint) -> Void {
        let controller = session.tabDragController
        let entries = TabBarEntry.build(from: session.tabs)
        controller.updateLayout(entries: entries, tabWidth: 100, isInteractive: true)
        for (index, entry) in entries.enumerated() {
            controller.entryFramesInTitleBar[entry.id] = CGRect(x: CGFloat(index) * 103, y: 4, width: 100, height: 30)
        }
        boxes.canvasFrame = CGRect(x: 0, y: 40, width: 400, height: 260)
        controller.dropFrames = boxes
        let window = window!
        let height = window.frame.height
        let frame = controller.entryFramesInTitleBar["tab-\(tab.uuidString)"]!
        func screen(_ point: CGPoint) -> NSPoint { window.convertPoint(toScreen: NSPoint(x: point.x, y: height - point.y)) }
        let start = CGPoint(x: frame.midX, y: frame.midY)
        XCTAssertTrue(controller.handleMouseDown(atTitleBarPoint: start, screenPoint: screen(start), window: window, session: session))
        return { [session] in controller.handleMouseDragged(screenPoint: screen($0), window: window, session: session!) }
    }

    func testDraggingATabOntoTheOpenDocumentSplitsIt() {
        let ids = openTabs("ABC")
        session.selectTab(ids[0])
        let boxes = DropTargetFramesBox()
        boxes.paneFrames[ids[0]] = CGRect(x: 0, y: 40, width: 400, height: 260)
        let drag = startDrag(of: ids[2], boxes: boxes)
        XCTAssertEqual(session.activeTab?.id, ids[2])
        drag(CGPoint(x: 200, y: 200))
        XCTAssertEqual(session.activeTab?.id, ids[0], "The document that was open comes back so the tab can join it")
        XCTAssertNil(session.tabDragController.canvasDrop?.zone)
        drag(CGPoint(x: 20, y: 250))
        XCTAssertEqual(session.tabDragController.canvasDrop?.zone?.after, false)
        session.tabDragController.handleMouseUp(session: session)
        XCTAssertNil(session.tabDragController.canvasDrop)
        XCTAssertEqual(session.panes.map(\.id), [ids[2], ids[0]])
    }

    func testDropInTheMiddleAndEscapeLeaveTheTabsAlone() {
        let ids = openTabs("ABC")
        let boxes = DropTargetFramesBox()
        // Dragging the tab that is already open brings up the one used before it.
        boxes.paneFrames[ids[1]] = CGRect(x: 0, y: 40, width: 400, height: 260)
        var drag = startDrag(of: ids[2], boxes: boxes)
        drag(CGPoint(x: 200, y: 200))
        XCTAssertEqual(session.activeTab?.id, ids[1])
        session.tabDragController.handleMouseUp(session: session)
        XCTAssertEqual(session.activeTab?.id, ids[2])
        XCTAssertEqual(session.panes.count, 1)
        drag = startDrag(of: ids[2], boxes: boxes)
        drag(CGPoint(x: 390, y: 200))
        XCTAssertTrue(session.tabDragController.cancelDrag(session: session))
        XCTAssertNil(session.tabDragController.canvasDrop)
        XCTAssertEqual(session.tabs.map(\.id), ids)
        XCTAssertEqual(session.panes.count, 1)
        XCTAssertEqual(session.activeTab?.id, ids[2])
    }
}
