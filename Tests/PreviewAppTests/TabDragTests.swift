import AppKit
import PreviewCore
@testable import PreviewApp
import SwiftUI
import XCTest

final class TabDragTests: XCTestCase {
    @MainActor
    func testTabStripFitsTwoStandardTabsAtNarrowWindowWidthWithFolderPaneOpen() {
        let twoTabsWidth = 2 * TopTabBarView.standardTabWidth + TopTabBarView.tabSpacing
        XCTAssertGreaterThanOrEqual(
            TopTabBarView.tabSlotCapacity(availableWidth: 546, showLeftSidebarControls: false),
            twoTabsWidth
        )
        XCTAssertLessThan(
            TopTabBarView.tabSlotCapacity(availableWidth: 546, showLeftSidebarControls: true),
            twoTabsWidth
        )
        XCTAssertEqual(TopTabBarView.tabSlotCapacity(availableWidth: 300, showLeftSidebarControls: true), 0)
    }

    func testMidpointSwapLogicHasZeroOscillationAcrossEqualAndUnequalWidths() {
        let slots = TabStripDragMath.buildSlots(
            widths: [("a", 120), ("split", 260), ("c", 120)],
            spacing: 3
        )
        // Slot 0: [0, 120], Slot 1: [123, 383] (center 253), Slot 2: [386, 506] (center 446)
        XCTAssertNil(TabStripDragMath.nextSwapIndex(currentIndex: 0, visualMinX: 130, visualWidth: 120, slots: slots))
        XCTAssertEqual(TabStripDragMath.nextSwapIndex(currentIndex: 0, visualMinX: 134, visualWidth: 120, slots: slots), 1)

        // After swapping "a" past "split": slots become [("split", 260), ("a", 120), ("c", 120)]
        // Slot 0 ("split"): [0, 260] (center 130), Slot 1 ("a"): [263, 383]
        let swappedSlots = TabStripDragMath.buildSlots(
            widths: [("split", 260), ("a", 120), ("c", 120)],
            spacing: 3
        )
        // At visualMinX = 134, "a" does NOT bounce back left because 134 > 130!
        XCTAssertNil(TabStripDragMath.nextSwapIndex(currentIndex: 1, visualMinX: 134, visualWidth: 120, slots: swappedSlots))
        // Dragging back left past "split"'s center (130) swaps back to 0.
        XCTAssertEqual(TabStripDragMath.nextSwapIndex(currentIndex: 1, visualMinX: 129, visualWidth: 120, slots: swappedSlots), 0)
    }

    func testGapHitTestResolvesNearestTabEdgeAndExcludesFarEmptySpace() {
        let frames: [(id: String, frame: CGRect)] = [
            ("tab1", CGRect(x: 100, y: 8, width: 100, height: 34)),
            ("tab2", CGRect(x: 203, y: 8, width: 100, height: 34))
        ]
        XCTAssertEqual(TabStripDragMath.hitEntryID(at: CGPoint(x: 150, y: 20), entryFrames: frames, maxGap: 3), "tab1")
        XCTAssertEqual(TabStripDragMath.hitEntryID(at: CGPoint(x: 201, y: 20), entryFrames: frames, maxGap: 3), "tab1")
        XCTAssertEqual(TabStripDragMath.hitEntryID(at: CGPoint(x: 202.5, y: 20), entryFrames: frames, maxGap: 3), "tab2")
        // Above tabs (y = 4) is not a tab hit (allows window drag).
        XCTAssertNil(TabStripDragMath.hitEntryID(at: CGPoint(x: 201, y: 4), entryFrames: frames, maxGap: 3))
        // Far right empty space is not a tab hit.
        XCTAssertNil(TabStripDragMath.hitEntryID(at: CGPoint(x: 340, y: 20), entryFrames: frames, maxGap: 3))
    }

    @MainActor
    func testFastLiveReorderAcrossTwelveTabsAndCancelRestore() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-tabdrag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = try WorkspaceStore(databaseURL: folder.appendingPathComponent("ws.sqlite"))
        let coordinator = AppCoordinator(store: store)
        let ws = Workspace(name: "Study", rootPath: folder.path)
        let session = WorkspaceSessionController(workspace: ws, coordinator: coordinator)

        var tabIDs: [UUID] = []
        for idx in 0..<12 {
            let url = folder.appendingPathComponent("Note\(idx).md")
            try Data("# Note \(idx)".utf8).write(to: url)
            session.openFile(url, inNewTab: true)
            let id = try XCTUnwrap(session.tabs.last?.id)
            session.tabs[session.tabs.count - 1].zoomScale = Double(idx + 1)
            tabIDs.append(id)
        }
        let originalOrder = session.tabs.map(\.id)
        let snapshot = session.tabs

        // Simulate dragging index 0 all the way past index 11 via live non-persisted swaps.
        let movingID = originalOrder[0]
        for targetID in originalOrder.dropFirst() {
            session.reorderTab(movingID, relativeTo: targetID, after: true, persist: false)
        }
        XCTAssertEqual(session.tabs.last?.id, movingID)
        XCTAssertEqual(session.tabs.count, 12)
        // Content state (zoomScale / tab IDs) remains intact.
        XCTAssertEqual(session.tabs.last?.zoomScale, 1.0)

