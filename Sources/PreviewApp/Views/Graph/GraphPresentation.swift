import Foundation
import PreviewCore

/// The last frame the user saw. Keep transient motion out of the physics simulation
/// and saved coordinates, but use it for picking as well as drawing.
final class GraphPresentation {
    struct Edge {
        let index: Int
        let a: Int
        let b: Int
    }

    private(set) var edges: [Edge] = []
    private(set) var labels: [String] = []
    private(set) var matches: [Bool] = []
    private(set) var centers: [CGPoint] = []
    private(set) var radii: [CGFloat] = []
    private(set) var opacity: [Double] = []
    private var query = ""
    private var grid = GraphSpatialGrid(cellSize: 64)
    private var gridDirty = false

    func configure(_ snapshot: WorkspaceGraphSnapshot, indices: [String: Int]) {
        edges = snapshot.edges.enumerated().compactMap { index, edge in
            guard let a = indices[edge.sourceID], let b = indices[edge.targetID] else { return nil }
            return Edge(index: index, a: a, b: b)
        }
        labels = snapshot.nodes.map { node in
            node.label.count > 22 ? String(node.label.prefix(21)) + "…" : node.label
        }
        query = ""
        matches = Array(repeating: false, count: labels.count)
        centers.removeAll(keepingCapacity: true)
        radii.removeAll(keepingCapacity: true)
        opacity.removeAll(keepingCapacity: true)
        grid = GraphSpatialGrid(cellSize: 64)
    }

    func update(
        animator: GraphAnimatorState, nodes: [GraphNode], baseRadii: [CGFloat],
        query: String, size: CGSize, now: TimeInterval, draggedIndex: Int?, reduceMotion: Bool
    ) {
        if query != self.query {
            self.query = query
            matches = nodes.map {
                !query.isEmpty && ($0.label.lowercased().contains(query) || $0.relativePath.lowercased().contains(query))
            }
        }
        let count = min(nodes.count, animator.displayPositions.count)
        if centers.count != count {
            centers = Array(repeating: .zero, count: count)
            radii = Array(repeating: 0, count: count)
            opacity = Array(repeating: 1, count: count)
        }
        let zoom = animator.zoomScale
        let center = CGPoint(x: size.width / 2 + animator.panOffset.width, y: size.height / 2 + animator.panOffset.height)
        let radiusScale = max(0.55, min(1.85, zoom))
        let drift = reduceMotion || count > 1500 ? 0 : animator.driftWeight
        for i in 0..<count {
            let dragging = i == draggedIndex
            let bloom = animator.bloomTransform(animator.displayPositions[i], index: i, reduceMotion: reduceMotion || dragging)
            var position = bloom.point
            let rest = animator.nodeAmbientWeight[i]
            if !reduceMotion && !dragging {
                if drift > 0 {
                    let offset = animator.ambientOffset(for: i, at: now, zoom: zoom, weight: rest * drift, reduceMotion: false)
                    position.x += offset.x
                    position.y += offset.y
                }
                position.x += animator.cursorOffsets[i].x
                position.y += animator.cursorOffsets[i].y
            }
            centers[i] = CGPoint(x: center.x + position.x * zoom, y: center.y + position.y * zoom)

            var birth = 1.0
            if !reduceMotion, i < animator.nodeBirthTimes.count, animator.nodeBirthTimes[i] > 0 {
                let t = min(1, max(0, (now - animator.nodeBirthTimes[i]) / 0.25))
                birth = 1 - pow(1 - t, 3)
            }
            let radius = max(2.2, baseRadii[i] * radiusScale * (0.35 + 0.65 * birth) * bloom.scale)
            let lift = reduceMotion ? 0 : max(1 - rest, animator.proximity[i] * 0.48)
            radii[i] = radius + min(5, 2 + radius * 0.25) * lift
            opacity[i] = birth * bloom.alpha * animator.nodeFocusAlpha[i]
        }
        gridDirty = true
    }

    func hitTest(_ point: CGPoint) -> Int? {
        guard !centers.isEmpty else { return nil }
        // Build only on demand. A stationary pointer costs no index rebuilds.
        if gridDirty {
            grid.rebuild(positions: centers)
            gridDirty = false
        }
        return grid.hitTest(worldPoint: point, positions: centers, radii: radii, zoom: 1, extraHitPadding: 4)
    }
}

