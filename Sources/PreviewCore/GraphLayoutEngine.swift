import CoreGraphics
import Foundation

public struct GraphNode: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let relativePath: String
    public let fileURL: URL?
    public let kind: DocumentKind
    public let isUnresolved: Bool
    public let degree: Int
    public var position: CGPoint
    public var velocity: CGPoint
    public var isPinned: Bool

    public init(
        id: String,
        label: String,
        relativePath: String,
        fileURL: URL?,
        kind: DocumentKind,
        isUnresolved: Bool,
        degree: Int,
        position: CGPoint = .zero,
        velocity: CGPoint = .zero,
        isPinned: Bool = false
    ) {
        self.id = id
        self.label = label
        self.relativePath = relativePath
        self.fileURL = fileURL
        self.kind = kind
        self.isUnresolved = isUnresolved
        self.degree = degree
        self.position = position
        self.velocity = velocity
        self.isPinned = isPinned
    }
}

public struct GraphEdge: Identifiable, Hashable, Sendable {
    public var id: String { "\(sourceID)->\(targetID)" }
    public let sourceID: String
    public let targetID: String

    public init(sourceID: String, targetID: String) {
        self.sourceID = sourceID
        self.targetID = targetID
    }
}

public struct GraphFilterOptions: Equatable, Sendable {
    public var isLocalMode: Bool = false
    public var localDepth: Int = 1
    public var showOrphans: Bool = true
    public var showAttachments: Bool = false
    public var showUnresolved: Bool = true
    public var excludedFolders: Set<String> = []
    public var searchQuery: String = ""

    public init(
        isLocalMode: Bool = false,
        localDepth: Int = 1,
        showOrphans: Bool = true,
        showAttachments: Bool = false,
        showUnresolved: Bool = true,
        excludedFolders: Set<String> = [],
        searchQuery: String = ""
    ) {
        self.isLocalMode = isLocalMode
        self.localDepth = min(max(1, localDepth), 3)
        self.showOrphans = showOrphans
        self.showAttachments = showAttachments
        self.showUnresolved = showUnresolved
        self.excludedFolders = excludedFolders
        self.searchQuery = searchQuery
    }
}

public struct WorkspaceGraphSnapshot: Equatable, Sendable {
    public var nodes: [GraphNode]
    public var edges: [GraphEdge]
    public var isSettled: Bool
    public var availableTopFolders: [String]

    public init(
        nodes: [GraphNode] = [],
        edges: [GraphEdge] = [],
        isSettled: Bool = true,
        availableTopFolders: [String] = []
    ) {
        self.nodes = nodes
        self.edges = edges
        self.isSettled = isSettled
        self.availableTopFolders = availableTopFolders
    }
}

public struct PersistedNodePosition: Codable, Sendable {
    public var x: Double
    public var y: Double
    public var isPinned: Bool
}

