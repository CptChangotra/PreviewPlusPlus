import CoreGraphics
import Foundation
import PreviewCore
import SwiftUI

actor GraphSimulationWorker {
    private var sim: GraphPhysicsSimulation?
    private var activeDragToken: UInt64 = 0
    private var endedDragToken: UInt64 = 0

    func configure(_ simulation: GraphPhysicsSimulation) {
        self.sim = simulation
        self.activeDragToken = 0
        self.endedDragToken = 0
    }

    func configureSettled(nodes: [GraphNode], edges: [GraphEdge]) {
        configure(GraphPhysicsSimulation(nodes: nodes, edges: edges, initiallySettled: true))
    }

    func step(substeps: Int = 1) -> (positions: [CGPoint], isSettled: Bool) {
        // Mutate in place so the worker can reuse its private velocity and collision buffers.
        sim?.step(substeps: substeps)
        guard let current = sim else { return ([], true) }
        return (current.positions, current.isSettled)
    }

    func beginDrag(index: Int, at worldPoint: CGPoint, token: UInt64) {
        guard token > endedDragToken, sim != nil else { return }
        activeDragToken = token
        sim?.beginDrag(index: index, at: worldPoint)
    }

    func updateDrag(to worldPoint: CGPoint, token: UInt64) {
        guard token == activeDragToken, token > endedDragToken, sim != nil else { return }
        sim?.updateDrag(to: worldPoint)
    }

    func endDrag(token: UInt64) {
        endedDragToken = max(endedDragToken, token)
        guard activeDragToken <= endedDragToken else { return }
        activeDragToken = 0
        sim?.endDrag()
    }

    func currentDragIndex() -> Int? {
        sim?.dragIndex
    }

    func snapshotPositions() -> ([CGPoint], [Bool]) {
        guard let current = sim else { return ([], []) }
        return (current.positions, current.pinned)
    }
}

/// Non-observed per-frame animation store driven by TimelineView without mutating @Observable state in body.
final class GraphAnimatorState {
    struct FitAnimation {
        let startPan: CGSize
        let targetPan: CGSize
        let startZoom: CGFloat
        let targetZoom: CGFloat
        let startTime: TimeInterval
        let duration: TimeInterval
    }

    struct ExitingNode {
        let id: String
        let position: CGPoint
        let radius: CGFloat
        let isUnresolved: Bool
        let kind: DocumentKind
        let startTime: TimeInterval
    }

    var panOffset: CGSize = .zero
    var zoomScale: CGFloat = 1.0
    var panVelocity: CGSize = .zero
    var zoomVelocity: CGFloat = 0.0
    var zoomAnchor: CGPoint = .zero
    var fitAnimation: FitAnimation?

    /// Simulation target positions vs interpolated display positions (for 250 ms data-change easing).
    var targetPositions: [CGPoint] = []
    var displayPositions: [CGPoint] = []
    var positionEaseFrom: [CGPoint]?
    var positionEaseStart: TimeInterval = 0

    /// Per-node focus brightness (1.0 normal/highlighted, 0.15 dimmed), 150 ms ease.
    var nodeFocusAlpha: [Double] = []
    /// Per-node ambient oscillation weight (1.0 floating, 0.0 resting under cursor/drag), 150 ms ease.
    var nodeAmbientWeight: [Double] = []
    /// Per-edge hover highlight weight (0.0 default, 1.0 highlighted), 150 ms ease.
    var edgeHighlightBlend: [Double] = []
    /// Zoom-driven label opacity (1.0 at zoom >= 0.35, 0.0 below), 150 ms ease.
    var zoomLabelAlpha: Double = 1.0

    /// Birth timestamps for newly added nodes (250 ms fade + scale in).
    var nodeBirthTimes: [TimeInterval] = []
    /// Nodes removed in the last rebuild (250 ms fade + scale out).
    var exitingNodes: [ExitingNode] = []

    /// Elastic cursor-reaction spring field (non-observed; evaluated at 60 fps).
    var cursorWorldPoint: CGPoint?
    var previousCursorWorldPoint: CGPoint?
    var cursorVelocity: CGPoint = .zero
    var proximity: [Double] = []
    private(set) var driftWeight = 0.0
    private var lastHoverID: String?
    private var pulseStart: TimeInterval?
    private(set) var pulseProgress: Double?
    var cursorOffsets: [CGPoint] = []
    var cursorVelocities: [CGPoint] = []

    /// Frame-synchronized opening bloom animation (starts on first rendered Canvas frame).
    var openingBloomPending = false
    var openingBloomStart: TimeInterval?
    var openingBloomCentroid: CGPoint = .zero
    var openingBloomDuration: TimeInterval = 1.35
    var openingBloomElapsed: TimeInterval = 0

    var lastTickTime: TimeInterval = 0
    var hasActiveAnimations = false

    func resetCamera(pan: CGSize, zoom: CGFloat) {
        fitAnimation = nil
        panVelocity = .zero
        zoomVelocity = 0
        panOffset = pan
        zoomScale = zoom
    }

    func updateCursor(worldPoint: CGPoint?) {
        cursorWorldPoint = worldPoint
        if worldPoint == nil {
            previousCursorWorldPoint = nil
            cursorVelocity = .zero
        }
    }

