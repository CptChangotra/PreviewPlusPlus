@testable import PreviewApp
@testable import PreviewCore
import XCTest

@MainActor
final class WorkspaceGraphControllerTests: XCTestCase {
    func testSetVisibilityNoOpDoesNotBumpFrameRevision() {
        let controller = WorkspaceGraphController()
        let initialRevision = controller.frameRevision

        // Repeated identical visibility calls must be a strict no-op (prevents SwiftUI update loops).
        controller.setVisibility(viewVisible: true, occluded: false)
        controller.setVisibility(viewVisible: true, occluded: false)
        XCTAssertEqual(controller.frameRevision, initialRevision)

        // Pausing does not bump revision; unpausing bumps once.
        controller.setVisibility(viewVisible: true, occluded: true)
        XCTAssertTrue(controller.isPaused)
        XCTAssertEqual(controller.frameRevision, initialRevision)

        controller.setVisibility(viewVisible: true, occluded: false)
        XCTAssertFalse(controller.isPaused)
        XCTAssertEqual(controller.frameRevision, initialRevision + 1)
    }

    func testSetHoveredNodeSameIDDoesNotBumpRevisionOrResetHover() {
        let controller = WorkspaceGraphController()
        controller.setHoveredNode("n1", at: CGPoint(x: 10, y: 10), reduceMotion: true)
        let revAfterEnter = controller.frameRevision

        // Moving pointer inside the same node should not mutate @Observable state every pixel.
        controller.setHoveredNode("n1", at: CGPoint(x: 12, y: 12), reduceMotion: true)
        XCTAssertEqual(controller.frameRevision, revAfterEnter)
    }