/// Pure off-main-thread graph builder and grid-accelerated force-directed physics solver.
public enum GraphLayoutEngine {
    /// Builds a filtered global or local graph from indexed workspace entries, reusing cached positions when present.
    @MainActor
    public static func buildSnapshot(
        index: WorkspaceLinkIndex,
        pods: [WorkspacePod] = [],
        filters: GraphFilterOptions,
        localCenterURL: URL?,
        savedPositions: [String: PersistedNodePosition]
    ) -> WorkspaceGraphSnapshot {
        // A link into a Pod is not a missing note.
        var resolver = index.resolverSnapshot()
        resolver.pods = pods
        let entries = index.entriesByPath
        var topFolders = Set<String>()
        for entry in entries.values {
            let comps = entry.relativePath.split(separator: "/")
            if comps.count > 1 {
                topFolders.insert(String(comps[0]))
            }
        }

        func isExcluded(_ relativePath: String) -> Bool {
            guard !filters.excludedFolders.isEmpty else { return false }
            let comps = relativePath.split(separator: "/")
            guard comps.count > 1 else { return false }
            return filters.excludedFolders.contains(String(comps[0]))
        }

        struct RawNode {
            let id: String
            let label: String
            let relativePath: String
            let fileURL: URL?
            let kind: DocumentKind
            let isUnresolved: Bool
        }

        var rawNodes: [String: RawNode] = [:]
        var edgePairs = Set<GraphEdge>()
        var adjacency: [String: Set<String>] = [:]

        for entry in entries.values {
            guard !isExcluded(entry.relativePath) else { continue }
            let isAttachment = (entry.kind == .image || entry.kind == .pdf || entry.kind == .epub)
            if entry.kind == .markdown || (filters.showAttachments && isAttachment) {
                rawNodes[entry.path] = RawNode(
                    id: entry.path,
                    label: entry.kind == .markdown ? entry.stem : entry.fileName,
                    relativePath: entry.relativePath,
                    fileURL: URL(fileURLWithPath: entry.path),
                    kind: entry.kind,
                    isUnresolved: false
                )
            }
        }

        for entry in entries.values where entry.kind == .markdown && !isExcluded(entry.relativePath) {
            let sourceURL = URL(fileURLWithPath: entry.path)
            for link in entry.outgoingLinks {
                switch resolver.resolveLink(rawTarget: link.rawTarget, isWikilink: link.isWikilink, from: sourceURL) {
                case .resolved(let targetURL, _, _, _):
                    let targetPath = WorkspaceScopeGate.resolveCanonicalURL(targetURL).path
                    if rawNodes[targetPath] != nil && targetPath != entry.path {
                        let a = min(entry.path, targetPath)
                        let b = max(entry.path, targetPath)
                        let edge = GraphEdge(sourceID: a, targetID: b)
                        edgePairs.insert(edge)
                        adjacency[entry.path, default: []].insert(targetPath)
                        adjacency[targetPath, default: []].insert(entry.path)
                    }
                case .unresolved(let targetName, _):
                    guard filters.showUnresolved else { continue }
                    // `[[Idea]]` and `[[Idea.md]]` miss the same note.
                    let targetName = targetName.lowercased().hasSuffix(".md") ? String(targetName.dropLast(3)) : targetName
                    let ghostID = "unresolved:\(targetName.precomposedStringWithCanonicalMapping.lowercased())"
                    if rawNodes[ghostID] == nil {
                        rawNodes[ghostID] = RawNode(
                            id: ghostID,
                            label: targetName,
                            relativePath: targetName,
                            fileURL: nil,
                            kind: .markdown,
                            isUnresolved: true
                        )
                    }
                    let a = min(entry.path, ghostID)
                    let b = max(entry.path, ghostID)
                    edgePairs.insert(GraphEdge(sourceID: a, targetID: b))
                    adjacency[entry.path, default: []].insert(ghostID)
                    adjacency[ghostID, default: []].insert(entry.path)
                }
            }

            if filters.showAttachments {
                for dest in entry.embeddedImageDestinations {
                    if let resolvedImg = index.resolveImageURL(destination: dest, isWikilink: !dest.contains("/"), from: sourceURL) {
                        let imgPath = WorkspaceScopeGate.resolveCanonicalURL(resolvedImg).path
                        if rawNodes[imgPath] != nil && imgPath != entry.path {
                            let a = min(entry.path, imgPath)
                            let b = max(entry.path, imgPath)
                            edgePairs.insert(GraphEdge(sourceID: a, targetID: b))
                            adjacency[entry.path, default: []].insert(imgPath)
                            adjacency[imgPath, default: []].insert(entry.path)
                        }
                    }
                }
            }
        }

        // Local mode BFS slice at depth 1...3
        var allowedIDs = Set(rawNodes.keys)
        if filters.isLocalMode, let center = localCenterURL {
            let centerPath = WorkspaceScopeGate.resolveCanonicalURL(center).path
            if rawNodes[centerPath] != nil {
                var visited: Set<String> = [centerPath]
                var frontier: [String] = [centerPath]
                for _ in 0..<min(max(1, filters.localDepth), 3) {
                    var next: [String] = []
                    for nodeID in frontier {
                        for neighbor in adjacency[nodeID, default: []] where visited.insert(neighbor).inserted {
                            next.append(neighbor)
                        }
                    }
                    frontier = next
                }
                allowedIDs = visited
            } else {
                allowedIDs = []
            }
        } else if !filters.showOrphans {
            allowedIDs = allowedIDs.filter { !(adjacency[$0]?.isEmpty ?? true) }
        }

        let filteredEdges = edgePairs.filter { allowedIDs.contains($0.sourceID) && allowedIDs.contains($0.targetID) }
        var degreeByID: [String: Int] = [:]
        for edge in filteredEdges {
            degreeByID[edge.sourceID, default: 0] += 1
            degreeByID[edge.targetID, default: 0] += 1
        }

        let sortedIDs = allowedIDs.sorted()
        let totalCount = max(1, sortedIDs.count)
        let missingLinkedIDs = sortedIDs.filter { savedPositions[$0] == nil && degreeByID[$0, default: 0] > 0 }
        let missingOrphanIDs = sortedIDs.filter { savedPositions[$0] == nil && degreeByID[$0, default: 0] == 0 }
        let linkedRankByID = Dictionary(uniqueKeysWithValues: missingLinkedIDs.enumerated().map { ($0.element, $0.offset) })
        let orphanRankByID = Dictionary(uniqueKeysWithValues: missingOrphanIDs.enumerated().map { ($0.element, $0.offset) })
        let linkedSeedMaxR = missingLinkedIDs.isEmpty
            ? (savedPositions.values.map { hypot($0.x, $0.y) }.max() ?? 0.0)
            : max(90.0, 24.0 * sqrt(Double(missingLinkedIDs.count)))
        let orphanBaseRadius = (linkedSeedMaxR > 0 ? linkedSeedMaxR + 95.0 : 55.0)
            + sqrt(Double(max(1, missingOrphanIDs.count))) * 12.0
        let goldenAngle = 2.399963229728653
        var missingCount = 0

        let nodes: [GraphNode] = sortedIDs.compactMap { id in
            guard let raw = rawNodes[id] else { return nil }
            let degree = degreeByID[id, default: 0]
            let pos: CGPoint
            let pinned: Bool
            if let saved = savedPositions[id] {
                pos = CGPoint(x: saved.x, y: saved.y)
                pinned = false
            } else {
                // Place new nodes near any already-positioned neighbor to avoid reshuffling.
                if let neighborID = adjacency[id]?.first(where: { savedPositions[$0] != nil }),
                   let base = savedPositions[neighborID] {
                    let angle = Double(deterministicHash(id) % 360) * (.pi / 180.0)
                    let neighborDist = 60.0 + Double(nodeRadius(forDegree: degree)) + 6.0
                    pos = CGPoint(x: base.x + cos(angle) * neighborDist, y: base.y + sin(angle) * neighborDist)
                } else if degree > 0, let rank = linkedRankByID[id] {
                    let angle = Double(rank) * goldenAngle
                    let r = 24.0 * sqrt(Double(rank + 1))
                    pos = CGPoint(x: cos(angle) * r, y: sin(angle) * r)
                } else {
                    let rank = orphanRankByID[id] ?? 0
                    let count = max(1, missingOrphanIDs.count)
                    let angle = (Double(rank) / Double(count)) * 2.0 * .pi
                    let jitter = Double(deterministicHash(id) % 29) - 14.0
                    let r = totalCount == 1 ? 0.0 : max(20.0, orphanBaseRadius + jitter)
                    pos = CGPoint(x: cos(angle) * r, y: sin(angle) * r)
                }
                pinned = false
                missingCount += 1
            }

            return GraphNode(
                id: raw.id,
                label: raw.label,
                relativePath: raw.relativePath,
                fileURL: raw.fileURL,
                kind: raw.kind,
                isUnresolved: raw.isUnresolved,
                degree: degree,
                position: pos,
                velocity: .zero,
                isPinned: pinned
            )
        }

        return WorkspaceGraphSnapshot(
            nodes: nodes,
            edges: Array(filteredEdges),
            isSettled: missingCount == 0 && !nodes.isEmpty,
            availableTopFolders: topFolders.sorted()
        )
    }