extension GraphAnimatorState {
    /// Screen-space forces keep the response consistent from fit-all to close-up.
    /// Taper repulsion before the hit area so a node never runs away from a slow approach.
    func advanceCursor(dt: Double, nodes: [GraphNode], hoveredIndex: Int?, draggedID: String?, reduceMotion: Bool) -> Bool {
        if cursorOffsets.count != nodes.count || (reduceMotion && cursorWorldPoint != nil) {
            resetCursorOffsets(count: nodes.count)
        }
        guard !reduceMotion else {
            updateCursor(worldPoint: nil)
            return false
        }
        let zoom = max(0.1, zoomScale)
        let cursor = cursorWorldPoint
        // Center the cleared space on the node so slight pointer motion doesn't shuffle the neighborhood.
        let focus: CGPoint? = hoveredIndex.flatMap { index in
            guard displayPositions.indices.contains(index) else { return nil }
            return CGPoint(x: displayPositions[index].x + cursorOffsets[index].x,
                           y: displayPositions[index].y + cursorOffsets[index].y)
        }
        let velocityBlend = 1 - exp(-dt * 26)
        var velocity = CGPoint.zero
        if let cursor, let previousCursorWorldPoint {
            velocity.x = (cursor.x - previousCursorWorldPoint.x) * zoom / dt
            velocity.y = (cursor.y - previousCursorWorldPoint.y) * zoom / dt
            let scale = min(1, 1200 / max(1, hypot(velocity.x, velocity.y)))
            velocity.x *= scale
            velocity.y *= scale
        }
        previousCursorWorldPoint = cursor
        cursorVelocity.x += (velocity.x - cursorVelocity.x) * velocityBlend
        cursorVelocity.y += (velocity.y - cursorVelocity.y) * velocityBlend
        let falloffRadius = 156.0
        let step = 1 - exp(-dt * 18)
        var active = false
        let steps = max(1, Int(ceil(dt * 90)))
        let h = dt / Double(steps)
        for i in nodes.indices {
            var target = CGPoint.zero
            var strength = 0.0
            if let cursor, i < displayPositions.count {
                let origin = focus ?? cursor
                let dx = (displayPositions[i].x - origin.x) * zoom
                let dy = (displayPositions[i].y - origin.y) * zoom
                let squared = dx * dx + dy * dy
                if squared < falloffRadius * falloffRadius && nodes[i].id != draggedID {
                    let distance = sqrt(squared)
                    let t = 1 - distance / falloffRadius
                    strength = t * t * (3 - 2 * t)
                    if i == hoveredIndex {
                        // Hold the acquired target in place even if it was moving on entry.
                        target = cursorOffsets[i]
                        cursorVelocities[i] = .zero
                    } else if distance > 0 {
                        let taper = min(1, max(0, (distance - 18) / 34))
                        let attraction = 0.10 * min(18, distance) * (1 - taper)
                        let spread = min(32, max(0, 62 - distance) * 0.72)
                        let push = hoveredIndex == nil ? 12 * taper - attraction : max(spread, 12 * taper)
                        let wake = hoveredIndex == nil ? 0.008 * taper : 0
                        target.x = (dx / distance * push + cursorVelocity.x * wake) * strength / zoom
                        target.y = (dy / distance * push + cursorVelocity.y * wake) * strength / zoom
                    }
                }
            }
            let difference = strength - proximity[i]
            if abs(difference) > 0.005 {
                proximity[i] += difference * step
                active = true
            } else {
                proximity[i] = strength
            }

            let offset = cursorOffsets[i]
            let v = cursorVelocities[i]
            let dx = target.x - offset.x
            let dy = target.y - offset.y
            if (abs(dx) + abs(dy)) * zoom < 0.025 && (abs(v.x) + abs(v.y)) * zoom < 0.4 {
                cursorOffsets[i] = target
                cursorVelocities[i] = .zero
                continue
            }
            // Semi-implicit spring, substepped for dropped frames.
            var p = offset
            var speed = v
            for _ in 0..<steps {
                speed.x += ((target.x - p.x) * 295 - speed.x * 23) * h
                speed.y += ((target.y - p.y) * 295 - speed.y * 23) * h
                p.x += speed.x * h
                p.y += speed.y * h
            }
            cursorOffsets[i] = p
            cursorVelocities[i] = speed
            active = true
        }
        return active
    }
}
