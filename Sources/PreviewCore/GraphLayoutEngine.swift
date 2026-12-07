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
        filters: GraphFilterOptions,
        localCenterURL: URL?,
        savedPositions: [String: PersistedNodePosition]
    ) -> WorkspaceGraphSnapshot {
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
                switch index.resolveLink(rawTarget: link.rawTarget, isWikilink: link.isWikilink, from: sourceURL) {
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
        let count = max(1, sortedIDs.count)
        let ringRadius = max(120.0, Double(count) * 7.5)
        var missingCount = 0

        let nodes: [GraphNode] = sortedIDs.enumerated().compactMap { idx, id in
            guard let raw = rawNodes[id] else { return nil }
            let pos: CGPoint
            let pinned: Bool
            if let saved = savedPositions[id] {
                pos = CGPoint(x: saved.x, y: saved.y)
                pinned = saved.isPinned
            } else {
                // Place new nodes near any already-positioned neighbor to avoid reshuffling.
                if let neighborID = adjacency[id]?.first(where: { savedPositions[$0] != nil }),
                   let base = savedPositions[neighborID] {
                    let angle = Double(abs(id.hashValue % 360)) * (.pi / 180.0)
                    pos = CGPoint(x: base.x + cos(angle) * 75, y: base.y + sin(angle) * 75)
                } else {
                    let angle = (Double(idx) / Double(count)) * 2.0 * .pi
                    let r = ringRadius * (0.45 + 0.55 * Double((idx * 7) % 13) / 13.0)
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
                degree: degreeByID[id, default: 0],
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

    /// Runs force-directed steps off the main actor using spatial grid repulsion until energy settles.
    public nonisolated static func simulate(
        nodes inputNodes: [GraphNode],
        edges: [GraphEdge],
        maxIterations: Int = 180,
        damping: Double = 0.82
    ) -> WorkspaceGraphSnapshot {
        guard inputNodes.count > 1 else {
            return WorkspaceGraphSnapshot(nodes: inputNodes, edges: edges, isSettled: true)
        }
        var nodes = inputNodes
        let indexByID = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($0.element.id, $0.offset) })
        let cellSize: Double = 140.0
        let repulsionStrength: Double = 4200.0
        let springK: Double = 0.045
        let restLength: Double = 95.0
        let centerGravity: Double = 0.012
        let settleThreshold: Double = 0.14

        var settled = false
        for _ in 0..<maxIterations {
            var forces = Array(repeating: CGPoint.zero, count: nodes.count)

            // Spatial grid buckets for near-O(N) repulsion up to thousands of nodes
            var grid: [Int64: [Int]] = [:]
            grid.reserveCapacity(nodes.count)
            for i in nodes.indices {
                let gx = Int64(floor(nodes[i].position.x / cellSize))
                let gy = Int64(floor(nodes[i].position.y / cellSize))
                let key = (gx &<< 32) ^ (gy & 0xffff_ffff)
                grid[key, default: []].append(i)
            }

            for i in nodes.indices {
                let pi = nodes[i].position
                let gx = Int64(floor(pi.x / cellSize))
                let gy = Int64(floor(pi.y / cellSize))

                for dxCell in Int64(-1)...Int64(1) {
                    for dyCell in Int64(-1)...Int64(1) {
                        let key = ((gx + dxCell) &<< 32) ^ ((gy + dyCell) & 0xffff_ffff)
                        guard let bucket = grid[key] else { continue }
                        for j in bucket where j > i {
                            let pj = nodes[j].position
                            let dx = pi.x - pj.x
                            let dy = pi.y - pj.y
                            let distSq = max(36.0, dx * dx + dy * dy)
                            let dist = sqrt(distSq)
                            let mag = repulsionStrength / distSq
                            let fx = (dx / dist) * mag
                            let fy = (dy / dist) * mag
                            forces[i].x += fx
                            forces[i].y += fy
                            forces[j].x -= fx
                            forces[j].y -= fy
                        }
                    }
                }

                // Gentle gravity toward origin
                forces[i].x -= pi.x * centerGravity
                forces[i].y -= pi.y * centerGravity
            }

            // Attractive springs along edges
            for edge in edges {
                guard let a = indexByID[edge.sourceID], let b = indexByID[edge.targetID] else { continue }
                let pa = nodes[a].position
                let pb = nodes[b].position
                let dx = pb.x - pa.x
                let dy = pb.y - pa.y
                let dist = max(1.0, sqrt(dx * dx + dy * dy))
                let disp = dist - restLength
                let mag = disp * springK
                let fx = (dx / dist) * mag
                let fy = (dy / dist) * mag
                forces[a].x += fx
                forces[a].y += fy
                forces[b].x -= fx
                forces[b].y -= fy
            }

            var maxVelocitySq: Double = 0
            for i in nodes.indices {
                if nodes[i].isPinned {
                    nodes[i].velocity = .zero
                    continue
                }
                let vx = min(40.0, max(-40.0, (nodes[i].velocity.x + forces[i].x) * damping))
                let vy = min(40.0, max(-40.0, (nodes[i].velocity.y + forces[i].y) * damping))
                nodes[i].velocity = CGPoint(x: vx, y: vy)
                nodes[i].position.x += vx
                nodes[i].position.y += vy
                maxVelocitySq = max(maxVelocitySq, vx * vx + vy * vy)
            }

            if maxVelocitySq < settleThreshold * settleThreshold {
                settled = true
                break
            }
        }

        return WorkspaceGraphSnapshot(nodes: nodes, edges: edges, isSettled: settled)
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
