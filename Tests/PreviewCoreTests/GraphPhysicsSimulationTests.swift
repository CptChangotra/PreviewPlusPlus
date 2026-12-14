import CoreGraphics
import Foundation
@testable import PreviewCore
import XCTest

final class GraphPhysicsSimulationTests: XCTestCase {
    func testNodeRadiusFollowsSqrtScaleClamped3To16() {
        let r0 = GraphLayoutEngine.nodeRadius(forDegree: 0)
        let r1 = GraphLayoutEngine.nodeRadius(forDegree: 1)
        let r9 = GraphLayoutEngine.nodeRadius(forDegree: 9)
        let r100 = GraphLayoutEngine.nodeRadius(forDegree: 100)

        XCTAssertGreaterThanOrEqual(r0, 3.0)
        XCTAssertLessThan(r0, r1)
        XCTAssertLessThan(r1, r9)
        XCTAssertEqual(r100, 16.0, accuracy: 0.001)
    }

    func testSimulationPreventsNodeOverlapsAndSettlesQuickly() {
        var nodes: [GraphNode] = []
        var edges: [GraphEdge] = []
        for i in 0..<40 {
            let angle = Double(i) * 0.4
            let deg = i == 0 ? 15 : (i <= 15 ? 2 : 1)
            nodes.append(GraphNode(
                id: "n\(i)",
                label: "Note \(i)",
                relativePath: "Note \(i).md",
                fileURL: nil,
                kind: .markdown,
                isUnresolved: false,
                degree: deg,
                position: CGPoint(x: cos(angle) * 4, y: sin(angle) * 4)
            ))
            if i > 0 && i <= 15 {
                edges.append(GraphEdge(sourceID: "n0", targetID: "n\(i)"))
            } else if i > 15 {
                edges.append(GraphEdge(sourceID: "n\(i - 1)", targetID: "n\(i)"))
            }
        }

        var sim = GraphPhysicsSimulation(nodes: nodes, edges: edges)
        sim.step(substeps: 220)
        XCTAssertTrue(sim.isSettled)

        for i in 0..<(sim.positions.count - 1) {
            for j in (i + 1)..<sim.positions.count {
                let d = hypot(sim.positions[i].x - sim.positions[j].x, sim.positions[i].y - sim.positions[j].y)
                let minAllowed = sim.collisionRadii[i] + sim.collisionRadii[j] - 0.5
                XCTAssertGreaterThanOrEqual(d, minAllowed, "Nodes \(i) and \(j) overlapped")
            }
        }
    }

    func testOrphansSpreadInOuterRingOutsideLinkedCluster() {
        var nodes: [GraphNode] = []
        var edges: [GraphEdge] = []

        for i in 0..<12 {
            nodes.append(GraphNode(
                id: "linked\(i)",
                label: "L\(i)",
                relativePath: "L\(i).md",
                fileURL: nil,
                kind: .markdown,
                isUnresolved: false,
                degree: 2,
                position: CGPoint(x: Double(i) * 5, y: Double(i % 3) * 5)
            ))
            edges.append(GraphEdge(sourceID: "linked\(i)", targetID: "linked\((i + 1) % 12)"))
        }
        for i in 0..<12 {
            let angle = (Double(i) / 12.0) * 2.0 * .pi
            nodes.append(GraphNode(
                id: "orphan\(i)",
                label: "O\(i)",
                relativePath: "O\(i).md",
                fileURL: nil,
                kind: .markdown,
                isUnresolved: false,
                degree: 0,
                position: CGPoint(x: cos(angle) * 180, y: sin(angle) * 180)
            ))
        }

        var sim = GraphPhysicsSimulation(nodes: nodes, edges: edges)
        sim.step(substeps: 200)

        let linkedRadii = (0..<12).map { hypot(sim.positions[$0].x, sim.positions[$0].y) }
        let orphanRadii = (12..<24).map { hypot(sim.positions[$0].x, sim.positions[$0].y) }
        let avgLinked = linkedRadii.reduce(0, +) / Double(linkedRadii.count)
        let avgOrphan = orphanRadii.reduce(0, +) / Double(orphanRadii.count)

        XCTAssertGreaterThan(avgOrphan, avgLinked + 35.0)
    }