    func testWorkerDragTokenPreventsStaleUpdateOrBeginFromReHoldingNode() async {
        let worker = GraphSimulationWorker()
        let nodes = [
            GraphNode(id: "a", label: "A", relativePath: "A.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: .zero),
            GraphNode(id: "b", label: "B", relativePath: "B.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 70, y: 0)),
        ]
        await worker.configure(GraphPhysicsSimulation(nodes: nodes, edges: [GraphEdge(sourceID: "a", targetID: "b")], initiallySettled: true))

        await worker.beginDrag(index: 0, at: CGPoint(x: 20, y: 20), token: 1)
        let held = await worker.currentDragIndex()
        XCTAssertEqual(held, 0)

        await worker.endDrag(token: 1)
        let afterEnd = await worker.currentDragIndex()
        XCTAssertNil(afterEnd)

        // Late/reordered calls with stale token 1 must not re-hold the node.
        await worker.updateDrag(to: CGPoint(x: 99, y: 99), token: 1)
        await worker.beginDrag(index: 0, at: CGPoint(x: 99, y: 99), token: 1)
        let afterStale = await worker.currentDragIndex()
        XCTAssertNil(afterStale)
    }

    func testClearSelectionDeselectsNodeAndWakesFadeAnimation() {
        let controller = WorkspaceGraphController()
        let initialRev = controller.frameRevision
        controller.clearSelection(reduceMotion: false)
        XCTAssertEqual(controller.frameRevision, initialRev)

        controller.selectedNodeID = "n1"
        controller.clearSelection(reduceMotion: false)
        XCTAssertNil(controller.selectedNodeID)
        XCTAssertTrue(controller.hasActiveVisualAnimations)
        XCTAssertGreaterThan(controller.frameRevision, initialRev)
    }

    func testCursorFieldDisplacesNearbyNodesKeepsHoveredSteadyAndSpringsBack() {
        let animator = GraphAnimatorState()
        let nodes = [
            GraphNode(id: "a", label: "A", relativePath: "A.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 40, y: 0)),
            GraphNode(id: "b", label: "B", relativePath: "B.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 0, y: 0)),
        ]
        animator.targetPositions = nodes.map(\.position)
        animator.displayPositions = nodes.map(\.position)
        animator.resetCursorOffsets(count: nodes.count)

        // Hover node B while placing cursor at x=10, y=0 (near A at x=40, y=0).
        animator.updateCursor(worldPoint: CGPoint(x: 10, y: 0))
        var now: TimeInterval = 100.0
        for _ in 0..<15 {
            now += 1.0 / 60.0
            animator.advance(
                to: now,
                canvasSize: CGSize(width: 800, height: 600),
                nodeCount: nodes.count,
                edgeCount: 0,
                hoveredID: "b",
                draggedID: nil,
                hoveredOrFocusedID: "b",
                focusNeighbors: nil,
                nodes: nodes,
                edges: [],
                reduceMotion: false
            )
        }

        // Nearby non-hovered node A is pushed slightly away (+x), hovered node B stays steady at zero.
        XCTAssertGreaterThan(animator.cursorOffsets[0].x, 1.0)
        XCTAssertEqual(animator.cursorOffsets[1].x, 0.0, accuracy: 0.001)
        XCTAssertEqual(animator.cursorOffsets[1].y, 0.0, accuracy: 0.001)

        // Move cursor away and let spring settle back toward zero.
        animator.updateCursor(worldPoint: nil)
        for _ in 0..<120 {
            now += 1.0 / 60.0
            animator.advance(
                to: now,
                canvasSize: CGSize(width: 800, height: 600),
                nodeCount: nodes.count,
                edgeCount: 0,
                hoveredID: nil,
                draggedID: nil,
                hoveredOrFocusedID: nil,
                focusNeighbors: nil,
                nodes: nodes,
                edges: [],
                reduceMotion: false
            )
        }

        XCTAssertEqual(animator.cursorOffsets[0].x, 0.0, accuracy: 0.1)
        XCTAssertEqual(animator.cursorOffsets[0].y, 0.0, accuracy: 0.1)
    }

    func testCursorFieldDisabledUnderReduceMotion() {
        let animator = GraphAnimatorState()
        let nodes = [
            GraphNode(id: "a", label: "A", relativePath: "A.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 40, y: 0)),
        ]
        animator.targetPositions = nodes.map(\.position)
        animator.displayPositions = nodes.map(\.position)
        animator.resetCursorOffsets(count: nodes.count)
        animator.updateCursor(worldPoint: CGPoint(x: 15, y: 0))

        animator.advance(
            to: 100.0 + 1.0 / 60.0,
            canvasSize: CGSize(width: 800, height: 600),
            nodeCount: nodes.count,
            edgeCount: 0,
            hoveredID: nil,
            draggedID: nil,
            hoveredOrFocusedID: nil,
            focusNeighbors: nil,
            nodes: nodes,
            edges: [],
            reduceMotion: true
        )

        XCTAssertEqual(animator.cursorOffsets[0], .zero)
    }

    func testTriggerOpeningWaveWakesSimulationFromSettledState() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("Vault", isDirectory: true)
        let cache = dir.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        try Data("[[B]]\n[[C]]".utf8).write(to: root.appendingPathComponent("A.md"))
        try Data("[[C]]".utf8).write(to: root.appendingPathComponent("B.md"))
        try Data("# C".utf8).write(to: root.appendingPathComponent("C.md"))

        let wsID = UUID()
        let index = WorkspaceLinkIndex(workspaceID: wsID, rootURL: root, cacheDirectoryURL: cache)
        index.rebuildSynchronously()

        let controller = WorkspaceGraphController()
        // Populate with cached/settled-style layout via reduceMotion rebuild, or directly run triggerOpeningWave after rebuild.
        controller.rebuild(
            index: index,
            workspaceID: wsID,
            filters: GraphFilterOptions(),
            localCenterURL: nil,
            reduceMotion: false,
            fitAfter: true
        )
        controller.stopSimulation()
        controller.isSettled = true
        let initialPositions = controller.animator.displayPositions
        XCTAssertEqual(initialPositions.count, 3)

        controller.triggerOpeningWave(reduceMotion: false)
        XCTAssertFalse(controller.isSettled)
        XCTAssertTrue(controller.needsAnimationFrames)
        let shifted = zip(initialPositions, controller.animator.displayPositions).contains { lhs, rhs in
            hypot(lhs.x - rhs.x, lhs.y - rhs.y) > 0.5
        }
        XCTAssertTrue(shifted)
        controller.stopSimulation()
    }

    func testLabelPlacerRelocatesAndNeverDropsLabelsInNormalGraphs() throws {
        // Place label 1 ("hadd vs hff") below node 1.
        let p1 = CGPoint(x: 100, y: 100)
        let size1 = CGSize(width: 64, height: 14)
        let first = try XCTUnwrap(
            GraphLabelPlacer.placeLabel(around: p1, radius: 6, textSize: size1, occupiedRects: [], allowOverlapFallback: true)
        )
        XCTAssertGreaterThan(first.anchor.y, p1.y)

        // Nearby node 2 ("h vs h*") whose below slot collides with node 1's label should relocate above cleanly.
        let p2 = CGPoint(x: 108, y: 104)
        let size2 = CGSize(width: 44, height: 14)
        let second = try XCTUnwrap(
            GraphLabelPlacer.placeLabel(around: p2, radius: 6, textSize: size2, occupiedRects: [first.rect], allowOverlapFallback: false)
        )
        XCTAssertLessThan(second.anchor.y, p2.y)
        XCTAssertFalse(second.rect.intersects(first.rect))

        // Even under complete congestion, allowOverlapFallback: true ensures no label is dropped.
        let wall = CGRect(x: 0, y: 0, width: 300, height: 300)
        let forced = GraphLabelPlacer.placeLabel(around: p2, radius: 6, textSize: size2, occupiedRects: [wall], allowOverlapFallback: true)
        XCTAssertNotNil(forced)
        let skipped = GraphLabelPlacer.placeLabel(around: p2, radius: 6, textSize: size2, occupiedRects: [wall], allowOverlapFallback: false)
        XCTAssertNil(skipped)
    }

    func testZoomLabelAlphaStaysVisibleForSmallGraphsWhenZoomedOut() {
        let animator = GraphAnimatorState()
        animator.zoomScale = 0.2
        animator.zoomLabelAlpha = 1.0
        let nodes = [
            GraphNode(id: "a", label: "hadd vs hff", relativePath: "hadd vs hff.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: .zero),
            GraphNode(id: "b", label: "h vs h*", relativePath: "h vs h*.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 40, y: 0)),
        ]
        animator.targetPositions = nodes.map(\.position)
        animator.displayPositions = nodes.map(\.position)

        animator.advance(
            to: 100.0,
            canvasSize: CGSize(width: 800, height: 600),
            nodeCount: nodes.count,
            edgeCount: 0,
            hoveredID: nil,
            draggedID: nil,
            hoveredOrFocusedID: nil,
            focusNeighbors: nil,
            nodes: nodes,
            edges: [],
            reduceMotion: false
        )

        XCTAssertEqual(animator.zoomLabelAlpha, 1.0, accuracy: 0.0001)
    }

    func testOpeningBloomStartsOnFirstRenderedFrameOvershootsAndSettlesExactly() {
        let animator = GraphAnimatorState()
        let nodes = [
            GraphNode(id: "a", label: "A", relativePath: "A.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: -100, y: 0)),
            GraphNode(id: "b", label: "B", relativePath: "B.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 100, y: 0)),
        ]
        animator.targetPositions = nodes.map(\.position)
        animator.displayPositions = nodes.map(\.position)
        animator.triggerOpeningBloom(positions: animator.displayPositions)

        XCTAssertTrue(animator.openingBloomPending)
        XCTAssertNil(animator.openingBloomStart)

        // Frame 1 stamps openingBloomStart on first actual draw and tucks nodes near centroid.
        animator.advance(
            to: 500.0,
            canvasSize: CGSize(width: 800, height: 600),
            nodeCount: nodes.count,
            edgeCount: 0,
            hoveredID: nil,
            draggedID: nil,
            hoveredOrFocusedID: nil,
            focusNeighbors: nil,
            nodes: nodes,
            edges: [],
            reduceMotion: false
        )
        XCTAssertEqual(animator.openingBloomStart, 500.0)
        let startResult = animator.bloomTransform(nodes[1].position, index: 1, reduceMotion: false)
        XCTAssertLessThan(startResult.point.x, 25.0)
        XCTAssertLessThan(startResult.alpha, 0.5)

        // Around 0.42s into the bloom, nodes overshoot smoothly past equilibrium before settling.
        animator.advance(
            to: 500.42,
            canvasSize: CGSize(width: 800, height: 600),
            nodeCount: nodes.count,
            edgeCount: 0,
            hoveredID: nil,
            draggedID: nil,
            hoveredOrFocusedID: nil,
            focusNeighbors: nil,
            nodes: nodes,
            edges: [],
            reduceMotion: false
        )
        let overshootResult = animator.bloomTransform(nodes[1].position, index: 1, reduceMotion: false)
        XCTAssertGreaterThan(overshootResult.point.x, 102.0)

        // Past duration (1.35s), bloom completes and returns exact coordinates.
        animator.advance(
            to: 501.40,
            canvasSize: CGSize(width: 800, height: 600),
            nodeCount: nodes.count,
            edgeCount: 0,
            hoveredID: nil,
            draggedID: nil,
            hoveredOrFocusedID: nil,
            focusNeighbors: nil,
            nodes: nodes,
            edges: [],
            reduceMotion: false
        )
        XCTAssertFalse(animator.openingBloomPending)
        let settled = animator.bloomTransform(nodes[1].position, index: 1, reduceMotion: false)
        XCTAssertEqual(settled.point.x, 100.0, accuracy: 0.0001)
        XCTAssertEqual(settled.point.y, 0.0, accuracy: 0.0001)
        XCTAssertEqual(settled.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(settled.scale, 1.0, accuracy: 0.0001)

        // Under Reduce Motion, pending bloom clears immediately.
        animator.triggerOpeningBloom(positions: animator.displayPositions)
        animator.advance(
            to: 600.0,
            canvasSize: CGSize(width: 800, height: 600),
            nodeCount: nodes.count,
            edgeCount: 0,
            hoveredID: nil,
            draggedID: nil,
            hoveredOrFocusedID: nil,
            focusNeighbors: nil,
            nodes: nodes,
            edges: [],
            reduceMotion: true
        )
        XCTAssertFalse(animator.openingBloomPending)
    }
}