    func resetCursorOffsets(count: Int) {
        proximity = Array(repeating: 0, count: count)
        cursorOffsets = Array(repeating: .zero, count: count)
        cursorVelocities = Array(repeating: .zero, count: count)
        previousCursorWorldPoint = nil
        cursorVelocity = .zero
    }

    func triggerOpeningBloom(positions: [CGPoint]) {
        if positions.isEmpty {
            openingBloomCentroid = .zero
        } else {
            var sumX = 0.0
            var sumY = 0.0
            for p in positions {
                sumX += Double(p.x)
                sumY += Double(p.y)
            }
            openingBloomCentroid = CGPoint(x: sumX / Double(positions.count), y: sumY / Double(positions.count))
        }
        openingBloomPending = true
        openingBloomStart = nil
        openingBloomElapsed = 0
        hasActiveAnimations = true
    }

    func advance(
        to now: TimeInterval,
        canvasSize: CGSize,
        nodeCount: Int,
        edgeCount: Int,
        hoveredID: String?,
        draggedID: String?,
        hoveredOrFocusedID: String?,
        focusNeighbors: Set<String>?,
        nodes: [GraphNode],
        edges: [GraphEdge],
        reduceMotion: Bool
    ) {
        let dt = lastTickTime > 0 ? min(0.05, max(0.001, now - lastTickTime)) : (1.0 / 60.0)
        lastTickTime = now
        var active = false

        // 1. Fit-to-view 300 ms ease-in-out
        if let fit = fitAnimation {
            let elapsed = now - fit.startTime
            let rawT = min(1.0, max(0.0, elapsed / max(0.001, fit.duration)))
            let eased = rawT < 0.5
                ? 4.0 * rawT * rawT * rawT
                : 1.0 - pow(-2.0 * rawT + 2.0, 3.0) / 2.0
            zoomScale = fit.startZoom + (fit.targetZoom - fit.startZoom) * eased
            panOffset = CGSize(
                width: fit.startPan.width + (fit.targetPan.width - fit.startPan.width) * eased,
                height: fit.startPan.height + (fit.targetPan.height - fit.startPan.height) * eased
            )
            if rawT >= 1.0 {
                fitAnimation = nil
            } else {
                active = true
            }
        }

        // 2. Pan & zoom inertia
        if !reduceMotion {
            if abs(panVelocity.width) > 4.0 || abs(panVelocity.height) > 4.0 {
                panOffset.width += panVelocity.width * dt
                panOffset.height += panVelocity.height * dt
                let decay = pow(0.045, dt)
                panVelocity.width *= decay
                panVelocity.height *= decay
                active = true
            } else {
                panVelocity = .zero
            }

            if abs(zoomVelocity) > 0.015 {
                let factor = exp(zoomVelocity * dt)
                applyZoom(factor: factor, around: zoomAnchor, canvasSize: canvasSize)
                zoomVelocity *= pow(0.03, dt)
                active = true
            } else {
                zoomVelocity = 0
            }
        } else {
            panVelocity = .zero
            zoomVelocity = 0
        }

        // 3. Data-change position easing (250 ms)
        if !reduceMotion, let fromPositions = positionEaseFrom, fromPositions.count == targetPositions.count {
            let rawT = min(1.0, max(0.0, (now - positionEaseStart) / 0.25))
            let eased = 1.0 - pow(1.0 - rawT, 3.0)
            if displayPositions.count != targetPositions.count {
                displayPositions = targetPositions
            }
            for i in targetPositions.indices {
                displayPositions[i] = CGPoint(
                    x: fromPositions[i].x + (targetPositions[i].x - fromPositions[i].x) * eased,
                    y: fromPositions[i].y + (targetPositions[i].y - fromPositions[i].y) * eased
                )
            }
            if rawT >= 1.0 {
                positionEaseFrom = nil
                displayPositions = targetPositions
            } else {
                active = true
            }
        } else {
            positionEaseFrom = nil
            displayPositions = targetPositions
        }

        // 4. Node birth & exit fades (250 ms)
        if !reduceMotion {
            for t in nodeBirthTimes where t > 0 && (now - t) < 0.25 {
                active = true
                break
            }
            exitingNodes.removeAll { (now - $0.startTime) >= 0.25 }
            if !exitingNodes.isEmpty { active = true }
        } else {
            nodeBirthTimes.removeAll(keepingCapacity: true)
            exitingNodes.removeAll()
        }

        // 5. Hover dimming, ambient rest damping, & edge brighten (150 ms ease both ways)
        if nodeFocusAlpha.count != nodeCount {
            nodeFocusAlpha = Array(repeating: 1.0, count: nodeCount)
        }
        if nodeAmbientWeight.count != nodeCount {
            nodeAmbientWeight = Array(repeating: 1.0, count: nodeCount)
        }
        if edgeHighlightBlend.count != edgeCount {
            edgeHighlightBlend = Array(repeating: 0.0, count: edgeCount)
        }

        var hoveredIndex: Int?
        let hoverStep = reduceMotion ? 1.0 : 1 - exp(-dt * 16)
        for i in 0..<nodeCount {
            let nodeID = nodes[i].id
            let target: Double
            if let focusNeighbors {
                target = nodeID == hoveredOrFocusedID || focusNeighbors.contains(nodeID) ? 1.0 : 0.15
            } else {
                target = 1.0
            }
            let diff = target - nodeFocusAlpha[i]
            if abs(diff) <= 0.004 || reduceMotion {
                nodeFocusAlpha[i] = target
            } else {
                nodeFocusAlpha[i] += diff * hoverStep
                active = true
            }

            let isHovered = nodeID == hoveredID
            if isHovered { hoveredIndex = i }
            let targetAmbient = (isHovered || nodeID == draggedID) ? 0.0 : 1.0
            let aDiff = targetAmbient - nodeAmbientWeight[i]
            if abs(aDiff) <= 0.005 || reduceMotion {
                nodeAmbientWeight[i] = targetAmbient
            } else {
                nodeAmbientWeight[i] += aDiff * hoverStep
                active = true
            }
        }

        for i in 0..<edgeCount {
            let e = edges[i]
            let isLit: Bool
            if let hoveredOrFocusedID {
                isLit = (e.sourceID == hoveredOrFocusedID || e.targetID == hoveredOrFocusedID)
            } else {
                isLit = false
            }
            let target = isLit ? 1.0 : 0.0
            let diff = target - edgeHighlightBlend[i]
            if abs(diff) <= 0.004 || reduceMotion {
                edgeHighlightBlend[i] = target
            } else {
                edgeHighlightBlend[i] += diff * hoverStep
                active = true
            }
        }

        // 6. Zoom label fade (150 ms)
        let targetZoomLabelAlpha = (nodeCount <= 150 || zoomScale >= 0.25) ? 1.0 : 0.0
        let zDiff = targetZoomLabelAlpha - zoomLabelAlpha
        if abs(zDiff) <= 0.005 || reduceMotion {
            zoomLabelAlpha = targetZoomLabelAlpha
        } else {
            zoomLabelAlpha += zDiff * hoverStep
            active = true
        }

        if advanceCursor(dt: dt, nodes: nodes, hoveredIndex: hoveredIndex, draggedID: draggedID, reduceMotion: reduceMotion) {
            active = true
        }

        // A single outward sweep makes the first-hop links easy to follow.
        if hoveredID != lastHoverID {
            pulseStart = hoveredID == nil ? nil : now
            lastHoverID = hoveredID
        }
        if reduceMotion || draggedID != nil { pulseStart = nil }
        pulseProgress = nil
        if let pulseStart {
            let progress = max(0, (now - pulseStart) / 0.48)
            if progress < 1 {
                pulseProgress = progress
                active = true
            } else {
                self.pulseStart = nil
            }
        }

        if reduceMotion {
            openingBloomPending = false
            openingBloomStart = nil
            openingBloomElapsed = 0
        } else if openingBloomPending {
            let start = openingBloomStart ?? now
            if openingBloomStart == nil {
                openingBloomStart = start
            }
            openingBloomElapsed = max(0.0, now - start)
            if openingBloomElapsed >= openingBloomDuration {
                openingBloomPending = false
                openingBloomStart = nil
            } else {
                active = true
            }
        }

        // Let the opening drift come to rest instead of redrawing idle graphs indefinitely.
        driftWeight = openingBloomPending ? sin(.pi * openingBloomElapsed / openingBloomDuration) : 0
        hasActiveAnimations = active
    }