    func testBarnesHut500NodesSettlesWithoutOverlapsAndStaysFast() {
        var nodes: [GraphNode] = []
        var edges: [GraphEdge] = []
        let count = 500
        let golden = 2.399963229728653

        for i in 0..<count {
            let deg = (i < 420) ? (i % 10 == 0 ? 6 : 2) : 0
            let r = 20.0 * sqrt(Double(i + 1))
            nodes.append(GraphNode(
                id: "n\(i)",
                label: "Node \(i)",
                relativePath: "Node \(i).md",
                fileURL: nil,
                kind: .markdown,
                isUnresolved: false,
                degree: deg,
                position: CGPoint(x: cos(Double(i) * golden) * r, y: sin(Double(i) * golden) * r)
            ))
        }
        for i in 0..<419 {
            edges.append(GraphEdge(sourceID: "n\(i)", targetID: "n\(i + 1)"))
            if i % 10 == 0 && i + 17 < 420 {
                edges.append(GraphEdge(sourceID: "n\(i)", targetID: "n\(i + 17)"))
            }
        }

        var sim = GraphPhysicsSimulation(nodes: nodes, edges: edges)
        let start = CFAbsoluteTimeGetCurrent()
        var steps = 0
        while !sim.isSettled && steps < 220 {
            sim.step(substeps: 1)
            steps += 1
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        let avgStepMs = elapsedMs / Double(max(1, steps))

        XCTAssertTrue(sim.isSettled)
        XCTAssertLessThan(avgStepMs, 30.0, "500-node Barnes-Hut step should remain fast")

        // Verify zero overlaps via spatial collision check
        var grid = GraphSpatialGrid(cellSize: 48.0)
        grid.rebuild(positions: sim.positions)
        for i in 0..<count {
            grid.enumerateCollisionNeighbors(for: i, at: sim.positions[i]) { j in
                let d = hypot(sim.positions[i].x - sim.positions[j].x, sim.positions[i].y - sim.positions[j].y)
                XCTAssertGreaterThanOrEqual(d, sim.collisionRadii[i] + sim.collisionRadii[j] - 0.5)
            }
        }
    }

    @MainActor
    func testCachedPositionsPreventReExplosionAndNewNodesSpawnNearNeighbor() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("Vault", isDirectory: true)
        let cache = dir.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let a = root.appendingPathComponent("A.md")
        let b = root.appendingPathComponent("B.md")
        try Data("[[B]]".utf8).write(to: a)
        try Data("# B".utf8).write(to: b)

        let index = WorkspaceLinkIndex(workspaceID: UUID(), rootURL: root, cacheDirectoryURL: cache)
        index.rebuildSynchronously()

        let ca = WorkspaceScopeGate.resolveCanonicalURL(a).path
        let cb = WorkspaceScopeGate.resolveCanonicalURL(b).path
        let savedA = PersistedNodePosition(x: 240, y: -120, isPinned: true)
        let saved: [String: PersistedNodePosition] = [
            ca: savedA,
            cb: PersistedNodePosition(x: 310, y: -120, isPinned: true),
        ]

        let settled = GraphLayoutEngine.buildSnapshot(index: index, filters: GraphFilterOptions(), localCenterURL: nil, savedPositions: saved)
        XCTAssertTrue(settled.isSettled)
        XCTAssertEqual(settled.nodes.first(where: { $0.id == ca })?.position, CGPoint(x: 240, y: -120))
        XCTAssertTrue(settled.nodes.allSatisfy { !$0.isPinned })

        // Add new node C linked to A with only A cached -> C spawns near A
        let c = root.appendingPathComponent("C.md")
        try Data("[[A]]".utf8).write(to: c)
        index.updateFile(at: c)
        let cc = WorkspaceScopeGate.resolveCanonicalURL(c).path
        let withNew = GraphLayoutEngine.buildSnapshot(index: index, filters: GraphFilterOptions(), localCenterURL: nil, savedPositions: [ca: savedA, cb: saved[cb]!])
        XCTAssertFalse(withNew.isSettled)
        let posC = try XCTUnwrap(withNew.nodes.first(where: { $0.id == cc })?.position)
        XCTAssertLessThan(hypot(posC.x - 240, posC.y + 120), 90.0)
    }

