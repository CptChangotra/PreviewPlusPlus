import AppKit
import PreviewCore
import PreviewMarkdown
@testable import PreviewApp
import XCTest

/// macOS's window layouts, the title bar drag, and resizing the floating window.
final class WindowLayoutTests: XCTestCase {
    /// A window that isn't movable gets no Fill, Center or Move & Resize from macOS. It stays movable, and the
    /// title bar is closed to the system's own drag instead, so a dragged tab doesn't take the window along.
    @MainActor
    func testWindowIsMovableForSystemLayoutsButItsTitleBarDoesNotDragIt() throws {
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Lab", rootPath: NSTemporaryDirectory())
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        coordinator.presentWindow(for: workspace.id)
        let window = try XCTUnwrap(coordinator.window(forSession: coordinator.session(for: workspace.id)) as? WorkspaceWindow)
        defer { window.close() }

        XCTAssertTrue(window.isMovable)
        XCTAssertTrue(window.styleMask.contains(.resizable))

        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let titleBar = try XCTUnwrap(close.superview)
        let blocker = try XCTUnwrap(titleBar.subviews.first { !$0.mouseDownCanMoveWindow && $0.frame == titleBar.bounds })
        XCTAssertNil(blocker.hitTest(NSPoint(x: titleBar.bounds.midX, y: titleBar.bounds.midY)), "clicks pass through")
        let onClose = titleBar.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), from: close)
        XCTAssertIdentical(titleBar.hitTest(titleBar.convert(onClose, to: titleBar.superview)), close)

        blocker.removeFromSuperview()
        window.keepTitleBarFromDragging()
        XCTAssertIdentical(blocker.superview, titleBar)
        window.keepTitleBarFromDragging()
        XCTAssertEqual(titleBar.subviews.filter { $0 === blocker }.count, 1)
    }

    /// Movable, SwiftUI and AppKit start a drag of their own for a click on empty space near the top. Only a click
    /// on empty space in the tab strip drags the window.
    @MainActor
    func testOnlyEmptyTabStripSpaceDragsTheWindow() throws {
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Lab", rootPath: NSTemporaryDirectory())
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        coordinator.presentWindow(for: workspace.id)
        let session = coordinator.session(for: workspace.id)
        let window = try XCTUnwrap(coordinator.window(forSession: session) as? WorkspaceWindow)
        defer { window.close() }

        // Counts the drags that reach macOS, without starting one.
        let method = try XCTUnwrap(class_getInstanceMethod(NSWindow.self, #selector(NSWindow.performDrag(with:))))
        var drags = 0
        let count: @convention(block) (NSWindow, NSEvent) -> Void = { _, _ in drags += 1 }
        let original = method_setImplementation(method, imp_implementationWithBlock(count))
        defer { method_setImplementation(method, original) }

        session.titleBarRegionsBox.regionsByID = [
            UUID(): TitleBarHitRegion(kind: .bar, frame: CGRect(x: 0, y: 0, width: window.frame.width, height: 40))
        ]
        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: window.frame.width / 2, y: window.frame.height - 20),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 1
        ))

        window.performDrag(with: click)
        XCTAssertEqual(drags, 0, "a drag SwiftUI or AppKit starts is ignored")
        window.sendEvent(click)
        XCTAssertEqual(drags, 1)
    }

    /// Vim's ⌃F pages through a document, and Globe-Control-F is macOS's Fill.
    @MainActor
    func testVimLeavesGlobeShortcutsToTheSystem() throws {
        let saved = UserDefaults.standard.object(forKey: WorkspaceSessionController.vimKey)
        UserDefaults.standard.set(true, forKey: WorkspaceSessionController.vimKey)
        defer { UserDefaults.standard.set(saved, forKey: WorkspaceSessionController.vimKey) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent("Picture.png")
        try Data().write(to: image)
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(
            workspace: Workspace(name: "Lab", rootPath: folder.path), coordinator: coordinator, isTemporaryWindow: true
        )
        session.openFile(image, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let window = NSWindow()
        window.isReleasedWhenClosed = false

        func key(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "\u{6}", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3
            ))
        }
        XCTAssertNil(session.handleVimKey(try key(.control), in: window), "Vim pages with ⌃F")
        XCTAssertNotNil(session.handleVimKey(try key([.control, .function]), in: window))
    }

    @MainActor
    func testEverySideAndCornerOfThePictureWindowResizes() {
        typealias View = PictureInPictureResizeView
        let size = NSSize(width: 400, height: 300)
        let zones: [(NSPoint, View.Edges)] = [
            (NSPoint(x: 5, y: 150), .left), (NSPoint(x: 395, y: 150), .right),
            (NSPoint(x: 200, y: 5), .bottom), (NSPoint(x: 200, y: 295), .top),
            (NSPoint(x: 10, y: 10), [.left, .bottom]), (NSPoint(x: 390, y: 10), [.right, .bottom]),
            (NSPoint(x: 10, y: 290), [.left, .top]), (NSPoint(x: 390, y: 290), [.right, .top]),
            (NSPoint(x: 200, y: 150), []), (NSPoint(x: 12, y: 150), [])
        ]
        for (point, edges) in zones { XCTAssertEqual(View.edges(at: point, in: size), edges, "\(point)") }

        let start = NSRect(x: 100, y: 100, width: 400, height: 300)
        let minimum = NSSize(width: 200, height: 130)
        func resized(_ edges: View.Edges, _ width: CGFloat, _ height: CGFloat) -> NSRect {
            View.frame(from: start, dragging: edges, by: NSSize(width: width, height: height), minimum: minimum)
        }
        XCTAssertEqual(resized(.right, 50, 70), NSRect(x: 100, y: 100, width: 450, height: 300))
        XCTAssertEqual(resized(.left, -50, 70), NSRect(x: 50, y: 100, width: 450, height: 300))
        XCTAssertEqual(resized(.top, 70, 50), NSRect(x: 100, y: 100, width: 400, height: 350))
        XCTAssertEqual(resized(.bottom, 70, -50), NSRect(x: 100, y: 50, width: 400, height: 350))
        XCTAssertEqual(resized([.left, .bottom], -10, -20), NSRect(x: 90, y: 80, width: 410, height: 320))
        // At the smallest size the opposite edges stay put.
        XCTAssertEqual(resized([.left, .bottom], 900, 900), NSRect(x: 300, y: 270, width: 200, height: 130))
        XCTAssertEqual(resized([.right, .top], -900, -900), NSRect(x: 100, y: 100, width: 200, height: 130))
    }

    @MainActor
    func testResizeHandlesLeaveTheDocumentAndItsScrollBarAlone() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let document = NSScrollView(frame: content.bounds)
        document.scrollerStyle = .legacy
        document.hasVerticalScroller = true
        document.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 900))
        document.tile()
        let handles = PictureInPictureResizeView(frame: content.bounds)
        content.addSubview(document)
        content.addSubview(handles)

        XCTAssertIdentical(content.hitTest(NSPoint(x: 2, y: 150)), handles)
        XCTAssertNotIdentical(content.hitTest(NSPoint(x: 200, y: 150)), handles)
        XCTAssertTrue(content.hitTest(NSPoint(x: 397, y: 150)) is NSScroller)
    }

    /// The find bar starts with the words selected in the note, on the very place they were selected.
    @MainActor
    func testFindStartsWithTheSelectedTextWhereItWasSelected() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = "Alpha beta\nGamma beta (x+y)\nlast"
        let note = folder.appendingPathComponent("Note.md")
        try Data(text.utf8).write(to: note)
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(
            workspace: Workspace(name: "Lab", rootPath: folder.path), coordinator: coordinator, isTemporaryWindow: true
        )
        session.openFile(note, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let tab = try XCTUnwrap(session.activeTab)
        let view = NSTextView()
        view.string = text
        session.markdownController(for: tab.id).textView = view
        func select(_ words: String, last: Bool = false) {
            view.setSelectedRange((text as NSString).range(of: words, options: last ? .backwards : []))
        }

        select("beta", last: true)
        session.openFind()
        XCTAssertTrue(session.isFindPresented)
        XCTAssertEqual(session.findQuery, "beta")
        XCTAssertEqual(session.findMatchIndex, 1)

        select("beta")
        session.openFind()
        XCTAssertEqual(session.findMatchIndex, 0)

        // Nothing selected, or more than a line, keeps the last search.
        view.setSelectedRange(NSRange(location: 3, length: 0))
        session.openFind()
        XCTAssertEqual(session.findQuery, "beta")
        select("beta\nGamma")
        session.openFind()
        XCTAssertEqual(session.findQuery, "beta")

        // With regular expressions on, the selection is searched as written.
        session.findOptions.regularExpression = true
        select("(x+y)")
        session.openFind()
        XCTAssertEqual(session.findQuery, NSRegularExpression.escapedPattern(for: "(x+y)"))
        XCTAssertEqual(session.findMatchIndex, 0)

        // A pattern that already finds the selection is left as typed.
        session.findQuery = "Al.ha"
        select("Alpha")
        session.openFind()
        XCTAssertEqual(session.findQuery, "Al.ha")

        // Vim's `/` searches for what is typed next.
        select("last")
        session.openVimSearch(VimSearch(from: 0, forward: true))
        XCTAssertEqual(session.findQuery, "Al.ha")
    }
}