        // Simulate Esc cancel restoring exact snapshot order.
        session.restoreTabOrderSnapshot(snapshot, activeTabID: movingID, focusedPaneID: movingID)
        XCTAssertEqual(session.tabs.map(\.id), originalOrder)
        XCTAssertEqual(session.tabs.map(\.orderIndex), Array(0..<12))
    }

    @MainActor
    func testEveryTabCanStillBeDraggedAfterItsNeighborsMoved() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-tabdrag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(
            workspace: Workspace(name: "Study", rootPath: folder.path), coordinator: coordinator
        )
        for name in ["A", "B", "C"] {
            let url = folder.appendingPathComponent("\(name).md")
            try Data("# \(name)".utf8).write(to: url)
            session.openFile(url, inNewTab: true)
        }

        let host = NSHostingView(rootView: WorkspaceWindowView(session: session).environment(coordinator))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_400, height: 800), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }
        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            host.layoutSubtreeIfNeeded()
        }
        try await settle()

        let controller = session.tabDragController
        // Where the tabs rest does not change when their order does.
        let places = try session.tabs.map { try XCTUnwrap(controller.entryFramesInTitleBar["tab-\($0.id.uuidString)"]) }
        XCTAssertEqual(places.map(\.minX), places.map(\.minX).sorted())

        func screenPoint(_ point: CGPoint) -> NSPoint {
            window.convertPoint(toScreen: NSPoint(x: point.x, y: window.frame.height - point.y))
        }
        func drag(from source: Int, to target: Int) async throws {
            let pressed = session.tabs[source].id
            let start = CGPoint(x: places[source].midX, y: places[source].midY)
            let distance = places[target].minX - places[source].minX
            guard controller.handleMouseDown(
                atTitleBarPoint: start, screenPoint: screenPoint(start), window: window, session: session
            ) else {
                return XCTFail("The tab in place \(source) can't be picked up")
            }
            XCTAssertEqual(session.activeTab?.id, pressed)
            for step in 1...8 {
                let point = CGPoint(x: start.x + distance * CGFloat(step) / 8, y: start.y)
                controller.handleMouseDragged(screenPoint: screenPoint(point), window: window, session: session)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            // Rest before letting go, so the neighbors finish sliding aside.
            try await Task.sleep(for: .milliseconds(300))
            controller.handleMouseUp(session: session)
            try await settle()
            XCTAssertEqual(session.tabs[target].id, pressed)
        }

        for (source, target) in [(0, 1), (0, 2), (1, 0), (2, 1), (1, 2), (0, 1)] {
            try await drag(from: source, to: target)
            for (index, tab) in session.tabs.enumerated() {
                let frame = try XCTUnwrap(controller.entryFramesInTitleBar["tab-\(tab.id.uuidString)"])
                XCTAssertEqual(frame.minX, places[index].minX, accuracy: 0.5, "\(tab.title) after \(source) → \(target)")
                let close = try XCTUnwrap(controller.closeButtonFramesInTitleBar[tab.id])
                XCTAssertTrue(places[index].contains(close), "\(tab.title)'s close button after \(source) → \(target)")
            }
        }

        // Tabs inside a split slide aside in the same way.
        session.splitFocusedPane(withTabID: try XCTUnwrap(session.tabs.first { $0.id != session.activeTab?.id }).id)
        try await settle()
        let groupID = try XCTUnwrap(session.activeTab?.splitGroupID)
        let members = session.splitTabs(in: groupID)
        XCTAssertEqual(members.count, 2)
        let halves = try members.map { try XCTUnwrap(controller.subTabFramesInTitleBar[$0.id]) }
        for _ in 0..<2 {
            let pressed = session.splitTabs(in: groupID)[0].id
            let start = CGPoint(x: halves[0].minX + 20, y: halves[0].midY)
            XCTAssertTrue(controller.handleMouseDown(
                atTitleBarPoint: start, screenPoint: screenPoint(start), window: window, session: session
            ))
            XCTAssertEqual(session.activeTab?.id, pressed)
            let end = CGPoint(x: start.x + halves[1].minX - halves[0].minX, y: start.y)
            controller.handleMouseDragged(screenPoint: screenPoint(end), window: window, session: session)
            try await settle()
            controller.handleMouseUp(session: session)
            try await settle()
            let order = session.splitTabs(in: groupID).map(\.id)
            XCTAssertEqual(order.last, pressed)
            for (id, half) in zip(order, halves) {
                XCTAssertEqual(try XCTUnwrap(controller.subTabFramesInTitleBar[id]).minX, half.minX, accuracy: 0.5)
            }
        }
    }

    @MainActor
    func testAccessibilityMoveTabStepWorksForSingleTabsAndSplitGroups() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-tabstep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = try WorkspaceStore(databaseURL: folder.appendingPathComponent("ws.sqlite"))
        let coordinator = AppCoordinator(store: store)
        let ws = Workspace(name: "Study", rootPath: folder.path)
        let session = WorkspaceSessionController(workspace: ws, coordinator: coordinator)

        var ids: [UUID] = []
        for name in ["A", "B", "C", "D"] {
            let url = folder.appendingPathComponent("\(name).md")
            try Data("# \(name)".utf8).write(to: url)
            session.openFile(url, inNewTab: true)
            ids.append(try XCTUnwrap(session.tabs.last?.id))
        }
        let (a, b, c, d) = (ids[0], ids[1], ids[2], ids[3])

        XCTAssertFalse(session.canMoveTabStep(a, direction: -1))
        XCTAssertTrue(session.moveTabStep(a, direction: 1))
        XCTAssertEqual(session.tabs.map(\.id), [b, a, c, d])

        // Split [b, a] into one cluster and step `b` right inside the split.
        session.selectTab(b)
        session.splitFocusedPane(withTabID: a)
        XCTAssertTrue(session.moveTabStep(b, direction: 1))
        XCTAssertEqual(session.splitTabs(in: try XCTUnwrap(session.activeTab?.splitGroupID)).map(\.id), [a, b])

        // Stepping `b` right again at the edge of the split cluster moves the cluster past `c`.
        XCTAssertTrue(session.moveTabStep(b, direction: 1))
        XCTAssertEqual(session.tabs.map(\.id), [c, a, b, d])
    }
}