    func bloomTransform(
        _ worldPoint: CGPoint,
        index: Int,
        reduceMotion: Bool
    ) -> (point: CGPoint, alpha: Double, scale: Double) {
        guard !reduceMotion, openingBloomPending else {
            return (worldPoint, 1.0, 1.0)
        }
        let stagger = Double(index % 9) * 0.02
        let localT = max(0.0, openingBloomElapsed - stagger)
        let duration = max(0.2, openingBloomDuration - stagger)
        let u = min(1.0, localT / duration)

        let envelope = exp(-4.8 * u) * (1.0 - u)
        let springProgress = 1.0 - envelope * (cos(9.5 * u) + 0.45 * sin(9.5 * u))
        let radialScale = 0.08 + 0.92 * springProgress
        let swirlAngle = 0.38 * envelope * cos(5.5 * u)

        let dx = Double(worldPoint.x - openingBloomCentroid.x)
        let dy = Double(worldPoint.y - openingBloomCentroid.y)
        let cosA = cos(swirlAngle)
        let sinA = sin(swirlAngle)
        let rx = (dx * cosA - dy * sinA) * radialScale
        let ry = (dx * sinA + dy * cosA) * radialScale

        let pt = CGPoint(x: Double(openingBloomCentroid.x) + rx, y: Double(openingBloomCentroid.y) + ry)
        let alpha = 0.15 + 0.85 * min(1.0, localT / 0.22)
        let scale = 0.35 + 0.65 * min(1.12, max(0.0, springProgress))
        return (pt, alpha, scale)
    }

    func applyZoom(factor: CGFloat, around screenPoint: CGPoint, canvasSize: CGSize) {
        let oldZoom = zoomScale
        let newZoom = min(8.0, max(0.1, oldZoom * factor))
        guard abs(newZoom - oldZoom) > 0.00001 else { return }
        let oldCenter = CGPoint(x: canvasSize.width * 0.5 + panOffset.width, y: canvasSize.height * 0.5 + panOffset.height)
        let worldPt = CGPoint(x: (screenPoint.x - oldCenter.x) / oldZoom, y: (screenPoint.y - oldCenter.y) / oldZoom)
        zoomScale = newZoom
        panOffset = CGSize(
            width: screenPoint.x - canvasSize.width * 0.5 - worldPt.x * newZoom,
            height: screenPoint.y - canvasSize.height * 0.5 - worldPt.y * newZoom
        )
    }