    public nonisolated static func nodeRadius(forDegree degree: Int) -> CGFloat {
        CGFloat(min(16.0, max(3.0, 3.5 + sqrt(Double(max(0, degree))) * 2.2)))
    }

    public nonisolated static func collisionRadius(forDegree degree: Int) -> CGFloat {
        nodeRadius(forDegree: degree) + 4.0
    }

    private static func deterministicHash(_ string: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }

    /// Runs force-directed steps off the main actor until alpha cools and velocities settle.
    public nonisolated static func simulate(
        nodes inputNodes: [GraphNode],
        edges: [GraphEdge],
        maxIterations: Int = 180,
        damping: Double = 0.85
    ) -> WorkspaceGraphSnapshot {
        guard inputNodes.count > 1 else {
            return WorkspaceGraphSnapshot(nodes: inputNodes, edges: edges, isSettled: true)
        }
        var sim = GraphPhysicsSimulation(
            nodes: inputNodes,
            edges: edges,
            velocityDecay: damping,
            alphaDecay: max(0.036, 5.5 / Double(max(60, maxIterations)))
        )
        sim.step(substeps: maxIterations)
        var outNodes = inputNodes
        for i in outNodes.indices {
            outNodes[i].position = sim.positions[i]
            outNodes[i].velocity = sim.velocities[i]
        }
        return WorkspaceGraphSnapshot(nodes: outNodes, edges: edges, isSettled: sim.isSettled)
    }

    public static func loadSavedPositions(for workspaceID: UUID, cacheDirectoryURL: URL? = nil) -> [String: PersistedNodePosition] {
        let url = positionsFileURL(for: workspaceID, cacheDirectoryURL: cacheDirectoryURL)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: PersistedNodePosition].self, from: data) else {
            return [:]
        }
        return decoded
    }

    public static func savePositions(_ nodes: [GraphNode], for workspaceID: UUID, cacheDirectoryURL: URL? = nil) {
        let dict = Dictionary(uniqueKeysWithValues: nodes.map {
            ($0.id, PersistedNodePosition(x: $0.position.x, y: $0.position.y, isPinned: $0.isPinned))
        })
        writePositions(dict, for: workspaceID, cacheDirectoryURL: cacheDirectoryURL)
    }

    public static func savePositions(
        ids: [String],
        positions: [CGPoint],
        pinned: [Bool],
        for workspaceID: UUID,
        cacheDirectoryURL: URL? = nil
    ) {
        var dict: [String: PersistedNodePosition] = [:]
        dict.reserveCapacity(ids.count)
        for i in ids.indices where i < positions.count {
            let isPinned = i < pinned.count ? pinned[i] : false
            dict[ids[i]] = PersistedNodePosition(x: positions[i].x, y: positions[i].y, isPinned: isPinned)
        }
        writePositions(dict, for: workspaceID, cacheDirectoryURL: cacheDirectoryURL)
    }

    private static func writePositions(
        _ dict: [String: PersistedNodePosition],
        for workspaceID: UUID,
        cacheDirectoryURL: URL?
    ) {
        let url = positionsFileURL(for: workspaceID, cacheDirectoryURL: cacheDirectoryURL)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(dict) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private static func positionsFileURL(for workspaceID: UUID, cacheDirectoryURL: URL?) -> URL {
        let base = cacheDirectoryURL
            ?? WorkspaceStore.defaultDatabaseURL().deletingLastPathComponent().appendingPathComponent("GraphLayout", isDirectory: true)
        return base.appendingPathComponent("\(workspaceID.uuidString).json")
    }
}

