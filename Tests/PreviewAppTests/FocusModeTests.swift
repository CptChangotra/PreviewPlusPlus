import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class FocusModeTests: XCTestCase {
    private var folder: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var workspace: Workspace!

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Focus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let long = (1...200).map { "Line \($0)" }.joined(separator: "\n\n")
        for name in ["A", "B", "C"] {
            try Data("# \(name)\n\n\(long)".utf8).write(to: folder.appendingPathComponent("\(name).md"))
        }
        let pdf = PDFDocument()
        pdf.insert(PDFPage(), at: 0)
        pdf.write(to: folder.appendingPathComponent("Paper.pdf"))
        let store = try WorkspaceStore(inMemory: true)
        workspace = Workspace(name: "Focus", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        coordinator = AppCoordinator(store: store)
        session = coordinator.session(for: workspace.id)
    }

    override func tearDown() async throws {
        session.focusBar.stop()
        session.closeAllTerminals()
        try? FileManager.default.removeItem(at: folder)
    }

    private func open(_ name: String) {
        session.openFile(folder.appendingPathComponent(name), inNewTab: true, allowOutsideWorkspacePrompt: false)
    }

    // MARK: - State

    func testTogglingLeavesTheDockedLayoutAlone() {
        session.uiState.isLeftSidebarVisible = true
        session.uiState.isRightInspectorVisible = true
        session.uiState.leftSidebarWidth = 260
        session.uiState.rightInspectorWidth = 270
        session.setFocusMode(true)
        session.setFocusMode(false)
        XCTAssertTrue(session.uiState.isLeftSidebarVisible)
        XCTAssertTrue(session.uiState.isRightInspectorVisible)
        XCTAssertEqual(session.uiState.leftSidebarWidth, 260)
        XCTAssertEqual(session.uiState.rightInspectorWidth, 270)
    }

    func testSidePaneShortcutsUseOverlaysWhichLeavingHides() {
        session.uiState.isLeftSidebarVisible = true
        session.uiState.isRightInspectorVisible = false
        session.setFocusMode(true)
        session.toggleLeftSidebar()
        XCTAssertEqual(session.leftSidebarOverlay, .pinned)
        XCTAssertTrue(session.uiState.isLeftSidebarVisible)
        session.toggleRightInspector()
        XCTAssertEqual(session.rightInspectorOverlay, .pinned)
        XCTAssertFalse(session.uiState.isRightInspectorVisible)
        session.setRightIslandOpen(false)
        session.terminalPanel.placement = .right
        session.toggleTerminal()
        XCTAssertEqual(session.rightInspectorOverlay, .pinned)
        session.setFocusMode(false)
        XCTAssertEqual(session.leftSidebarOverlay, .hidden)
        XCTAssertEqual(session.rightInspectorOverlay, .hidden)
    }

    func testChoosingASidebarSpacePinsAHiddenPaneAndLeavesAHoveredOneHovered() {
        session.setFocusMode(true)
        session.selectSidebarSpace(.verticalTabs)
        XCTAssertEqual(session.leftSidebarOverlay, .pinned)
        session.leftSidebarOverlay = .hovered
        session.selectSidebarSpace(.directory)
        XCTAssertEqual(session.leftSidebarOverlay, .hovered)
    }

    func testFullScreenReturnsToFocusModeAndDoesNotTurnItOn() {
        session.isFullScreen = true
        session.isFullScreen = false
        XCTAssertFalse(session.isFocusMode)
        session.setFocusMode(true)
        session.isFullScreen = true
        session.isFullScreen = false
        XCTAssertTrue(session.isFocusMode)
        XCTAssertTrue(session.hidesChrome)
    }

    func testSwitchingWorkspaceAndGroupKeepsTheWindowsMode() throws {
        let other = Workspace(name: "Other", rootPath: folder.path)
        try coordinator.store.saveWorkspace(other)
        let group = WorkspaceGroup(name: "Reading", workspaceID: workspace.id)
        try coordinator.store.saveGroup(group)
        session.setFocusMode(true)
        session.switchToGroup(group)
        XCTAssertTrue(session.isFocusMode)
        session.switchWorkspace(to: other)
        XCTAssertTrue(session.isFocusMode)
    }

    func testTheWindowFrameIsStillSavedInFocusMode() {
        session.setFocusMode(true)
        let window = NSWindow(contentRect: NSRect(x: 120, y: 130, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: true)
        session.flushWindowGeometrySave(for: window)
        XCTAssertEqual(session.uiState.windowFrame, window.frame)
    }

    func testTheTourTurnsItOffAndTheStartupChooserRefusesIt() {
        session.setFocusMode(true)
        session.startTutorial(in: folder.appendingPathComponent("Tour"))
        XCTAssertFalse(session.isFocusMode)
        session.isWorkspaceAutoOpenActive = true
        session.setFocusMode(true)
        XCTAssertFalse(session.isFocusMode)
    }

    // MARK: - When the strip opens

    func testStripOpensOnlyAtTheTopEdgeThenStaysForItsWholeHeight() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: true)
        let model = FullScreenNavigationModel()
        let frame = CGRect(x: 50_000, y: 100, width: 1000, height: 800)
        let zones = FullScreenNavigationModel.focusZones(
            window: frame, screen: CGRect(x: 49_000, y: 0, width: 3000, height: 1200),
            visible: CGRect(x: 49_000, y: 0, width: 3000, height: 1170), barBottom: 80)
        model.track(window, region: zones.region, trigger: zones.trigger)
        defer { model.stop() }
        model.pointerMoved(to: CGPoint(x: 50_500, y: frame.maxY - 26))
        XCTAssertFalse(model.isOpen)
        model.pointerMoved(to: CGPoint(x: 50_500, y: frame.maxY - 5), isPressed: true)
        XCTAssertFalse(model.isOpen, "selecting up to the edge leaves it hidden")
        model.pointerMoved(to: CGPoint(x: 50_500, y: 500))
        model.pointerMoved(to: CGPoint(x: 50_500, y: frame.maxY - 25))
        XCTAssertTrue(model.isOpen)
        model.pointerMoved(to: CGPoint(x: 50_500, y: frame.maxY - 79), isPressed: true)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(model.isOpen)
        model.pointerMoved(to: CGPoint(x: 50_500, y: frame.maxY - 90))
        for _ in 0..<100 where model.isOpen { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(model.isOpen)
    }

    func testZonesReachTheTopOfTheScreenOnlyUnderTheMenuBar() {
        let screen = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        let visible = CGRect(x: -1920, y: -200, width: 1920, height: 1055)
        let middle = FullScreenNavigationModel.focusZones(
            window: CGRect(x: -1500, y: 0, width: 800, height: 600), screen: screen, visible: visible, barBottom: 80)
        XCTAssertEqual(middle.trigger, CGRect(x: -1500, y: 575, width: 800, height: 25))
        XCTAssertEqual(middle.region, CGRect(x: -1500, y: 520, width: 800, height: 80))
        let top = FullScreenNavigationModel.focusZones(
            window: CGRect(x: -1500, y: 255, width: 800, height: 600), screen: screen, visible: visible, barBottom: 80)
        XCTAssertEqual(top.trigger.maxY, screen.maxY)
        XCTAssertEqual(top.region.maxY, screen.maxY)
        XCTAssertEqual(top.trigger.minY, 855 - 25)
    }

    func testFloatingControlsSitBelowTheZoneThatOpensTheStrip() {
        let view = WorkspaceWindowView(session: session)
        XCTAssertEqual(view.documentInset(for: .graph), AppGlassLayout.toolbarInset)
        session.setFocusMode(true)
        let zone = FullScreenNavigationModel.focusTriggerHeight
        XCTAssertGreaterThan(view.focusModeBarInset, zone)
        XCTAssertGreaterThan(view.documentInset(for: .graph), zone)
        XCTAssertEqual(view.documentInset(for: .translation), view.focusModeBarInset, "its bar would cover the text")
        XCTAssertEqual(view.documentInset(for: .markdown), 0)
    }

    // MARK: - Hosted window

    private final class Hosted {
        let window: WorkspaceWindow
        let host: NSView

        @MainActor
        init(session: WorkspaceSessionController, coordinator: AppCoordinator) {
            host = NSHostingView(rootView: WorkspaceWindowView(session: session).environment(coordinator))
            window = WorkspaceWindow(
                contentRect: NSRect(x: 60, y: 60, width: 1_200, height: 700),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.contentView = host
            window.orderFrontRegardless()
        }

        @MainActor
        func settle(_ milliseconds: Int = 600) async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(milliseconds))
            host.layoutSubtreeIfNeeded()
        }

        @MainActor
        func screenPoint(_ point: CGPoint) -> NSPoint {
            window.convertPoint(toScreen: NSPoint(x: point.x, y: window.frame.height - point.y))
        }

        @MainActor
        func views<T: NSView>(_ type: T.Type, in view: NSView? = nil) -> [T] {
            let view = view ?? host
            return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
        }

        @MainActor
        func close() {
            window.contentView = nil
            window.close()
        }
    }

    /// Opens the strip from far away, so the real pointer cannot interfere.
    private func openStrip(_ hosted: Hosted) {
        let far = CGRect(x: 50_000, y: 900, width: 1000, height: 80)
        session.focusBar.track(hosted.window, region: far, trigger: far)
        session.focusBar.pointerMoved(to: CGPoint(x: 50_500, y: 940))
    }

    func testTogglingKeepsTheDocumentViewsSelectionAndUndo() async throws {
        open("A.md")
        session.setMarkdownViewMode(.edit, for: try XCTUnwrap(session.activeTab?.id))
        let hosted = Hosted(session: session, coordinator: coordinator)
        defer { hosted.close() }
        try await hosted.settle()
        let text = try XCTUnwrap(hosted.views(NSTextView.self).first { $0.string.hasPrefix("# A") })
        text.setSelectedRange(NSRange(location: 2, length: 3))
        text.insertText("xyz", replacementRange: text.selectedRange())
        text.setSelectedRange(NSRange(location: 0, length: 4))
        let undo = text.undoManager
        for isOn in [true, false] {
            session.setFocusMode(isOn)
            try await hosted.settle()
            XCTAssertTrue(hosted.views(NSTextView.self).contains { $0 === text })
            XCTAssertEqual(text.selectedRange(), NSRange(location: 0, length: 4))
            XCTAssertTrue(text.undoManager === undo)
            XCTAssertEqual(undo?.canUndo, true)
        }
    }

    func testTogglingKeepsThePDFViewAndSplitWeights() async throws {
        open("Paper.pdf")
        open("A.md")
        session.splitFocusedPane(withTabID: session.tabs[0].id)
        let hosted = Hosted(session: session, coordinator: coordinator)
        defer { hosted.close() }
        try await hosted.settle()
        let pdf = try XCTUnwrap(hosted.views(InteractivePDFView.self).first)
        let weights = session.tabs.map(\.splitWeight)
        session.setFocusMode(true)
        try await hosted.settle()
        XCTAssertTrue(hosted.views(InteractivePDFView.self).contains { $0 === pdf })
        XCTAssertEqual(session.tabs.map(\.splitWeight), weights)
    }

    func testOpeningTheStripNeverMovesTheDocument() async throws {
        open("A.md")
        session.setMarkdownViewMode(.edit, for: try XCTUnwrap(session.activeTab?.id))
        session.setFocusMode(true)
        let hosted = Hosted(session: session, coordinator: coordinator)
        defer { hosted.close() }
        try await hosted.settle()
        let text = try XCTUnwrap(hosted.views(NSTextView.self).first { $0.string.hasPrefix("# A") })
        let clip = try XCTUnwrap(text.enclosingScrollView?.contentView)
        clip.scroll(to: NSPoint(x: 0, y: 300))
        let origin = clip.bounds.origin
        let canvas = session.tabDragController.dropFrames?.canvasFrame
        let width = session.availableCanvasWidth
        openStrip(hosted)
        try await hosted.settle()
        XCTAssertTrue(session.showsFocusBar)
        XCTAssertEqual(session.tabDragController.dropFrames?.canvasFrame, canvas)
        XCTAssertEqual(session.availableCanvasWidth, width)
        XCTAssertEqual(clip.bounds.origin, origin)
    }

    func testANoteKeepsItsPlaceThroughAToggle() async throws {
        open("A.md")
        session.setMarkdownViewMode(.edit, for: try XCTUnwrap(session.activeTab?.id))
        let hosted = Hosted(session: session, coordinator: coordinator)
        defer { hosted.close() }
        try await hosted.settle()
        let text = try XCTUnwrap(hosted.views(NSTextView.self).first { $0.string.hasPrefix("# A") })
        let scroll = try XCTUnwrap(text.enclosingScrollView)
        XCTAssertEqual(scroll.contentInsets.top, AppGlassLayout.toolbarInset)
        // At its top, it ends exactly at its top.
        session.setFocusMode(true)
        try await hosted.settle()
        XCTAssertEqual(scroll.contentInsets.top, 0)
        XCTAssertEqual(scroll.contentView.bounds.minY, scroll.topOrigin.y, accuracy: 1)
        session.setFocusMode(false)
        try await hosted.settle()
        XCTAssertEqual(scroll.contentInsets.top, AppGlassLayout.toolbarInset)
        XCTAssertEqual(scroll.contentView.bounds.minY, scroll.topOrigin.y, accuracy: 1)
        // In the middle, it stays there.
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 1_000))
        session.setFocusMode(true)
        try await hosted.settle()
        XCTAssertEqual(scroll.contentView.bounds.minY, 1_000, accuracy: 2)
    }

    func testTogglingAgainHalfWayEndsInTheRightState() async throws {
        open("A.md")
        session.setMarkdownViewMode(.edit, for: try XCTUnwrap(session.activeTab?.id))
        let hosted = Hosted(session: session, coordinator: coordinator)
        defer { hosted.close() }
        try await hosted.settle()
        let text = try XCTUnwrap(hosted.views(NSTextView.self).first { $0.string.hasPrefix("# A") })
        session.setFocusMode(true)
        try await hosted.settle(100)
        session.setFocusMode(false)
        try await hosted.settle(900)
        XCTAssertEqual(text.enclosingScrollView?.contentInsets.top, AppGlassLayout.toolbarInset)
        XCTAssertEqual(session.leftSidebarOverlay, .hidden)
        XCTAssertFalse(hosted.window.hidesWindowButtons)
        XCTAssertEqual(hosted.window.standardWindowButton(.closeButton)?.isHidden, false)
        XCTAssertEqual(hosted.window.standardWindowButton(.closeButton)?.alphaValue, 1)
    }

    // MARK: - The top inset

    @Observable @MainActor final class InsetModel {
        var inset: CGFloat = 40
        var seen: [CGFloat] = []
    }

    private struct InsetProbe: View {
        @Environment(\.documentTopInset) private var inset
        let model: InsetModel
        var body: some View {
            Color.clear.onChange(of: inset, initial: true) { model.seen.append(inset) }
        }
    }

    private struct InsetStage: View {
        let model: InsetModel
        let animates: Bool
        var body: some View {
            FloatingBarsLayout(
                topInset: model.inset, restingInset: model.inset, animatesInset: animates, minimumBarsInset: 0
            ) {
                EmptyView()
            } document: {
                InsetProbe(model: model)
            }
            .animation(.easeInOut(duration: 0.22), value: model.inset)
        }
    }

    func testTheInsetGlidesForADocumentAndChangesOnceForAnEPUB() async throws {
        for animates in [true, false] {
            let model = InsetModel()
            let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 300, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: InsetStage(model: model, animates: animates))
            window.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(300))
            model.seen = []
            model.inset = 0
            try await Task.sleep(for: .milliseconds(600))
            XCTAssertEqual(model.seen.last, 0)
            if animates {
                XCTAssertTrue(model.seen.contains { $0 > 0 && $0 < 40 }, "\(model.seen)")
            } else {
                XCTAssertEqual(model.seen, [0])
            }
            window.contentView = nil
            window.close()
        }
    }

    // MARK: - Tab strip

    func testAHiddenStripTakesNoClicksAndAnOpenOneWorksAsUsual() async throws {
        for name in ["A.md", "B.md", "C.md"] { open(name) }
        let hosted = Hosted(session: session, coordinator: coordinator)
        defer { hosted.close() }
        try await hosted.settle()
        let controller = session.tabDragController
        // The floating strip sits where the docked one does with the sidebar hidden, so ask each time.
        func places() -> [CGRect] { controller.restingEntryFrames().map(\.frame) }
        XCTAssertEqual(places().count, 3)
        func press(_ index: Int, at rect: CGRect? = nil) -> Bool {
            let rect = rect ?? places()[index]
            let point = CGPoint(x: rect.midX, y: rect.midY)
            return controller.handleMouseDown(
                atTitleBarPoint: point, screenPoint: hosted.screenPoint(point), window: hosted.window, session: session
            )
        }

        session.setFocusMode(true)
        // Early, while the docked strip is still sliding away, once the floating one has mounted.
        try await hosted.settle(60)
        openStrip(hosted)
        try await hosted.settle()
        for index in 0..<3 {
            XCTAssertTrue(press(index), "open strip, tab \(index)")
            XCTAssertEqual(session.activeTab?.id, session.tabs[index].id)
            controller.handleMouseUp(session: session)
            try await hosted.settle(300)
        }

        // A reorder, held a little under the strip, is still a reorder.
        let first = session.tabs[0].id
        XCTAssertTrue(press(0))
        let low = CGPoint(x: places()[2].midX, y: controller.viewportFrameInTitleBar.maxY + 30)
        controller.handleMouseDragged(screenPoint: hosted.screenPoint(low), window: hosted.window, session: session)
        XCTAssertNil(controller.canvasDrop)
        session.focusBar.pointerMoved(to: CGPoint(x: 50_500, y: 100))
        try await hosted.settle(300)
        XCTAssertTrue(session.showsFocusBar, "stays open during a drag")
        controller.handleMouseUp(session: session)
        for _ in 0..<50 where session.showsFocusBar { try await hosted.settle(40) }
        XCTAssertFalse(session.showsFocusBar)
        XCTAssertEqual(session.tabs[2].id, first)

        let active = session.activeTab?.id
        XCTAssertFalse(press(1), "nothing to press where a hidden tab was")
        XCTAssertEqual(session.activeTab?.id, active)

        // Well into the document it offers a split.
        openStrip(hosted)
        try await hosted.settle()
        XCTAssertTrue(press(0))
        let deep = CGPoint(x: places()[1].midX, y: controller.viewportFrameInTitleBar.maxY + 250)
        controller.handleMouseDragged(screenPoint: hosted.screenPoint(deep), window: hosted.window, session: session)
        XCTAssertNotNil(controller.canvasDrop)
        XCTAssertTrue(controller.cancelDrag(session: session))

        session.setFocusMode(false)
        try await hosted.settle()
        for index in 0..<3 {
            XCTAssertTrue(press(index), "docked again, tab \(index)")
            controller.handleMouseUp(session: session)
            try await hosted.settle(300)
        }
    }
}