    func ambientOffset(for index: Int, at now: TimeInterval, zoom: CGFloat, weight: Double, reduceMotion: Bool) -> CGPoint {
        guard !reduceMotion, weight > 0.005 else { return .zero }
        let seed = Double(index &* 2_654_435_761 % 10_000) / 10_000.0
        let fx = 0.88 + seed * 0.44
        let fx2 = 1.52 + seed * 0.52
        let fy = 0.94 + (1.0 - seed) * 0.42
        let fy2 = 1.61 + (1.0 - seed) * 0.48
        let phaseX = Double(index) * 1.37
        let phaseY = Double(index) * 2.11 + 0.7
        let amp = 5 * weight / max(Double(zoom), 0.35)
        return CGPoint(
            x: (sin(now * fx + phaseX) + cos(now * fx2 + phaseX * 0.7) * 0.45) * amp,
            y: (cos(now * fy + phaseY) + sin(now * fy2 + phaseY * 0.6) * 0.45) * amp
        )
    }
}

@MainActor
@Observable
final class WorkspaceGraphController {
    var snapshot = WorkspaceGraphSnapshot()
    var hoveredNodeID: String?
    var selectedNodeID: String?
    var draggingNodeID: String?
    var isPanning = false
    var isSettled = true
    var canvasSize: CGSize = CGSize(width: 800, height: 600)
    var frameRevision: UInt64 = 0

    var isViewVisible = true
    var isWindowOccluded = false
    var hasActiveVisualAnimations = false
    var reduceMotionEnabled = false

    @ObservationIgnored let animator = GraphAnimatorState()
    @ObservationIgnored var adjacency: [String: Set<String>] = [:]
    @ObservationIgnored var nodeIndexByID: [String: Int] = [:]
    @ObservationIgnored var radii: [CGFloat] = []
    @ObservationIgnored var topDegreeIDs: Set<String> = []
    @ObservationIgnored let presentation = GraphPresentation()

    @ObservationIgnored private let worker = GraphSimulationWorker()
    @ObservationIgnored private var simulationTask: Task<Void, Never>?
    @ObservationIgnored private var workspaceID: UUID?
    @ObservationIgnored private var userAdjustedCamera = false
    @ObservationIgnored private var needsInitialFit = true
    @ObservationIgnored private var pendingIdleSync = false
    @ObservationIgnored private var dragToken: UInt64 = 0

    var isPaused: Bool {
        !isViewVisible || isWindowOccluded
    }

    var needsAnimationFrames: Bool {
        guard !isPaused else { return false }
        return !isSettled || draggingNodeID != nil || hasActiveVisualAnimations || animator.hasActiveAnimations
    }

    func setReduceMotion(_ reduceMotion: Bool) {
        guard reduceMotionEnabled != reduceMotion else { return }
        reduceMotionEnabled = reduceMotion
        if reduceMotion {
            animator.updateCursor(worldPoint: nil)
            animator.resetCursorOffsets(count: snapshot.nodes.count)
            if let fit = animator.fitAnimation {
                animator.resetCamera(pan: fit.targetPan, zoom: fit.targetZoom)
            }
        }
        frameRevision &+= 1
    }

    var focusedID: String? {
        hoveredNodeID ?? selectedNodeID
    }

    var currentZoom: CGFloat {
        animator.zoomScale
    }

    func stopSimulation() {
        simulationTask?.cancel()
        simulationTask = nil
    }

    func setVisibility(viewVisible: Bool? = nil, occluded: Bool? = nil) {
        let nextVisible = viewVisible ?? isViewVisible
        let nextOccluded = occluded ?? isWindowOccluded
        guard nextVisible != isViewVisible || nextOccluded != isWindowOccluded else { return }
        let wasPaused = isPaused
        isViewVisible = nextVisible
        isWindowOccluded = nextOccluded
        if isPaused {
            hoveredNodeID = nil
            animator.updateCursor(worldPoint: nil)
            animator.resetCursorOffsets(count: snapshot.nodes.count)
        }
        if wasPaused && !isPaused {
            if !isSettled && simulationTask == nil {
                resumeSimulationIfNeeded()
            }
            frameRevision &+= 1
        }
    }

