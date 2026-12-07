import PreviewCore
import SwiftUI

struct WorkspaceGraphView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppCoordinator.self) private var coordinator

    @Bindable var session: WorkspaceSessionController

    @State private var filters = GraphFilterOptions()
    @State private var snapshot = WorkspaceGraphSnapshot()
    @State private var isSettled = true
    @State private var simulationTask: Task<Void, Never>?

    @State private var panOffset: CGSize = .zero
    @State private var zoomScale: CGFloat = 1.0
    @State private var panDragStart: CGSize?
    @State private var draggingNodeID: String?
    @State private var hoveredNodeID: String?
    @State private var selectedNodeID: String?
    @State private var isVoiceOverTableMode = false
    @State private var isFiltersPopoverPresented = false
    @State private var canvasSize: CGSize = CGSize(width: 800, height: 600)

    private var activeNoteURL: URL? {
        guard let active = session.activeTab, active.kind == .markdown else {
            return session.tabs.first(where: { $0.kind == .markdown })?.fileURL
        }
        return active.fileURL
    }

    private var activeNoteID: String? {
        activeNoteURL.map { WorkspaceScopeGate.resolveCanonicalURL($0).path }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isVoiceOverTableMode {
                accessibleGraphList
            } else {
                graphCanvas
            }

            controlBar
                .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
        .focusable()
        .onKeyPress(.leftArrow) { stepNeighbor(direction: -1); return .handled }
        .onKeyPress(.rightArrow) { stepNeighbor(direction: 1); return .handled }
        .onKeyPress(.upArrow) { stepNeighbor(direction: -1); return .handled }
        .onKeyPress(.downArrow) { stepNeighbor(direction: 1); return .handled }
        .onKeyPress(.return) { openSelectedNode(); return .handled }
        .onAppear {
            rebuildAndSimulate(fitAfter: true)
        }
        .onDisappear {
            simulationTask?.cancel()
            savePositionsIfWorkspaceValid()
        }
        .onChange(of: session.activeLinkIndex?.indexRevision ?? 0) { _, _ in
            rebuildAndSimulate(fitAfter: false)
        }
        .onChange(of: filters) { _, _ in
            rebuildAndSimulate(fitAfter: filters.isLocalMode)
        }
        .onChange(of: session.uiState.activeTabID) { _, _ in
            if filters.isLocalMode {
                rebuildAndSimulate(fitAfter: true)
            }
        }
    }

    // MARK: - Canvas Rendering

    private var graphCanvas: some View {
        let adjacency = buildAdjacencyMap()
        let focusedID = hoveredNodeID ?? selectedNodeID
        let focusNeighbors = focusedID.map { adjacency[$0, default: []].union([$0]) }
        let query = filters.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let zoom = zoomScale
        let pan = panOffset
        let graphSnapshot = snapshot

        return GeometryReader { geo in
            Canvas { ctx, size in
                let center = CGPoint(x: size.width / 2 + pan.width, y: size.height / 2 + pan.height)
                func toScreen(_ world: CGPoint) -> CGPoint {
                    CGPoint(x: center.x + world.x * zoom, y: center.y + world.y * zoom)
                }

                let positionByID = Dictionary(uniqueKeysWithValues: graphSnapshot.nodes.map { ($0.id, $0.position) })
                let showAllLabels = graphSnapshot.nodes.count < 2500 || zoom >= 0.85

                // Edges
                for edge in graphSnapshot.edges {
                    guard let p1 = positionByID[edge.sourceID], let p2 = positionByID[edge.targetID] else { continue }
                    let s1 = toScreen(p1)
                    let s2 = toScreen(p2)
                    let isHighlighted: Bool
                    if let focusNeighbors {
                        isHighlighted = focusNeighbors.contains(edge.sourceID) && focusNeighbors.contains(edge.targetID)
                    } else {
                        isHighlighted = false
                    }
                    let dimOthers = focusNeighbors != nil && !isHighlighted
                    var path = Path()
                    path.move(to: s1)
                    path.addLine(to: s2)
                    let strokeColor: Color = isHighlighted
                        ? Color.accentColor.opacity(0.85)
                        : Color.primary.opacity(dimOthers ? 0.05 : 0.16)
                    ctx.stroke(path, with: .color(strokeColor), lineWidth: isHighlighted ? 1.6 : 1.0)
                }

                // Nodes
                for node in snapshot.nodes {
                    let screenPt = toScreen(node.position)
                    let baseRadius = min(15.0, max(4.5, 4.5 + sqrt(Double(node.degree)) * 1.9))
                    let radius = baseRadius * max(0.55, min(1.4, Double(zoomScale)))
                    let rect = CGRect(x: screenPt.x - radius, y: screenPt.y - radius, width: radius * 2, height: radius * 2)

                    let matchesSearch = !query.isEmpty && (
                        node.label.lowercased().contains(query) || node.relativePath.lowercased().contains(query)
                    )
                    let isFocused = (node.id == focusedID)
                    let isActiveDoc = (node.id == activeNoteID)
                    let isDimmedByFocus = focusNeighbors != nil && !(focusNeighbors?.contains(node.id) ?? false)
                    let isDimmedBySearch = !query.isEmpty && !matchesSearch

                    let alpha: Double = (isDimmedByFocus || isDimmedBySearch) ? 0.20 : 1.0
                    let fillColor: Color
                    if isActiveDoc || isFocused || matchesSearch {
                        fillColor = Color.accentColor
                    } else if node.isUnresolved {
                        fillColor = Color.secondary.opacity(0.45)
                    } else if node.kind != .markdown {
                        fillColor = Color.orange.opacity(0.75)
                    } else {
                        fillColor = Color.primary.opacity(colorScheme == .dark ? 0.72 : 0.68)
                    }

                    let circle = Path(ellipseIn: rect)
                    if node.isUnresolved {
                        ctx.stroke(
                            circle,
                            with: .color(fillColor.opacity(alpha)),
                            style: StrokeStyle(lineWidth: 1.2, dash: [3, 2])
                        )
                    } else {
                        ctx.fill(circle, with: .color(fillColor.opacity(alpha)))
                    }

                    if isFocused || matchesSearch || isActiveDoc {
                        let ringRect = rect.insetBy(dx: -3, dy: -3)
                        ctx.stroke(
                            Path(ellipseIn: ringRect),
                            with: .color(Color.accentColor.opacity(0.65)),
                            lineWidth: 1.5
                        )
                    }

                    if (showAllLabels && zoomScale >= 0.45 && !isDimmedBySearch) || isFocused || matchesSearch || isActiveDoc {
                        let labelText = Text(node.label)
                            .font(.system(size: isFocused ? 11.5 : 10, weight: isFocused ? .semibold : .regular))
                            .foregroundStyle(Color.primary.opacity(isDimmedByFocus ? 0.25 : 0.88))
                        ctx.draw(
                            labelText,
                            at: CGPoint(x: screenPt.x, y: screenPt.y + radius + 9),
                            anchor: .center
                        )
                    }
                }
            }
            .contentShape(Rectangle())
            .onAppear { canvasSize = geo.size }
            .onChange(of: geo.size) { _, newSize in canvasSize = newSize }
            .onContinuousHover { phase in
                switch phase {
                case .active(let pt):
                    hoveredNodeID = hitTestNode(at: pt, size: geo.size)?.id
                case .ended:
                    hoveredNodeID = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if draggingNodeID == nil && panDragStart == nil {
                            if let hit = hitTestNode(at: value.startLocation, size: geo.size) {
                                draggingNodeID = hit.id
                                selectedNodeID = hit.id
                            } else {
                                panDragStart = panOffset
                            }
                        }
                        if let dragID = draggingNodeID,
                           let idx = snapshot.nodes.firstIndex(where: { $0.id == dragID }) {
                            let world = screenToWorld(value.location, size: geo.size)
                            snapshot.nodes[idx].position = world
                            snapshot.nodes[idx].isPinned = true
                        } else if let start = panDragStart {
                            panOffset = CGSize(
                                width: start.width + value.translation.width,
                                height: start.height + value.translation.height
                            )
                        }
                    }
                    .onEnded { value in
                        let dist = hypot(value.translation.width, value.translation.height)
                        if dist < 4 {
                            if let hit = hitTestNode(at: value.location, size: geo.size) {
                                selectedNodeID = hit.id
                                let isCmd = NSApp.currentEvent?.modifierFlags.contains(.command) == true
                                openGraphNode(hit, inBackground: isCmd)
                            }
                        } else if draggingNodeID != nil {
                            savePositionsIfWorkspaceValid()
                        }
                        draggingNodeID = nil
                        panDragStart = nil
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { mag in
                        zoomScale = min(3.5, max(0.18, zoomScale * mag))
                    }
            )
            .onTapGesture(count: 2) {
                if hitTestNode(at: .zero, size: geo.size) == nil {
                    fitGraphToCanvas()
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let hoveredID = hoveredNodeID,
                   let node = snapshot.nodes.first(where: { $0.id == hoveredID }) {
                    HStack(spacing: 6) {
                        Image(systemName: node.isUnresolved ? "questionmark.circle" : node.kind.systemImage)
                            .foregroundStyle(.secondary)
                        Text(node.relativePath)
                            .font(.caption.weight(.medium))
                        Text("· \(node.degree) link(s)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .modifier(GlassPanelModifier(reduceTransparency: reduceTransparency, cornerRadius: 999))
                    .padding(12)
                }
            }
        }
    }

    // MARK: - Glass Control Bar

    private var controlBar: some View {
        HStack(spacing: 8) {
            Picker("Scope", selection: $filters.isLocalMode) {
                Text("Global").tag(false)
                Text("Local").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 132)

            if filters.isLocalMode {
                HStack(spacing: 4) {
                    Text("Depth \(filters.localDepth)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Stepper("", value: $filters.localDepth, in: 1...3)
                        .labelsHidden()
                        .controlSize(.small)
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Filter notes…", text: $filters.searchQuery)
                    .textFieldStyle(.plain)
                    .frame(width: 120)
                    .font(.caption)
                if !filters.searchQuery.isEmpty {
                    Button {
                        filters.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: Capsule())

            Button {
                isFiltersPopoverPresented.toggle()
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 13))
            }
            .buttonStyle(.borderless)
            .help("Graph Filters")
            .popover(isPresented: $isFiltersPopoverPresented) {
                filtersPopover
            }

            Button {
                fitGraphToCanvas()
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help("Fit All Nodes")

            Button {
                isVoiceOverTableMode.toggle()
            } label: {
                Image(systemName: isVoiceOverTableMode ? "circle.hexagongrid" : "list.bullet")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isVoiceOverTableMode ? "Switch to Visual Graph" : "Switch to Accessible Table")
            .help(isVoiceOverTableMode ? "Visual Graph" : "Accessible List View")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .modifier(GlassPanelModifier(reduceTransparency: reduceTransparency, cornerRadius: 999))
    }

    private var filtersPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Graph Filters")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Toggle("Show Orphans", isOn: $filters.showOrphans)
            Toggle("Show Attachments", isOn: $filters.showAttachments)
            Toggle("Show Unresolved Links", isOn: $filters.showUnresolved)

            if !snapshot.availableTopFolders.isEmpty {
                Divider()
                Text("Folders")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(snapshot.availableTopFolders, id: \.self) { folder in
                    Toggle(folder, isOn: Binding(
                        get: { !filters.excludedFolders.contains(folder) },
                        set: { include in
                            if include { filters.excludedFolders.remove(folder) }
                            else { filters.excludedFolders.insert(folder) }
                        }
                    ))
                }
            }
        }
        .padding(12)
        .frame(minWidth: 210)
    }

    private var accessibleGraphList: some View {
        List(snapshot.nodes, selection: $selectedNodeID) { node in
            HStack {
                Image(systemName: node.isUnresolved ? "questionmark.circle" : node.kind.systemImage)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading) {
                    Text(node.label)
                        .font(.body)
                    Text(node.relativePath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(node.degree) links")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                selectedNodeID = node.id
                let isCmd = NSApp.currentEvent?.modifierFlags.contains(.command) == true
                openGraphNode(node, inBackground: isCmd)
            }
        }
        .padding(.top, 52)
    }

    // MARK: - Simulation & Navigation

    private func rebuildAndSimulate(fitAfter: Bool) {
        simulationTask?.cancel()
        guard let index = session.activeLinkIndex else {
            snapshot = WorkspaceGraphSnapshot()
            isSettled = true
            return
        }
        let saved = GraphLayoutEngine.loadSavedPositions(for: session.workspace.id)
        let built = GraphLayoutEngine.buildSnapshot(
            index: index,
            filters: filters,
            localCenterURL: activeNoteURL,
            savedPositions: saved
        )
        snapshot = built
        if fitAfter {
            fitGraphToCanvas()
        }
        if built.isSettled || built.nodes.count <= 1 {
            isSettled = true
            return
        }

        isSettled = false
        let nodesSnapshot = built.nodes
        let edgesSnapshot = built.edges
        let wsID = session.workspace.id
        let stepLimit = reduceMotion ? 160 : 28

        simulationTask = Task { @MainActor in
            var currentNodes = nodesSnapshot
            let maxRounds = reduceMotion ? 1 : 8
            for _ in 0..<maxRounds {
                guard !Task.isCancelled else { return }
                let nodesInput = currentNodes
                let next = await Task.detached(priority: .utility) { [nodesInput, edgesSnapshot, stepLimit] in
                    GraphLayoutEngine.simulate(nodes: nodesInput, edges: edgesSnapshot, maxIterations: stepLimit)
                }.value
                guard !Task.isCancelled else { return }
                currentNodes = next.nodes
                self.snapshot.nodes = next.nodes
                if next.isSettled {
                    break
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
            self.isSettled = true
            self.snapshot.isSettled = true
            GraphLayoutEngine.savePositions(currentNodes, for: wsID)
            if fitAfter {
                self.fitGraphToCanvas()
            }
        }
    }

    private func savePositionsIfWorkspaceValid() {
        guard !snapshot.nodes.isEmpty else { return }
        GraphLayoutEngine.savePositions(snapshot.nodes, for: session.workspace.id)
    }

    private func fitGraphToCanvas() {
        guard !snapshot.nodes.isEmpty else {
            panOffset = .zero
            zoomScale = 1.0
            return
        }
        let xs = snapshot.nodes.map(\.position.x)
        let ys = snapshot.nodes.map(\.position.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return }
        let spanW = max(80, maxX - minX + 120)
        let spanH = max(80, maxY - minY + 120)
        let midX = (minX + maxX) / 2
        let midY = (minY + maxY) / 2
        let scaleX = max(120, canvasSize.width - 80) / spanW
        let scaleY = max(120, canvasSize.height - 100) / spanH
        zoomScale = min(2.0, max(0.25, min(scaleX, scaleY)))
        panOffset = CGSize(width: -midX * zoomScale, height: -midY * zoomScale)
    }

    private func screenToWorld(_ pt: CGPoint, size: CGSize) -> CGPoint {
        let center = CGPoint(x: size.width / 2 + panOffset.width, y: size.height / 2 + panOffset.height)
        return CGPoint(x: (pt.x - center.x) / zoomScale, y: (pt.y - center.y) / zoomScale)
    }

    private func hitTestNode(at pt: CGPoint, size: CGSize) -> GraphNode? {
        let world = screenToWorld(pt, size: size)
        let hitRadius = 18.0 / zoomScale
        return snapshot.nodes.reversed().first { node in
            hypot(node.position.x - world.x, node.position.y - world.y) <= hitRadius
        }
    }

    private func buildAdjacencyMap() -> [String: Set<String>] {
        var map: [String: Set<String>] = [:]
        for edge in snapshot.edges {
            map[edge.sourceID, default: []].insert(edge.targetID)
            map[edge.targetID, default: []].insert(edge.sourceID)
        }
        return map
    }

    private func stepNeighbor(direction: Int) {
        guard !snapshot.nodes.isEmpty else { return }
        let ordered = snapshot.nodes.map(\.id)
        if let current = selectedNodeID, let idx = ordered.firstIndex(of: current) {
            let next = (idx + direction + ordered.count) % ordered.count
            selectedNodeID = ordered[next]
        } else {
            selectedNodeID = ordered.first
        }
    }

    private func openSelectedNode() {
        guard let selectedNodeID,
              let node = snapshot.nodes.first(where: { $0.id == selectedNodeID }) else { return }
        openGraphNode(node, inBackground: false)
    }

    private func openGraphNode(_ node: GraphNode, inBackground: Bool) {
        session.openGraphNode(node, inBackground: inBackground)
    }
}

private struct GlassPanelModifier: ViewModifier {
    let reduceTransparency: Bool
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(nsColor: AppSurfaceColors.sidePanelBackground), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                )
        } else {
            content
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}