    func testDragWakesSimulationAndPullsConnectedNeighbor() {
        let nodes = [
            GraphNode(id: "a", label: "A", relativePath: "A.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 0, y: 0)),
            GraphNode(id: "b", label: "B", relativePath: "B.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 70, y: 0)),
        ]
        let edges = [GraphEdge(sourceID: "a", targetID: "b")]

        var sim = GraphPhysicsSimulation(nodes: nodes, edges: edges, initiallySettled: true)
        XCTAssertTrue(sim.isSettled)

        sim.beginDrag(index: 0, at: CGPoint(x: 0, y: 200))
        XCTAssertFalse(sim.isSettled)
        sim.step(substeps: 25)
        XCTAssertGreaterThan(sim.positions[1].y, 20.0)

        sim.endDrag()
        sim.step(substeps: 200)
        XCTAssertTrue(sim.isSettled)
    }

    func testSpatialGridHitTestingMatchesExactNode() {
        var positions: [CGPoint] = []
        var radii: [CGFloat] = []
        for i in 0..<500 {
            positions.append(CGPoint(x: Double(i % 25) * 45.0, y: Double(i / 25) * 45.0))
            radii.append(GraphLayoutEngine.nodeRadius(forDegree: i % 10))
        }
        var grid = GraphSpatialGrid(cellSize: 48.0)
        grid.rebuild(positions: positions)

        let targetIndex = 237
        let hit = grid.hitTest(worldPoint: CGPoint(x: positions[targetIndex].x + 2, y: positions[targetIndex].y - 1), positions: positions, radii: radii, zoom: 1.0)
        XCTAssertEqual(hit, targetIndex)
        let miss = grid.hitTest(worldPoint: CGPoint(x: -500, y: -500), positions: positions, radii: radii, zoom: 1.0)
        XCTAssertNil(miss)
    }

    func testSimulationSanitizesNonFinitePositionsWithoutCrashing() {
        let nodes = [
            GraphNode(id: "bad1", label: "Bad1", relativePath: "Bad1.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: Double.nan, y: Double.infinity)),
            GraphNode(id: "bad2", label: "Bad2", relativePath: "Bad2.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: -Double.infinity, y: Double.nan)),
        ]
        let edges = [GraphEdge(sourceID: "bad1", targetID: "bad2")]
        var sim = GraphPhysicsSimulation(nodes: nodes, edges: edges)
        sim.step(substeps: 30)
        for p in sim.positions {
            XCTAssertTrue(p.x.isFinite && p.y.isFinite)
        }
    }

    func testDragReleaseTransfersBounceMomentumAndSettles() {
        let nodes = [
            GraphNode(id: "a", label: "A", relativePath: "A.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 0, y: 0)),
            GraphNode(id: "b", label: "B", relativePath: "B.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 1, position: CGPoint(x: 70, y: 0)),
        ]
        let edges = [GraphEdge(sourceID: "a", targetID: "b")]

        var sim = GraphPhysicsSimulation(nodes: nodes, edges: edges, initiallySettled: true)
        sim.beginDrag(index: 0, at: CGPoint(x: 0, y: 0))
        sim.updateDrag(to: CGPoint(x: 0, y: 40))
        sim.updateDrag(to: CGPoint(x: 0, y: 90))
        sim.endDrag()

        // Released node carries throw velocity and settles cleanly.
        XCTAssertGreaterThan(sim.velocities[0].y, 1.0)
        sim.step(substeps: 220)
        XCTAssertTrue(sim.isSettled)
        XCTAssertGreaterThanOrEqual(
            hypot(sim.positions[0].x - sim.positions[1].x, sim.positions[0].y - sim.positions[1].y),
            sim.collisionRadii[0] + sim.collisionRadii[1] - 0.5
        )
    }

    func testGentleImpulseWakesCachedLayoutWithoutReExploding() {
        let nodes = [
            GraphNode(id: "a", label: "A", relativePath: "A.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 2, position: CGPoint(x: -36, y: 0)),
            GraphNode(id: "b", label: "B", relativePath: "B.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 2, position: CGPoint(x: 36, y: 0)),
            GraphNode(id: "c", label: "C", relativePath: "C.md", fileURL: nil, kind: .markdown, isUnresolved: false, degree: 2, position: CGPoint(x: 0, y: 62)),
        ]
        let edges = [
            GraphEdge(sourceID: "a", targetID: "b"),
            GraphEdge(sourceID: "b", targetID: "c"),
            GraphEdge(sourceID: "c", targetID: "a"),
        ]
        var sim = GraphPhysicsSimulation(nodes: nodes, edges: edges, initiallySettled: true)
        let original = sim.positions
        sim.applyGentleImpulse(strength: 6.5)
        XCTAssertFalse(sim.isSettled)

        sim.step(substeps: 220)
        XCTAssertTrue(sim.isSettled)
        let avgShift = zip(original, sim.positions).map { hypot($0.x - $1.x, $0.y - $1.y) }.reduce(0, +) / 3.0
        XCTAssertLessThan(avgShift, 30.0)
    }
}