    func syncIdleStateIfNeeded() {
        guard !pendingIdleSync else { return }
        if !animator.hasActiveAnimations && hasActiveVisualAnimations {
            pendingIdleSync = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingIdleSync = false
                if !self.animator.hasActiveAnimations {
                    self.hasActiveVisualAnimations = false
                }
            }
        }
    }

    func wakeVisualAnimations() {
        hasActiveVisualAnimations = true
        animator.hasActiveAnimations = true
        frameRevision &+= 1
    }

    func rebuild(
        index: WorkspaceLinkIndex?,
        pods: [WorkspacePod] = [],
        workspaceID: UUID,
        filters: GraphFilterOptions,
        localCenterURL: URL?,
        reduceMotion: Bool,
        fitAfter: Bool
    ) {
        stopSimulation()
        setReduceMotion(reduceMotion)
        hoveredNodeID = nil
        animator.updateCursor(worldPoint: nil)
        if self.workspaceID != workspaceID {
            self.workspaceID = workspaceID
            self.userAdjustedCamera = false
            self.needsInitialFit = true
        }

        let now = Date.timeIntervalSinceReferenceDate
        let oldPositionsByID: [String: CGPoint] = {
            var dict: [String: CGPoint] = [:]
            for (idx, node) in snapshot.nodes.enumerated() where idx < animator.displayPositions.count {
                dict[node.id] = animator.displayPositions[idx]
            }
            return dict
        }()
        let hadPreviousNodes = !snapshot.nodes.isEmpty
        let oldNodes = snapshot.nodes

        guard let index else {
            snapshot = WorkspaceGraphSnapshot()
            adjacency = [:]
            nodeIndexByID = [:]
            radii = []
            topDegreeIDs = []
            animator.targetPositions = []
            animator.displayPositions = []
            animator.exitingNodes = []
            animator.resetCursorOffsets(count: 0)
            presentation.configure(snapshot, indices: [:])
            selectedNodeID = nil
            isSettled = true
            frameRevision &+= 1
            return
        }

        let saved = GraphLayoutEngine.loadSavedPositions(for: workspaceID)
        let built = GraphLayoutEngine.buildSnapshot(
            index: index,
            pods: pods,
            filters: filters,
            localCenterURL: localCenterURL,
            savedPositions: saved
        )

        var newAdjacency: [String: Set<String>] = [:]
        for edge in built.edges {
            newAdjacency[edge.sourceID, default: []].insert(edge.targetID)
            newAdjacency[edge.targetID, default: []].insert(edge.sourceID)
        }
        adjacency = newAdjacency
        snapshot = built
        nodeIndexByID = Dictionary(uniqueKeysWithValues: built.nodes.enumerated().map { ($0.element.id, $0.offset) })
        presentation.configure(built, indices: nodeIndexByID)
        if let selectedNodeID, nodeIndexByID[selectedNodeID] == nil { self.selectedNodeID = nil }
        radii = built.nodes.map { GraphLayoutEngine.nodeRadius(forDegree: $0.degree) }

        // Top 10% highest-degree nodes get persistent labels.
        let linked = built.nodes.filter { $0.degree > 0 }.sorted { $0.degree > $1.degree }
        if linked.isEmpty {
            topDegreeIDs = []
        } else {
            let topCount = max(1, Int(ceil(Double(built.nodes.count) * 0.10)))
            topDegreeIDs = Set(linked.prefix(topCount).map(\.id))
        }

        let newTargets = built.nodes.map(\.position)
        animator.targetPositions = newTargets
        if hadPreviousNodes && !reduceMotion {
            let newIDs = Set(built.nodes.map(\.id))
            var exiting: [GraphAnimatorState.ExitingNode] = []
            for oldNode in oldNodes where !newIDs.contains(oldNode.id) {
                let pos = oldPositionsByID[oldNode.id] ?? oldNode.position
                exiting.append(.init(
                    id: oldNode.id,
                    position: pos,
                    radius: GraphLayoutEngine.nodeRadius(forDegree: oldNode.degree),
                    isUnresolved: oldNode.isUnresolved,
                    kind: oldNode.kind,
                    startTime: now
                ))
            }
            animator.exitingNodes = exiting
            animator.positionEaseFrom = built.nodes.map { oldPositionsByID[$0.id] ?? $0.position }
            animator.positionEaseStart = now
            animator.nodeBirthTimes = built.nodes.map { oldPositionsByID[$0.id] == nil ? now : 0 }
            if !exiting.isEmpty || built.nodes.contains(where: { oldPositionsByID[$0.id] == nil }) || animator.positionEaseFrom != newTargets {
                wakeVisualAnimations()
            }
        } else {
            animator.exitingNodes = []
            animator.positionEaseFrom = nil
            animator.displayPositions = newTargets
            animator.nodeBirthTimes = Array(repeating: 0, count: built.nodes.count)
        }

        animator.nodeFocusAlpha = Array(repeating: 1.0, count: built.nodes.count)
        animator.nodeAmbientWeight = Array(repeating: 1.0, count: built.nodes.count)
        animator.edgeHighlightBlend = Array(repeating: 0.0, count: built.edges.count)
        animator.resetCursorOffsets(count: built.nodes.count)

        let shouldBloom = !reduceMotion && !built.nodes.isEmpty && (!hadPreviousNodes || fitAfter || needsInitialFit)

        if built.isSettled || built.nodes.count <= 1 {
            if (fitAfter || needsInitialFit) && !userAdjustedCamera {
                needsInitialFit = false
                fitGraphToCanvas(animated: false, reduceMotion: reduceMotion)
            }
            if shouldBloom {
                animator.triggerOpeningBloom(positions: newTargets)
                wakeVisualAnimations()
            }
            if !reduceMotion && built.nodes.count > 1 {
                var sim = GraphPhysicsSimulation(
                    nodes: built.nodes,
                    edges: built.edges,
                    velocityDecay: 0.89,
                    alphaDecay: 0.022,
                    initiallySettled: true
                )
                sim.applyGentleImpulse(strength: 5.5)
                animator.positionEaseFrom = nil
                animator.targetPositions = sim.positions
                animator.displayPositions = sim.positions
                isSettled = false
                wakeVisualAnimations()
                let bounceSim = sim
                simulationTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.worker.configure(bounceSim)
                    await self.runSimulationLoop(workspaceID: workspaceID, autoFitOnSettle: false, interactiveBounce: true)
                }
            } else {
                isSettled = true
                Task { await worker.configureSettled(nodes: built.nodes, edges: built.edges) }
            }
            frameRevision &+= 1
            return
        }

        isSettled = false
        if reduceMotion {
            let nodesInput = built.nodes
            let edgesInput = built.edges
            simulationTask = Task { @MainActor [weak self] in
                let result = await Task.detached(priority: .utility) {
                    GraphLayoutEngine.simulate(nodes: nodesInput, edges: edgesInput, maxIterations: 220)
                }.value
                guard let self, !Task.isCancelled else { return }
                self.snapshot.nodes = result.nodes
                self.snapshot.isSettled = true
                let finalPositions = result.nodes.map(\.position)
                self.animator.targetPositions = finalPositions
                self.animator.displayPositions = finalPositions
                self.animator.positionEaseFrom = nil
                await self.worker.configureSettled(nodes: result.nodes, edges: edgesInput)
                guard !Task.isCancelled else { return }
                self.simulationTask = nil
                self.isSettled = true
                GraphLayoutEngine.savePositions(result.nodes, for: workspaceID)
                if (fitAfter || self.needsInitialFit) && !self.userAdjustedCamera {
                    self.needsInitialFit = false
                    self.fitGraphToCanvas(animated: false, reduceMotion: true)
                }
                self.frameRevision &+= 1
            }
            return
        }

        if (fitAfter || needsInitialFit) && !userAdjustedCamera {
            fitGraphToCanvas(animated: false, reduceMotion: reduceMotion)
        }
        if shouldBloom {
            animator.triggerOpeningBloom(positions: newTargets)
        }
        let useLivelyDecay = built.nodes.count <= 300
        let sim = GraphPhysicsSimulation(
            nodes: built.nodes,
            edges: built.edges,
            velocityDecay: useLivelyDecay ? 0.88 : 0.85,
            alphaDecay: useLivelyDecay ? 0.024 : 0.036,
            initiallySettled: false
        )
        let shouldFitOnSettle = (fitAfter || needsInitialFit)
        needsInitialFit = false
        wakeVisualAnimations()
        simulationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.worker.configure(sim)
            await self.runSimulationLoop(workspaceID: workspaceID, autoFitOnSettle: shouldFitOnSettle, interactiveBounce: useLivelyDecay)
        }
    }

    func triggerOpeningWave(reduceMotion: Bool) {
        guard !reduceMotion,
              !snapshot.nodes.isEmpty,
              draggingNodeID == nil else { return }
        stopSimulation()

        let currentPositions = animator.displayPositions.isEmpty ? snapshot.nodes.map(\.position) : animator.displayPositions
        animator.triggerOpeningBloom(positions: currentPositions)
        wakeVisualAnimations()

        guard snapshot.nodes.count > 1, let wsID = workspaceID else { return }
        var nodes = snapshot.nodes
        for i in nodes.indices where i < animator.displayPositions.count {
            nodes[i].position = animator.displayPositions[i]
            nodes[i].isPinned = false
        }
        var sim = GraphPhysicsSimulation(
            nodes: nodes,
            edges: snapshot.edges,
            velocityDecay: 0.89,
            alphaDecay: 0.022,
            initiallySettled: true
        )
        sim.applyGentleImpulse(strength: 5.5)
        animator.positionEaseFrom = nil
        animator.targetPositions = sim.positions
        animator.displayPositions = sim.positions
        isSettled = false
        wakeVisualAnimations()

        let bounceSim = sim
        simulationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.worker.configure(bounceSim)
            await self.runSimulationLoop(workspaceID: wsID, autoFitOnSettle: false, interactiveBounce: true)
        }
    }

    func updateCursorPosition(_ screenPoint: CGPoint?, reduceMotion: Bool) {
        let world = reduceMotion ? nil : screenPoint.map(screenToWorld)
        guard animator.cursorWorldPoint != world else { return }
        animator.updateCursor(worldPoint: world)
        if !animator.hasActiveAnimations && !isPaused { wakeVisualAnimations() }
    }

    private func clearPointer() {
        setHoveredNode(nil, at: nil, reduceMotion: reduceMotionEnabled)
    }

    private func resumeSimulationIfNeeded() {
        guard let wsID = workspaceID, !isSettled, simulationTask == nil else { return }
        simulationTask = Task { @MainActor [weak self] in
            await self?.runSimulationLoop(workspaceID: wsID, autoFitOnSettle: false, interactiveBounce: true)
        }
    }

    private func runSimulationLoop(workspaceID: UUID, autoFitOnSettle: Bool, interactiveBounce: Bool = false) async {
        let substeps = interactiveBounce ? 1 : (snapshot.nodes.count > 900 ? 1 : 2)
        while !Task.isCancelled {
            if isPaused {
                simulationTask = nil
                return
            }
            let stepResult = await worker.step(substeps: substeps)
            guard !Task.isCancelled else { return }
            if stepResult.positions.count == snapshot.nodes.count {
                animator.targetPositions = stepResult.positions
                if animator.positionEaseFrom == nil {
                    animator.displayPositions = stepResult.positions
                }
            }
            if stepResult.isSettled && draggingNodeID == nil {
                isSettled = true
                snapshot.isSettled = true
                for i in snapshot.nodes.indices where i < stepResult.positions.count {
                    snapshot.nodes[i].position = stepResult.positions[i]
                }
                let (_, pinned) = await worker.snapshotPositions()
                GraphLayoutEngine.savePositions(
                    ids: snapshot.nodes.map(\.id),
                    positions: stepResult.positions,
                    pinned: pinned,
                    for: workspaceID
                )
                if autoFitOnSettle && !userAdjustedCamera {
                    fitGraphToCanvas(animated: true, reduceMotion: false)
                }
                frameRevision &+= 1
                simulationTask = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    // MARK: - Interaction

    func clearSelection(reduceMotion: Bool) {
        guard selectedNodeID != nil else { return }
        selectedNodeID = nil
        if !reduceMotion {
            wakeVisualAnimations()
        } else {
            frameRevision &+= 1
        }
    }

    func setHoveredNode(_ id: String?, at screenPoint: CGPoint?, reduceMotion: Bool) {
        guard hoveredNodeID != id else {
            updateCursorPosition(screenPoint, reduceMotion: reduceMotion)
            return
        }
        hoveredNodeID = id
        animator.updateCursor(worldPoint: reduceMotion ? nil : screenPoint.map(screenToWorld))
        if reduceMotion { frameRevision &+= 1 } else { wakeVisualAnimations() }
    }

    func hitTestNode(at screenPoint: CGPoint) -> GraphNode? {
        guard let idx = presentation.hitTest(screenPoint), snapshot.nodes.indices.contains(idx) else { return nil }
        return snapshot.nodes[idx]
    }

    func beginNodeDrag(id: String, at screenPoint: CGPoint, reduceMotion: Bool) {
        guard let idx = nodeIndexByID[id] else { return }
        animator.fitAnimation = nil
        animator.panVelocity = .zero
        animator.zoomVelocity = 0
        dragToken &+= 1
        let token = dragToken
        draggingNodeID = id
        selectedNodeID = id
        if animator.cursorOffsets.indices.contains(idx) {
            animator.cursorOffsets[idx] = .zero
            animator.cursorVelocities[idx] = .zero
        }
        animator.positionEaseFrom = nil
        let world = screenToWorld(screenPoint)
        if idx < animator.targetPositions.count {
            animator.targetPositions[idx] = world
        }
        if idx < animator.displayPositions.count {
            animator.displayPositions[idx] = world
        }
        if !reduceMotion { isSettled = false }
        frameRevision &+= 1

        if reduceMotion {
            Task { await worker.beginDrag(index: idx, at: world, token: token) }
            return
        }
        if simulationTask == nil, let wsID = workspaceID {
            simulationTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.worker.beginDrag(index: idx, at: world, token: token)
                await self.runSimulationLoop(workspaceID: wsID, autoFitOnSettle: false, interactiveBounce: true)
            }
        } else {
            Task { await worker.beginDrag(index: idx, at: world, token: token) }
        }
    }

    func updateNodeDrag(to screenPoint: CGPoint) {
        guard let dragID = draggingNodeID, let idx = nodeIndexByID[dragID] else { return }
        let token = dragToken
        let world = screenToWorld(screenPoint)
        if idx < animator.targetPositions.count { animator.targetPositions[idx] = world }
        if idx < animator.displayPositions.count { animator.displayPositions[idx] = world }
        frameRevision &+= 1
        Task { await worker.updateDrag(to: world, token: token) }
    }

    func endNodeDrag(didMove: Bool) {
        let token = dragToken
        draggingNodeID = nil
        if didMove {
            savePositions()
        }
        frameRevision &+= 1
        if !reduceMotionEnabled, simulationTask == nil, let wsID = workspaceID {
            isSettled = false
            simulationTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.worker.endDrag(token: token)
                await self.runSimulationLoop(workspaceID: wsID, autoFitOnSettle: false, interactiveBounce: true)
            }
        } else {
            Task { await worker.endDrag(token: token) }
        }
    }

    func beginPan() {
        clearPointer()
        animator.fitAnimation = nil
        animator.panVelocity = .zero
        animator.zoomVelocity = 0
        isPanning = true
        userAdjustedCamera = true
    }

    func pan(by delta: CGSize) {
        clearPointer()
        animator.fitAnimation = nil
        userAdjustedCamera = true
        animator.panOffset.width += delta.width
        animator.panOffset.height += delta.height
        frameRevision &+= 1
    }

    func endPan(velocity: CGSize, reduceMotion: Bool) {
        isPanning = false
        guard !reduceMotion, hypot(velocity.width, velocity.height) > 35 else { return }
        animator.panVelocity = velocity
        wakeVisualAnimations()
    }

    func zoom(by factor: CGFloat, around screenPoint: CGPoint, addInertiaVelocity: CGFloat = 0, reduceMotion: Bool) {
        clearPointer()
        animator.fitAnimation = nil
        userAdjustedCamera = true
        animator.applyZoom(factor: factor, around: screenPoint, canvasSize: canvasSize)
        if !reduceMotion && abs(addInertiaVelocity) > 0.05 {
            animator.zoomAnchor = screenPoint
            animator.zoomVelocity = max(-4.0, min(4.0, animator.zoomVelocity * 0.4 + addInertiaVelocity))
            wakeVisualAnimations()
        } else {
            frameRevision &+= 1
        }
    }

    func fitGraphToCanvas(animated: Bool, reduceMotion: Bool) {
        clearPointer()
        let positions = animator.displayPositions.isEmpty ? snapshot.nodes.map(\.position) : animator.displayPositions
        guard !positions.isEmpty else {
            if animated && !reduceMotion {
                animator.fitAnimation = .init(
                    startPan: animator.panOffset, targetPan: .zero,
                    startZoom: animator.zoomScale, targetZoom: 1.0,
                    startTime: Date.timeIntervalSinceReferenceDate, duration: 0.30
                )
                wakeVisualAnimations()
            } else {
                animator.resetCamera(pan: .zero, zoom: 1.0)
                frameRevision &+= 1
            }
            return
        }

        var minX = CGFloat.infinity
        var minY = CGFloat.infinity
        var maxX = -CGFloat.infinity
        var maxY = -CGFloat.infinity
        for i in positions.indices {
            let p = positions[i]
            let r = i < radii.count ? radii[i] : 6.0
            minX = min(minX, p.x - r)
            minY = min(minY, p.y - r)
            maxX = max(maxX, p.x + r)
            maxY = max(maxY, p.y + r)
        }

        let padding: CGFloat = 80.0
        let spanW = max(60.0, maxX - minX)
        let spanH = max(60.0, maxY - minY)
        let availW = max(80.0, canvasSize.width - padding * 2)
        let availH = max(80.0, canvasSize.height - padding * 2)
        let midX = (minX + maxX) * 0.5
        let midY = (minY + maxY) * 0.5
        let targetZoom = min(2.2, max(0.1, min(availW / spanW, availH / spanH)))
        let targetPan = CGSize(width: -midX * targetZoom, height: -midY * targetZoom)

        if animated && !reduceMotion {
            animator.panVelocity = .zero
            animator.zoomVelocity = 0
            animator.fitAnimation = .init(
                startPan: animator.panOffset,
                targetPan: targetPan,
                startZoom: animator.zoomScale,
                targetZoom: targetZoom,
                startTime: Date.timeIntervalSinceReferenceDate,
                duration: 0.30
            )
            wakeVisualAnimations()
        } else {
            animator.resetCamera(pan: targetPan, zoom: targetZoom)
            frameRevision &+= 1
        }
    }

    func screenToWorld(_ screenPoint: CGPoint) -> CGPoint {
        let center = CGPoint(
            x: canvasSize.width * 0.5 + animator.panOffset.width,
            y: canvasSize.height * 0.5 + animator.panOffset.height
        )
        return CGPoint(
            x: (screenPoint.x - center.x) / animator.zoomScale,
            y: (screenPoint.y - center.y) / animator.zoomScale
        )
    }

    func stepNeighbor(direction: Int) {
        guard !snapshot.nodes.isEmpty else { return }
        clearPointer()
        let count = snapshot.nodes.count
        if let current = selectedNodeID, let idx = nodeIndexByID[current] {
            selectedNodeID = snapshot.nodes[(idx + direction + count) % count].id
        } else {
            selectedNodeID = snapshot.nodes.first?.id
        }
        if reduceMotionEnabled { frameRevision &+= 1 } else { wakeVisualAnimations() }
    }

    func savePositions() {
        guard let wsID = workspaceID, !snapshot.nodes.isEmpty else { return }
        let positions = animator.displayPositions.isEmpty ? snapshot.nodes.map(\.position) : animator.displayPositions
        GraphLayoutEngine.savePositions(
            ids: snapshot.nodes.map(\.id),
            positions: positions,
            pinned: Array(repeating: false, count: snapshot.nodes.count),
            for: wsID
        )
    }
}