/// Spatial hash grid for O(1) graph node hit testing and local collision resolution.
public struct GraphSpatialGrid: Sendable {
    public let cellSize: Double
    private var buckets: [Int64: [Int]] = [:]

    public init(cellSize: Double = 48.0) {
        self.cellSize = max(8.0, cellSize)
    }

    public mutating func rebuild(positions: [CGPoint]) {
        buckets.removeAll(keepingCapacity: true)
        if buckets.capacity < positions.count {
            buckets.reserveCapacity(positions.count)
        }
        for i in positions.indices {
            let key = Self.cellKey(x: positions[i].x, y: positions[i].y, cellSize: cellSize)
            buckets[key, default: []].append(i)
        }
    }

    public func hitTest(
        worldPoint: CGPoint,
        positions: [CGPoint],
        radii: [CGFloat],
        zoom: CGFloat,
        extraHitPadding: CGFloat = 6.0
    ) -> Int? {
        guard !positions.isEmpty else { return nil }
        let safeZoom = max(Double(zoom), 0.1)
        let maxSearchRadius = (16.0 / min(1.0, safeZoom)) + Double(extraHitPadding) / safeZoom + 4.0
        let cellSpan = min(6, max(1, Int(ceil(maxSearchRadius / cellSize))))
        let gx = Int64(floor(worldPoint.x / cellSize))
        let gy = Int64(floor(worldPoint.y / cellSize))

        var bestIndex: Int?
        var bestDistSq = Double.infinity

        for dxCell in Int64(-cellSpan)...Int64(cellSpan) {
            for dyCell in Int64(-cellSpan)...Int64(cellSpan) {
                let key = Self.hashKey(gx: gx + dxCell, gy: gy + dyCell)
                guard let indices = buckets[key] else { continue }
                for idx in indices where idx < positions.count && idx < radii.count {
                    let p = positions[idx]
                    let dx = Double(worldPoint.x - p.x)
                    let dy = Double(worldPoint.y - p.y)
                    let distSq = dx * dx + dy * dy
                    let minVisualHit = 6.0 / max(Double(zoom), 0.25)
                    let threshold = max(Double(radii[idx]), minVisualHit) + Double(extraHitPadding) / max(Double(zoom), 0.5)
                    if distSq <= threshold * threshold && distSq <= bestDistSq {
                        bestDistSq = distSq
                        bestIndex = idx
                    }
                }
            }
        }
        return bestIndex
    }

    func enumerateCollisionNeighbors(for index: Int, at point: CGPoint, _ body: (Int) -> Void) {
        let gx = Int64(floor(point.x / cellSize))
        let gy = Int64(floor(point.y / cellSize))
        for dxCell in Int64(-1)...Int64(1) {
            for dyCell in Int64(-1)...Int64(1) {
                let key = Self.hashKey(gx: gx + dxCell, gy: gy + dyCell)
                guard let bucket = buckets[key] else { continue }
                for j in bucket where j > index {
                    body(j)
                }
            }
        }
    }

    private static func cellKey(x: CGFloat, y: CGFloat, cellSize: Double) -> Int64 {
        let gx = Int64(floor(Double(x) / cellSize))
        let gy = Int64(floor(Double(y) / cellSize))
        return hashKey(gx: gx, gy: gy)
    }

    private static func hashKey(gx: Int64, gy: Int64) -> Int64 {
        (gx &<< 32) ^ (gy & 0xffff_ffff)
    }
}

/// Barnes-Hut accelerated force-directed graph physics simulation.
public struct GraphPhysicsSimulation: Sendable {
    public struct IndexedEdge: Sendable {
        public let a: Int
        public let b: Int
        public init(a: Int, b: Int) {
            self.a = a
            self.b = b
        }
    }

    private struct QuadCell: Sendable {
        var minX: Double
        var minY: Double
        var maxX: Double
        var maxY: Double
        var mass: Double = 0
        var sumX: Double = 0
        var sumY: Double = 0
        var bodyIndex: Int = -1 // -1 = empty, -2 = internal, >= 0 = leaf
        var c0: Int = -1
        var c1: Int = -1
        var c2: Int = -1
        var c3: Int = -1

        var size: Double { maxX - minX }
        var comX: Double { mass > 0 ? sumX / mass : (minX + maxX) * 0.5 }
        var comY: Double { mass > 0 ? sumY / mass : (minY + maxY) * 0.5 }
    }

    public var positions: [CGPoint]
    public var velocities: [CGPoint]
    public let degrees: [Int]
    public let radii: [CGFloat]
    public let collisionRadii: [CGFloat]
    public var pinned: [Bool]
    public let edges: [IndexedEdge]

    public var alpha: Double
    public var alphaTarget: Double
    public var alphaDecay: Double
    public let alphaMin: Double = 0.005
    public let velocityDecay: Double
    public var isSettled: Bool
    public var dragIndex: Int?
    public var dragPosition: CGPoint?

