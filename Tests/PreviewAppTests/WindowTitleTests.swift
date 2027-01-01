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

        // Each of these makes AppKit lay the buttons out again, sometimes one at a time.
        let disturbances: [(String, () -> Void)] = [
            ("edited", { window.isDocumentEdited = true }),
            ("saved", { window.isDocumentEdited = false }),
            ("represented file", { window.representedURL = URL(fileURLWithPath: "/tmp/Other.pdf") }),
            ("style mask", { window.styleMask.insert(.unifiedTitleAndToolbar) })
        ]
        for (name, disturb) in disturbances {
            disturb()
            XCTAssertEqual(closeButton.frame.origin, expectedCloseOrigin, name)
            XCTAssertEqual(miniaturizeButton.frame.origin, expectedMiniaturizeOrigin, name)
            XCTAssertEqual(zoomButton.frame.origin, expectedZoomOrigin, name)
        }
    }

    @MainActor
    func testEPUBTabTakesThePageColour() throws {
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Lab", rootPath: "/tmp/Lab")
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator)
        let book = TabState(workspaceID: workspace.id, filePath: "/tmp/Lab/Book.epub", title: "Book")
        let note = TabState(workspaceID: workspace.id, filePath: "/tmp/Lab/Note.md", title: "Note")
        XCTAssertNil(session.epubPalette(for: note, systemIsDark: true))
        XCTAssertNil(session.epubPalette(for: nil, systemIsDark: true))

        for theme in EPUBTheme.allCases {
            var appearance = session.epubAppearance(for: book.id)
            appearance.theme = theme
            session.setEPUBAppearance(appearance, for: book.id)
            for dark in [false, true] {
                let palette = try XCTUnwrap(session.epubPalette(for: book, systemIsDark: dark))
                XCTAssertEqual(palette, theme.palette(isSystemDark: dark))
                XCTAssertEqual(palette.colorScheme, palette.isDark ? .dark : .light)
            }
        }
        let color = try XCTUnwrap(NSColor(EPUBTheme.midnight.palette().background).usingColorSpace(.sRGB))
        XCTAssertEqual(color.redComponent, 0x0E / 255, accuracy: 0.002)
        XCTAssertEqual(color.blueComponent, 0x2B / 255, accuracy: 0.002)
        withExtendedLifetime(coordinator) {}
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

    @MainActor
    func testAPlainClickActivatesButTrafficLightsCommandClicksAndSheetsDoNot() throws {
        let window = WorkspaceWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.layoutIfNeeded()
        func click(at point: NSPoint, _ type: NSEvent.EventType = .leftMouseDown,
                   flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        let content = NSPoint(x: 300, y: 200)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let closeCentre = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil)

        XCTAssertTrue(window.activatesOnClick(try click(at: content)))
        XCTAssertFalse(window.activatesOnClick(try click(at: content, flags: .command)))
        XCTAssertFalse(window.activatesOnClick(try click(at: content, .rightMouseDown)))
        XCTAssertFalse(window.activatesOnClick(try click(at: closeCentre)))

        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                             styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        window.orderFront(nil)
        window.beginSheet(sheet)
        defer { window.endSheet(sheet) }
        XCTAssertFalse(window.activatesOnClick(try click(at: content)))
    }

    @MainActor
    func testHiddenWindowButtonsStayHiddenAndComeBackWhereTheyWere() async throws {
        let window = WorkspaceWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.layoutIfNeeded()
        let configurator = WindowChromeConfigurator(
            titleBarHeight: AppGlassLayout.headerHeight,
            titleBarOrigin: CGPoint(x: AppGlassLayout.windowPadding, y: AppGlassLayout.windowPadding)
        )
        let chrome = configurator.makeCoordinator()
        chrome.attach(to: window)
        window.layoutIfNeeded()
        let buttons = try [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .map { try XCTUnwrap(window.standardWindowButton($0)) }
        let origins = buttons.map(\.frame.origin)
        let centre = buttons[0].convert(NSPoint(x: buttons[0].bounds.midX, y: buttons[0].bounds.midY), to: nil)
        XCTAssertTrue(window.isPointInTrafficLights(centre))

        window.hidesWindowButtons = true
        try await Task.sleep(for: .milliseconds(400))
        window.title = "Other.pdf"
        window.isDocumentEdited = true
        window.representedURL = URL(fileURLWithPath: "/tmp/Other.pdf")
        window.layoutIfNeeded()
        XCTAssertTrue(buttons.allSatisfy(\.isHidden))
        XCTAssertFalse(window.isPointInTrafficLights(centre))

        // Back again before a second fade has finished.
        window.hidesWindowButtons = false
        window.hidesWindowButtons = true
        window.hidesWindowButtons = false
        try await Task.sleep(for: .milliseconds(400))
        window.layoutIfNeeded()
        XCTAssertTrue(buttons.allSatisfy { !$0.isHidden && $0.alphaValue == 1 })
        XCTAssertEqual(buttons.map(\.frame.origin), origins)
    }
}