enum GraphLabelPlacer {
    struct Placement: Equatable {
        let anchor: CGPoint
        let rect: CGRect
    }

    static func placeLabel(
        around screenPt: CGPoint,
        radius: CGFloat,
        textSize: CGSize,
        occupiedRects: [CGRect],
        allowOverlapFallback: Bool
    ) -> Placement? {
        let candidates = [
            CGPoint(x: screenPt.x, y: screenPt.y + radius + textSize.height * 0.5 + 4),
            CGPoint(x: screenPt.x, y: screenPt.y - radius - textSize.height * 0.5 - 4),
            CGPoint(x: screenPt.x + radius + textSize.width * 0.5 + 5, y: screenPt.y),
            CGPoint(x: screenPt.x - radius - textSize.width * 0.5 - 5, y: screenPt.y)
        ]

        var bestFallback: Placement?
        var bestOverlapArea = CGFloat.infinity

        for anchor in candidates {
            let rect = CGRect(
                x: anchor.x - textSize.width * 0.5 - 2,
                y: anchor.y - textSize.height * 0.5 - 1,
                width: textSize.width + 4,
                height: textSize.height + 2
            )

            var overlapArea: CGFloat = 0
            var hasOverlap = false
            for occupied in occupiedRects {
                let intersection = rect.intersection(occupied)
                if !intersection.isNull && intersection.width > 0 && intersection.height > 0 {
                    hasOverlap = true
                    if !allowOverlapFallback { break }
                    overlapArea += intersection.width * intersection.height
                }
            }

            if !hasOverlap {
                return Placement(anchor: anchor, rect: rect)
            }

            if allowOverlapFallback && overlapArea < bestOverlapArea {
                bestOverlapArea = overlapArea
                bestFallback = Placement(anchor: anchor, rect: rect)
            }
        }

        return bestFallback
    }
}
