import AppKit
import PreviewCore
@testable import PreviewApp
import XCTest

final class WindowTitleTests: XCTestCase {
    @MainActor
    func testDockWindowTitleFollowsWindowContextAndActiveSplitPane() throws {
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Lab", rootPath: "/tmp/Lab")
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator)
        let tabID = UUID()
        session.tabs = [
            TabState(id: tabID, workspaceID: workspace.id, filePath: "/tmp/Notes.md", title: "Custom Title")
        ]
        session.uiState.activeTabID = tabID

        XCTAssertEqual(session.dockWindowTitle, "Lab - Notes.md")

        session.isTemporaryWindow = true
        XCTAssertEqual(session.dockWindowTitle, "Notes.md")

        session.activeGroup = WorkspaceGroup(name: "Reading")
        XCTAssertEqual(session.dockWindowTitle, "Reading - Notes.md")

        session.activeGroup = WorkspaceGroup(name: "Research", workspaceID: workspace.id)
        XCTAssertEqual(session.dockWindowTitle, "Lab - Notes.md")

        session.tabs[0].splitGroupID = UUID()
        XCTAssertEqual(session.dockWindowTitle, "Notes.md")
    }

    @MainActor
    func testTrafficLightsStayAlignedAfterTitleChange() throws {
        let window = WorkspaceWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "FirstDocument.pdf"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.layoutIfNeeded()

        let configurator = WindowChromeConfigurator(
            titleBarHeight: AppGlassLayout.headerHeight,
            titleBarOrigin: CGPoint(x: AppGlassLayout.windowPadding, y: AppGlassLayout.windowPadding)
        )
        let coordinator = configurator.makeCoordinator()
        coordinator.attach(to: window)

        let closeButton = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let miniaturizeButton = try XCTUnwrap(window.standardWindowButton(.miniaturizeButton))
        let zoomButton = try XCTUnwrap(window.standardWindowButton(.zoomButton))

        let expectedCloseOrigin = closeButton.frame.origin
        let expectedMiniaturizeOrigin = miniaturizeButton.frame.origin
        let expectedZoomOrigin = zoomButton.frame.origin

        window.title = "SecondDocument.pdf"
        window.layoutIfNeeded()
        XCTAssertEqual(closeButton.frame.origin, expectedCloseOrigin)
        XCTAssertEqual(miniaturizeButton.frame.origin, expectedMiniaturizeOrigin)
        XCTAssertEqual(zoomButton.frame.origin, expectedZoomOrigin)

        closeButton.setFrameOrigin(.zero)
        zoomButton.setFrameOrigin(NSPoint(x: 42, y: 0))
        window.layoutIfNeeded()
        XCTAssertEqual(closeButton.frame.origin, expectedCloseOrigin)
        XCTAssertEqual(miniaturizeButton.frame.origin, expectedMiniaturizeOrigin)
        XCTAssertEqual(zoomButton.frame.origin, expectedZoomOrigin)
    }

    @MainActor
    func testWindowChromeFlushesFrameOnWillCloseWithoutWaitingForDebounce() throws {
        var didFlushClose = false
        let window = WorkspaceWindow(
            contentRect: NSRect(x: 120, y: 140, width: 920, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false

        let configurator = WindowChromeConfigurator(
            titleBarHeight: AppGlassLayout.headerHeight,
            titleBarOrigin: CGPoint(x: AppGlassLayout.windowPadding, y: AppGlassLayout.windowPadding),
            onWindowWillClose: { _ in didFlushClose = true }
        )
        let coordinator = configurator.makeCoordinator()
        coordinator.attach(to: window)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        XCTAssertTrue(didFlushClose)
    }
}