    private var forces: [CGPoint]
    private var quadCells: [QuadCell] = []
    private var collisionGrid = GraphSpatialGrid(cellSize: 48.0)
    private var dragVelocity: CGPoint = .zero

    public init(
        nodes: [GraphNode],
        edges graphEdges: [GraphEdge],
        velocityDecay: Double = 0.85,
        alphaDecay: Double = 0.036,
        initiallySettled: Bool = false
    ) {
        self.positions = nodes.map(\.position)
        self.velocities = nodes.map(\.velocity)
        self.degrees = nodes.map(\.degree)
        self.radii = nodes.map { GraphLayoutEngine.nodeRadius(forDegree: $0.degree) }
        self.collisionRadii = nodes.map { GraphLayoutEngine.collisionRadius(forDegree: $0.degree) }
        self.pinned = nodes.map(\.isPinned)
        let indexByID = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($0.element.id, $0.offset) })
        self.edges = graphEdges.compactMap { edge in
            guard let a = indexByID[edge.sourceID], let b = indexByID[edge.targetID], a != b else { return nil }
            return IndexedEdge(a: a, b: b)
        }
        self.velocityDecay = velocityDecay
        self.alphaDecay = alphaDecay
        self.alpha = initiallySettled ? 0.0 : 1.0
        self.alphaTarget = 0.0
        self.isSettled = initiallySettled
        self.forces = Array(repeating: .zero, count: nodes.count)
    }

    public mutating func wake(alpha targetAlpha: Double = 0.4, alphaTarget: Double = 0.0) {
        self.alpha = max(self.alpha, targetAlpha)
        self.alphaTarget = alphaTarget
        self.isSettled = false
    }

    public mutating func applyGentleImpulse(strength: Double = 9.5) {
        guard positions.count > 1 else { return }
        var sumX = 0.0
        var sumY = 0.0
        for p in positions {
            sumX += Double(p.x)
            sumY += Double(p.y)
        }
        let cx = sumX / Double(positions.count)
        let cy = sumY / Double(positions.count)

        let golden = 2.399963229728653
        let spiralScale = min(1.5, max(0.5, strength / 6.5)) * 6.5
        for i in velocities.indices where !pinned[i] && i != dragIndex {
            let p = positions[i]
            let rx = Double(p.x) - cx
            let ry = Double(p.y) - cy
            let dist = max(1.0, hypot(rx, ry))
            let swirlAngle = Double(i) * golden
            // Contract ~28% toward centroid with a subtle spiral offset so springs bloom & oscillate back to layout.
            positions[i] = CGPoint(
                x: cx + rx * 0.72 + cos(swirlAngle) * spiralScale,
                y: cy + ry * 0.72 + sin(swirlAngle) * spiralScale
            )
            let radialX = rx / dist
            let radialY = ry / dist
            let tangX = -radialY
            let tangY = radialX
            let scale = strength * (0.7 + 0.3 * Double((i * 5) % 7) / 6.0)
            velocities[i].x += radialX * scale * 0.72 + tangX * scale * 0.18 + cos(swirlAngle) * scale * 0.35
            velocities[i].y += radialY * scale * 0.72 + tangY * scale * 0.18 + sin(swirlAngle) * scale * 0.35
        }
        wake(alpha: 0.84, alphaTarget: 0.0)
    }

    public mutating func beginDrag(index: Int, at worldPoint: CGPoint) {
        guard positions.indices.contains(index) else { return }
        pinned[index] = false
        dragIndex = index
        dragPosition = worldPoint
        dragVelocity = .zero
        positions[index] = worldPoint
        velocities[index] = .zero
        wake(alpha: 0.45, alphaTarget: 0.25)
    }

    public mutating func updateDrag(to worldPoint: CGPoint) {
        if let prev = dragPosition {
            let dx = worldPoint.x - prev.x
            let dy = worldPoint.y - prev.y
            dragVelocity = CGPoint(
                x: dragVelocity.x * 0.45 + dx * 0.55,
                y: dragVelocity.y * 0.45 + dy * 0.55
            )
        }
        dragPosition = worldPoint
        if let idx = dragIndex, positions.indices.contains(idx) {
            positions[idx] = worldPoint
            velocities[idx] = .zero
        }
        alpha = max(alpha, 0.30)
        isSettled = false
    }

    public mutating func endDrag() {
        if let idx = dragIndex, positions.indices.contains(idx), !pinned[idx] {
            let vx = min(24.0, max(-24.0, dragVelocity.x * 0.65))
            let vy = min(24.0, max(-24.0, dragVelocity.y * 0.65))
            velocities[idx] = CGPoint(x: vx, y: vy)
        }
        dragIndex = nil
        dragPosition = nil
        dragVelocity = .zero
        alphaTarget = 0.0
        alpha = max(alpha, 0.38)
        isSettled = false
    }

    public mutating func step(substeps: Int = 1) {
        let count = positions.count
        guard count > 1 else {
            isSettled = true
            return
        }
        guard !isSettled || dragIndex != nil else { return }

        for i in 0..<count {
            if !positions[i].x.isFinite || !positions[i].y.isFinite {
                positions[i] = .zero
            }
            if !velocities[i].x.isFinite || !velocities[i].y.isFinite {
                velocities[i] = .zero
            }
        }

        let linkedNodes = degrees.enumerated().filter { $0.element > 0 }.map(\.offset)
        let orphanCount = count - linkedNodes.count
        let barnesHutThreshold = 300
        let repulsionBase: Double = 1350.0

        for _ in 0..<max(1, substeps) {
            alpha += (alphaTarget - alpha) * alphaDecay
            if forces.count != count {
                forces = Array(repeating: .zero, count: count)
            } else {
                for i in forces.indices { forces[i] = .zero }
            }

            // 1. Repulsion: exact O(N^2) up to 300 nodes, Barnes-Hut quadtree above 300 nodes
            if count <= barnesHutThreshold {
                for i in 0..<(count - 1) {
                    let pi = positions[i]
                    let wi = 1.0 + 0.16 * sqrt(Double(degrees[i]))
                    for j in (i + 1)..<count {
                        let pj = positions[j]
                        var dx = Double(pi.x - pj.x)
                        var dy = Double(pi.y - pj.y)
                        if dx == 0 && dy == 0 {
                            dx = Double((i % 7) - 3) * 0.05 + 0.03
                            dy = Double((j % 5) - 2) * 0.05 - 0.02
                        }
                        let distSq = max(25.0, dx * dx + dy * dy)
                        let dist = sqrt(distSq)
                        let wj = 1.0 + 0.16 * sqrt(Double(degrees[j]))
                        let mag = (repulsionBase * 0.5 * (wi + wj)) / distSq
                        let fx = (dx / dist) * mag
                        let fy = (dy / dist) * mag
                        forces[i].x += fx
                        forces[i].y += fy
                        forces[j].x -= fx
                        forces[j].y -= fy
                    }
                }
            } else {
                buildQuadtree()
                for i in 0..<count {
                    applyBarnesHutForce(for: i, cellIndex: 0, repulsionBase: repulsionBase, thetaSq: 0.49)
                }
            }

            // 2. Link springs (rest length ~ 60 pt clear gap between node surfaces)
            for edge in edges {
                let a = edge.a
                let b = edge.b
                let pa = positions[a]
                let pb = positions[b]
                let dx = Double(pb.x - pa.x)
                let dy = Double(pb.y - pa.y)
                let dist = max(1.0, sqrt(dx * dx + dy * dy))
                let restLength = 60.0 + Double(radii[a] + radii[b])
                let minDeg = Double(max(1, min(degrees[a], degrees[b])))
                let springK = max(0.036, 0.13 / sqrt(minDeg))
                let mag = (dist - restLength) * springK
                let fx = (dx / dist) * mag
                let fy = (dy / dist) * mag
                forces[a].x += fx
                forces[a].y += fy
                forces[b].x -= fx
                forces[b].y -= fy
            }

            // 3. Weak center pull + loose outer ring for orphan nodes
            let linkedExtent: Double
            if linkedNodes.isEmpty {
                linkedExtent = 0.0
            } else {
                var sumDistSq = 0.0
                for idx in linkedNodes {
                    let p = positions[idx]
                    sumDistSq += Double(p.x * p.x + p.y * p.y)
                }
                let rms = sqrt(sumDistSq / Double(linkedNodes.count))
                linkedExtent = max(70.0, rms * 1.4)
            }
            let orphanRingRadius = (linkedExtent > 0 ? linkedExtent + 95.0 : 50.0)
                + sqrt(Double(max(1, orphanCount))) * 12.0

            for i in 0..<count {
                let px = Double(positions[i].x)
                let py = Double(positions[i].y)
                if degrees[i] > 0 {
                    forces[i].x -= px * 0.015
                    forces[i].y -= py * 0.015
                } else {
                    let dist = sqrt(px * px + py * py)
                    if dist < 1.0 {
                        let angle = Double(i) * 2.399963229728653
                        forces[i].x += cos(angle) * 2.5
                        forces[i].y += sin(angle) * 2.5
                    } else {
                        let radialDelta = orphanRingRadius - dist
                        let radialForce = radialDelta * 0.055
                        forces[i].x += (px / dist) * radialForce
                        forces[i].y += (py / dist) * radialForce
                    }
                }
            }

            // 4. Integrate velocities & positions
            var maxSpeedSq: Double = 0
            for i in 0..<count {
                if i == dragIndex, let dragPosition {
                    positions[i] = dragPosition
                    velocities[i] = .zero
                    continue
                }
                if pinned[i] {
                    velocities[i] = .zero
                    continue
                }
                let vx = min(42.0, max(-42.0, (Double(velocities[i].x) + Double(forces[i].x) * alpha) * velocityDecay))
                let vy = min(42.0, max(-42.0, (Double(velocities[i].y) + Double(forces[i].y) * alpha) * velocityDecay))
                velocities[i] = CGPoint(x: vx, y: vy)
                positions[i].x += vx
                positions[i].y += vy
                maxSpeedSq = max(maxSpeedSq, vx * vx + vy * vy)
            }

            // 5. Collision resolution (no overlapping nodes)
            resolveCollisions(passes: 2)

            if dragIndex == nil && alpha < alphaMin && maxSpeedSq < 0.06 * 0.06 {
                resolveCollisions(passes: 2)
                for i in velocities.indices { velocities[i] = .zero }
                isSettled = true
                break
            }
        }
    }

    private mutating func resolveCollisions(passes: Int) {
        let count = positions.count
        guard count > 1 else { return }
        for _ in 0..<passes {
            collisionGrid.rebuild(positions: positions)
            for i in 0..<count {
                let pi = positions[i]
                let ri = Double(collisionRadii[i])
                let fixedI = (i == dragIndex) || pinned[i]
                collisionGrid.enumerateCollisionNeighbors(for: i, at: pi) { j in
                    let pj = positions[j]
                    let rj = Double(collisionRadii[j])
                    let minDist = ri + rj
                    var dx = Double(positions[i].x - pj.x)
                    var dy = Double(positions[i].y - pj.y)
                    var distSq = dx * dx + dy * dy
                    if distSq >= minDist * minDist { return }

                    if distSq < 0.0001 {
                        let angle = Double(i ^ j) * 1.13 + 0.37
                        dx = cos(angle) * 0.05
                        dy = sin(angle) * 0.05
                        distSq = dx * dx + dy * dy
                    }
                    let dist = sqrt(distSq)
                    let overlap = minDist - dist
                    let nx = dx / dist
                    let ny = dy / dist
                    let fixedJ = (j == dragIndex) || pinned[j]
                    if fixedI && fixedJ {
                        return
                    } else if fixedI {
                        positions[j].x -= nx * overlap
                        positions[j].y -= ny * overlap
                    } else if fixedJ {
                        positions[i].x += nx * overlap
                        positions[i].y += ny * overlap
                    } else {
                        let half = overlap * 0.5
                        positions[i].x += nx * half
                        positions[i].y += ny * half
                        positions[j].x -= nx * half
                        positions[j].y -= ny * half
                    }

                    // Elastic collision bounce when simulation is active.
                    if alpha > 0.02 || dragIndex != nil {
                        let rvx = Double(velocities[i].x - velocities[j].x)
                        let rvy = Double(velocities[i].y - velocities[j].y)
                        let vn = rvx * nx + rvy * ny
                        if vn < 0 {
                            let restitution = 0.35
                            let impulse = -(1.0 + restitution) * vn
                            if !fixedI && !fixedJ {
                                let halfImpulse = impulse * 0.5
                                velocities[i].x += nx * halfImpulse
                                velocities[i].y += ny * halfImpulse
                                velocities[j].x -= nx * halfImpulse
                                velocities[j].y -= ny * halfImpulse
                            } else if !fixedI {
                                velocities[i].x += nx * impulse
                                velocities[i].y += ny * impulse
                            } else if !fixedJ {
                                velocities[j].x -= nx * impulse
                                velocities[j].y -= ny * impulse
                            }
                        }
                    }
                }
            }
        }
    }

    private mutating func buildQuadtree() {
        quadCells.removeAll(keepingCapacity: true)
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        for p in positions {
            minX = min(minX, Double(p.x))
            minY = min(minY, Double(p.y))
            maxX = max(maxX, Double(p.x))
            maxY = max(maxY, Double(p.y))
        }
        let span = max(40.0, max(maxX - minX, maxY - minY)) + 40.0
        let midX = (minX + maxX) * 0.5
        let midY = (minY + maxY) * 0.5
        let half = span * 0.5
        quadCells.append(QuadCell(minX: midX - half, minY: midY - half, maxX: midX + half, maxY: midY + half))
        for i in positions.indices {
            insertBody(i, into: 0, depth: 0)
        }
    }

    private mutating func insertBody(_ bodyIndex: Int, into cellIndex: Int, depth: Int) {
        let px = Double(positions[bodyIndex].x)
        let py = Double(positions[bodyIndex].y)
        let weight = 1.0 + 0.16 * sqrt(Double(degrees[bodyIndex]))

        if quadCells[cellIndex].bodyIndex == -1 {
            quadCells[cellIndex].bodyIndex = bodyIndex
            quadCells[cellIndex].mass = weight
            quadCells[cellIndex].sumX = px * weight
            quadCells[cellIndex].sumY = py * weight
            return
        }

        quadCells[cellIndex].mass += weight
        quadCells[cellIndex].sumX += px * weight
        quadCells[cellIndex].sumY += py * weight

        if depth >= 16 || quadCells[cellIndex].size < 0.05 {
            return
        }

        if quadCells[cellIndex].bodyIndex >= 0 {
            let existingBody = quadCells[cellIndex].bodyIndex
            quadCells[cellIndex].bodyIndex = -2
            subdivide(cellIndex: cellIndex)
            let ex = Double(positions[existingBody].x)
            let ey = Double(positions[existingBody].y)
            let ew = 1.0 + 0.16 * sqrt(Double(degrees[existingBody]))
            let child = quadrantChild(of: cellIndex, x: ex, y: ey)
            insertLeafWithoutAccumulate(existingBody, weight: ew, x: ex, y: ey, into: child, depth: depth + 1)
        }

        let targetChild = quadrantChild(of: cellIndex, x: px, y: py)
        insertBody(bodyIndex, into: targetChild, depth: depth + 1)
    }

    private mutating func insertLeafWithoutAccumulate(
        _ bodyIndex: Int,
        weight: Double,
        x: Double,
        y: Double,
        into cellIndex: Int,
        depth: Int
    ) {
        if quadCells[cellIndex].bodyIndex == -1 {
            quadCells[cellIndex].bodyIndex = bodyIndex
            quadCells[cellIndex].mass = weight
            quadCells[cellIndex].sumX = x * weight
            quadCells[cellIndex].sumY = y * weight
            return
        }
        quadCells[cellIndex].mass += weight
        quadCells[cellIndex].sumX += x * weight
        quadCells[cellIndex].sumY += y * weight
        if depth >= 16 || quadCells[cellIndex].size < 0.05 { return }
        if quadCells[cellIndex].bodyIndex >= 0 {
            let existingBody = quadCells[cellIndex].bodyIndex
            quadCells[cellIndex].bodyIndex = -2
            subdivide(cellIndex: cellIndex)
            let ex = Double(positions[existingBody].x)
            let ey = Double(positions[existingBody].y)
            let ew = 1.0 + 0.16 * sqrt(Double(degrees[existingBody]))
            let ec = quadrantChild(of: cellIndex, x: ex, y: ey)
            insertLeafWithoutAccumulate(existingBody, weight: ew, x: ex, y: ey, into: ec, depth: depth + 1)
        }
        let tc = quadrantChild(of: cellIndex, x: x, y: y)
        insertLeafWithoutAccumulate(bodyIndex, weight: weight, x: x, y: y, into: tc, depth: depth + 1)
    }

    private mutating func subdivide(cellIndex: Int) {
        let cell = quadCells[cellIndex]
        let midX = (cell.minX + cell.maxX) * 0.5
        let midY = (cell.minY + cell.maxY) * 0.5
        let baseIndex = quadCells.count
        quadCells.append(QuadCell(minX: cell.minX, minY: cell.minY, maxX: midX, maxY: midY))
        quadCells.append(QuadCell(minX: midX, minY: cell.minY, maxX: cell.maxX, maxY: midY))
        quadCells.append(QuadCell(minX: cell.minX, minY: midY, maxX: midX, maxY: cell.maxY))
        quadCells.append(QuadCell(minX: midX, minY: midY, maxX: cell.maxX, maxY: cell.maxY))
        quadCells[cellIndex].c0 = baseIndex
        quadCells[cellIndex].c1 = baseIndex + 1
        quadCells[cellIndex].c2 = baseIndex + 2
        quadCells[cellIndex].c3 = baseIndex + 3
    }

    private func quadrantChild(of cellIndex: Int, x: Double, y: Double) -> Int {
        let cell = quadCells[cellIndex]
        let midX = (cell.minX + cell.maxX) * 0.5
        let midY = (cell.minY + cell.maxY) * 0.5
        let east = x >= midX
        let south = y >= midY
        switch (east, south) {
        case (false, false): return cell.c0
        case (true, false): return cell.c1
        case (false, true): return cell.c2
        case (true, true): return cell.c3
        }
    }

    private mutating func applyBarnesHutForce(
        for bodyIndex: Int,
        cellIndex: Int,
        repulsionBase: Double,
        thetaSq: Double
    ) {
        guard cellIndex >= 0, cellIndex < quadCells.count else { return }
        let cell = quadCells[cellIndex]
        guard cell.mass > 0 else { return }
        if cell.bodyIndex == bodyIndex { return }

        let pi = positions[bodyIndex]
        var dx = Double(pi.x) - cell.comX
        var dy = Double(pi.y) - cell.comY
        var distSq = dx * dx + dy * dy
        let size = cell.size

        if cell.bodyIndex >= 0 || (size * size) < thetaSq * distSq {
            if distSq < 0.0001 {
                dx = Double((bodyIndex % 7) - 3) * 0.05 + 0.03
                dy = Double((cellIndex % 5) - 2) * 0.05 - 0.02
                distSq = dx * dx + dy * dy
            }
            let safeDistSq = max(25.0, distSq)
            let dist = sqrt(safeDistSq)
            let wi = 1.0 + 0.16 * sqrt(Double(degrees[bodyIndex]))
            let mag = (repulsionBase * cell.mass * (0.5 + 0.5 * wi)) / safeDistSq
            forces[bodyIndex].x += (dx / dist) * mag
            forces[bodyIndex].y += (dy / dist) * mag
            return
        }

        if cell.c0 >= 0 { applyBarnesHutForce(for: bodyIndex, cellIndex: cell.c0, repulsionBase: repulsionBase, thetaSq: thetaSq) }
        if cell.c1 >= 0 { applyBarnesHutForce(for: bodyIndex, cellIndex: cell.c1, repulsionBase: repulsionBase, thetaSq: thetaSq) }
        if cell.c2 >= 0 { applyBarnesHutForce(for: bodyIndex, cellIndex: cell.c2, repulsionBase: repulsionBase, thetaSq: thetaSq) }
        if cell.c3 >= 0 { applyBarnesHutForce(for: bodyIndex, cellIndex: cell.c3, repulsionBase: repulsionBase, thetaSq: thetaSq) }
    }
}
