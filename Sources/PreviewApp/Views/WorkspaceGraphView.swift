import AppKit
import PreviewCore
import SwiftUI

struct WorkspaceGraphView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppCoordinator.self) private var coordinator

    @Bindable var session: WorkspaceSessionController

    @State private var filters = GraphFilterOptions()
    @State private var controller = WorkspaceGraphController()
    @State private var isVoiceOverTableMode = false
    @State private var isFiltersPopoverPresented = false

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
        .background(backgroundColor)
        .focusable()
        .onKeyPress(.leftArrow) { controller.stepNeighbor(direction: -1); return .handled }
        .onKeyPress(.rightArrow) { controller.stepNeighbor(direction: 1); return .handled }
        .onKeyPress(.upArrow) { controller.stepNeighbor(direction: -1); return .handled }
        .onKeyPress(.downArrow) { controller.stepNeighbor(direction: 1); return .handled }
        .onKeyPress(.return) { openSelectedNode(); return .handled }
        .onKeyPress(.escape) {
            guard controller.selectedNodeID != nil else { return .ignored }
            controller.clearSelection(reduceMotion: reduceMotion)
            return .handled
        }
        .onAppear {
            controller.setReduceMotion(reduceMotion)
            controller.setVisibility(viewVisible: true)
            rebuild(fitAfter: true)
        }
        .onChange(of: reduceMotion) { _, newValue in
            controller.setReduceMotion(newValue)
        }
        .onDisappear {
            controller.setVisibility(viewVisible: false)
            controller.stopSimulation()
            controller.savePositions()
        }
        .onChange(of: session.activeLinkIndex?.indexRevision ?? 0) { _, _ in
            rebuild(fitAfter: false)
        }
        .onChange(of: filters) { _, _ in
            rebuild(fitAfter: filters.isLocalMode)
        }
        .onChange(of: session.uiState.activeTabID) { _, _ in
            if session.activeTab?.kind == .graph {
                if filters.isLocalMode {
                    rebuild(fitAfter: true)
                } else {
                    controller.triggerOpeningWave(reduceMotion: reduceMotion)
                    controller.frameRevision &+= 1
                }
            } else if filters.isLocalMode {
                rebuild(fitAfter: true)
            } else {
                controller.frameRevision &+= 1
            }
        }
    }

    // MARK: - Palette

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var backgroundColor: Color {
        isDark
            ? Color(red: 0.059, green: 0.059, blue: 0.071) // #0f0f12
            : Color(red: 0.965, green: 0.961, blue: 0.949) // #f6f5f2
    }

    private var vignetteCenterColor: Color {
        Color(red: 0.105, green: 0.108, blue: 0.145)
    }

    private var defaultNodeColor: Color {
        isDark
            ? Color(red: 0.545, green: 0.561, blue: 0.910) // #8b8fe8
            : Color(red: 0.306, green: 0.322, blue: 0.639) // #4e52a3
    }

    private var accentColorValue: Color {
        isDark
            ? Color(red: 0.831, green: 0.686, blue: 0.216) // #d4af37
            : Color(red: 0.722, green: 0.573, blue: 0.118) // #b8921e
    }

    private var attachmentNodeColor: Color {
        isDark
            ? Color(red: 0.769, green: 0.545, blue: 0.388)
            : Color(red: 0.604, green: 0.388, blue: 0.235)
    }

    private var edgeDefaultColor: Color {
        isDark
            ? Color(red: 0.486, green: 0.502, blue: 0.651)
            : Color(red: 0.463, green: 0.478, blue: 0.600)
    }

    // MARK: - Canvas Rendering

    private var graphCanvas: some View {
        let query = filters.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hoveredID = controller.hoveredNodeID
        let hoveredScreenPt = controller.hoveredScreenPoint
        let nodes = controller.snapshot.nodes

        return GeometryReader { geo in
            ZStack {
                GraphCanvasLayer(
                    controller: controller,
                    query: query,
                    activeID: activeNoteID,
                    isDark: isDark,
                    reduceMotion: reduceMotion
                )
                .allowsHitTesting(false)

                GraphInteractionOverlay(
                    controller: controller,
                    reduceMotion: reduceMotion,
                    onOpenNode: { node, inBackground in
                        controller.selectedNodeID = node.id
                        openGraphNode(node, inBackground: inBackground)
                    },
                    onPositionsNeedSave: {
                        controller.savePositions()
                    }
                )
            }
            .contentShape(Rectangle())
            .onAppear { controller.canvasSize = geo.size }
            .onChange(of: geo.size) { _, newSize in controller.canvasSize = newSize }
            .overlay(alignment: .topLeading) {
                if let hoveredID,
                   let pt = hoveredScreenPt,
                   let node = nodes.first(where: { $0.id == hoveredID }) {
                    hoverTooltip(for: node, near: pt, in: geo.size)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let hoveredID,
                   let node = nodes.first(where: { $0.id == hoveredID }) {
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
                    .allowsHitTesting(false)
                }
            }
        }
    }

    @ViewBuilder
    private func hoverTooltip(for node: GraphNode, near screenPoint: CGPoint, in size: CGSize) -> some View {
        let clampedX = min(max(110, screenPoint.x), max(110, size.width - 110))
        let clampedY = max(68, screenPoint.y - 26)
        Text(verbatim: node.label)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(isDark ? Color.white : Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .modifier(GlassPanelModifier(reduceTransparency: reduceTransparency, cornerRadius: 8))
            .position(x: clampedX, y: clampedY)
    }

    // MARK: - Glass Control Bar

    private var controlBar: some View {
        HStack(spacing: 8) {
            Picker("Scope", selection: $filters.isLocalMode) {
                Text("Global").tag(false)
                Text("Local").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel("Scope")

            if filters.isLocalMode {
                HStack(spacing: 4) {
                    Text("Depth \(filters.localDepth)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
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
            .controlSize(.small)
            .help("Graph Filters")
            .popover(isPresented: $isFiltersPopoverPresented) {
                filtersPopover
            }

            Button {
                controller.fitGraphToCanvas(animated: !reduceMotion, reduceMotion: reduceMotion)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .help("Fit All Nodes")

            Button {
                isVoiceOverTableMode.toggle()
            } label: {
                Image(systemName: isVoiceOverTableMode ? "circle.hexagongrid" : "list.bullet")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .accessibilityLabel(isVoiceOverTableMode ? "Switch to Visual Graph" : "Switch to Accessible Table")
            .help(isVoiceOverTableMode ? "Visual Graph" : "Accessible List View")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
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

            if !controller.snapshot.availableTopFolders.isEmpty {
                Divider()
                Text("Folders")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(controller.snapshot.availableTopFolders, id: \.self) { folder in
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
        List(controller.snapshot.nodes, selection: $controller.selectedNodeID) { node in
            HStack {
                Image(systemName: node.isUnresolved ? "questionmark.circle" : node.kind.systemImage)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading) {
                    Text(verbatim: node.label)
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
                controller.selectedNodeID = node.id
                let isCmd = NSApp != nil && NSApp.currentEvent?.modifierFlags.contains(.command) == true
                openGraphNode(node, inBackground: isCmd)
            }
        }
        .padding(.top, 52)
    }

    // MARK: - Helpers

    private func rebuild(fitAfter: Bool) {
        controller.rebuild(
            index: session.activeLinkIndex,
            workspaceID: session.workspace.id,
            filters: filters,
            localCenterURL: activeNoteURL,
            reduceMotion: reduceMotion,
            fitAfter: fitAfter
        )
    }

    private func openSelectedNode() {
        guard let selectedID = controller.selectedNodeID,
              let node = controller.snapshot.nodes.first(where: { $0.id == selectedID }) else { return }
        openGraphNode(node, inBackground: false)
    }

    private func openGraphNode(_ node: GraphNode, inBackground: Bool) {
        session.openGraphNode(node, inBackground: inBackground)
    }
}

private struct GraphCanvasLayer: View {
    let controller: WorkspaceGraphController
    let query: String
    let activeID: String?
    let isDark: Bool
    let reduceMotion: Bool

    var body: some View {
        let isAnimating = controller.needsAnimationFrames
        let rev = controller.frameRevision
        if isAnimating {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                GraphRenderCanvas(
                    controller: controller,
                    query: query,
                    activeID: activeID,
                    isDark: isDark,
                    reduceMotion: reduceMotion,
                    now: timeline.date.timeIntervalSinceReferenceDate,
                    frameRevision: rev
                )
            }
        } else {
            GraphRenderCanvas(
                controller: controller,
                query: query,
                activeID: activeID,
                isDark: isDark,
                reduceMotion: reduceMotion,
                now: Date.timeIntervalSinceReferenceDate,
                frameRevision: rev
            )
        }
    }
}

private struct GraphRenderCanvas: View {
    let controller: WorkspaceGraphController
    let query: String
    let activeID: String?
    let isDark: Bool
    let reduceMotion: Bool
    let now: TimeInterval
    let frameRevision: UInt64

    private var backgroundColor: Color {
        isDark
            ? Color(red: 0.059, green: 0.059, blue: 0.071)
            : Color(red: 0.965, green: 0.961, blue: 0.949)
    }

    private var vignetteCenterColor: Color {
        Color(red: 0.105, green: 0.108, blue: 0.145)
    }

    private var defaultNodeColor: Color {
        isDark
            ? Color(red: 0.545, green: 0.561, blue: 0.910)
            : Color(red: 0.306, green: 0.322, blue: 0.639)
    }

    private var accentColorValue: Color {
        isDark
            ? Color(red: 0.831, green: 0.686, blue: 0.216)
            : Color(red: 0.722, green: 0.573, blue: 0.118)
    }

    private var attachmentNodeColor: Color {
        isDark
            ? Color(red: 0.769, green: 0.545, blue: 0.388)
            : Color(red: 0.604, green: 0.388, blue: 0.235)
    }

    private var edgeDefaultColor: Color {
        isDark
            ? Color(red: 0.486, green: 0.502, blue: 0.651)
            : Color(red: 0.463, green: 0.478, blue: 0.600)
    }

    var body: some View {
        let _ = frameRevision
        let focusedID = controller.focusedID
        let focusNeighbors = focusedID.map { controller.adjacency[$0, default: []].union([$0]) }
        let nodes = controller.snapshot.nodes
        let edges = controller.snapshot.edges
        let radii = controller.radii
        let topDegreeIDs = controller.topDegreeIDs
        let nodeIndexByID = controller.nodeIndexByID
        let hoveredID = controller.hoveredNodeID

        Canvas { ctx, size in
            let draggedID = controller.draggingNodeID
            controller.animator.advance(
                to: now,
                canvasSize: size,
                nodeCount: nodes.count,
                edgeCount: edges.count,
                hoveredID: hoveredID,
                draggedID: draggedID,
                hoveredOrFocusedID: focusedID,
                focusNeighbors: focusNeighbors,
                nodes: nodes,
                edges: edges,
                reduceMotion: reduceMotion
            )
            controller.syncIdleStateIfNeeded()

            drawBackground(in: &ctx, size: size)

            let pan = controller.animator.panOffset
            let zoom = controller.animator.zoomScale
            let center = CGPoint(x: size.width * 0.5 + pan.width, y: size.height * 0.5 + pan.height)
            let positions = controller.animator.displayPositions
            let cursorOffsets = controller.animator.cursorOffsets
            let nodeCount = min(nodes.count, positions.count)
            let allowGlow = isDark && nodeCount <= 2000
            let allowAmbient = !reduceMotion && nodeCount <= 1500
            let bloomAmbientScale = controller.animator.openingBloomPending
                ? min(1.0, controller.animator.openingBloomElapsed / 0.45)
                : 1.0

            func toScreen(_ world: CGPoint) -> CGPoint {
                CGPoint(x: center.x + world.x * zoom, y: center.y + world.y * zoom)
            }

            @MainActor func animatedPosition(at index: Int) -> CGPoint {
                var result = controller.animator.bloomTransform(
                    positions[index],
                    index: index,
                    reduceMotion: reduceMotion
                ).point
                if allowAmbient {
                    let weight = (index < controller.animator.nodeAmbientWeight.count
                        ? controller.animator.nodeAmbientWeight[index]
                        : 1.0) * bloomAmbientScale
                    let drift = controller.animator.ambientOffset(
                        for: index,
                        at: now,
                        zoom: zoom,
                        weight: weight,
                        reduceMotion: false
                    )
                    result.x += drift.x
                    result.y += drift.y
                }
                if !reduceMotion && index < cursorOffsets.count {
                    result.x += cursorOffsets[index].x
                    result.y += cursorOffsets[index].y
                }
                return result
            }

            // 1. Edges
            let edgeBaseOpacity = isDark ? 0.25 : 0.22
            for (edgeIdx, edge) in edges.enumerated() {
                guard let idxA = nodeIndexByID[edge.sourceID],
                      let idxB = nodeIndexByID[edge.targetID],
                      idxA < nodeCount, idxB < nodeCount else { continue }
                let s1 = toScreen(animatedPosition(at: idxA))
                let s2 = toScreen(animatedPosition(at: idxB))

                if max(s1.x, s2.x) < -40 || min(s1.x, s2.x) > size.width + 40
                    || max(s1.y, s2.y) < -40 || min(s1.y, s2.y) > size.height + 40 {
                    continue
                }

                let blend = edgeIdx < controller.animator.edgeHighlightBlend.count
                    ? controller.animator.edgeHighlightBlend[edgeIdx]
                    : 0.0
                let alphaA = idxA < controller.animator.nodeFocusAlpha.count ? controller.animator.nodeFocusAlpha[idxA] : 1.0
                let alphaB = idxB < controller.animator.nodeFocusAlpha.count ? controller.animator.nodeFocusAlpha[idxB] : 1.0
                let focusWeight = min(alphaA, alphaB)
                let dimmedBase = edgeBaseOpacity * focusWeight
                let finalOpacity = dimmedBase + (0.70 - dimmedBase) * blend
                let color = blendedEdgeColor(blend: blend)

                var path = Path()
                path.move(to: s1)
                path.addLine(to: s2)
                ctx.stroke(path, with: .color(color.opacity(finalOpacity)), lineWidth: 1.0 + 0.4 * blend)
            }

            // 2. Exiting nodes (250 ms fade + scale out)
            for exiting in controller.animator.exitingNodes {
                let progress = min(1.0, max(0.0, (now - exiting.startTime) / 0.25))
                let fade = 1.0 - progress
                let scale = 1.0 - 0.5 * progress
                let r = max(2.0, exiting.radius * scale * zoomScaleFactor(zoom))
                let pt = toScreen(exiting.position)
                let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                let color = exiting.isUnresolved
                    ? defaultNodeColor.opacity(0.40 * fade)
                    : (exiting.kind != .markdown ? attachmentNodeColor : defaultNodeColor).opacity(fade)
                if exiting.isUnresolved {
                    ctx.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: 1.2)
                } else {
                    ctx.fill(Path(ellipseIn: rect), with: .color(color))
                }
            }

            // 3. Nodes & label candidates
            struct LabelCandidate {
                let priority: Int
                let degree: Int
                let label: String
                let screenPt: CGPoint
                let radius: CGFloat
                let isHovered: Bool
                let opacity: Double
            }
            var labelCandidates: [LabelCandidate] = []
            let labelCap = nodeCount > 2000 ? 120 : 300
            labelCandidates.reserveCapacity(min(nodeCount, labelCap))

            let radiusScale = zoomScaleFactor(zoom)
            let zoomLabelAlpha = controller.animator.zoomLabelAlpha

            for i in 0..<nodeCount {
                let node = nodes[i]
                let bloom = controller.animator.bloomTransform(positions[i], index: i, reduceMotion: reduceMotion)
                let screenPt = toScreen(animatedPosition(at: i))
                let baseRadius = i < radii.count ? radii[i] : GraphLayoutEngine.nodeRadius(forDegree: node.degree)

                let birthScale: Double
                let birthFade: Double
                if !reduceMotion, i < controller.animator.nodeBirthTimes.count, controller.animator.nodeBirthTimes[i] > 0 {
                    let t = min(1.0, max(0.0, (now - controller.animator.nodeBirthTimes[i]) / 0.25))
                    let eased = 1.0 - pow(1.0 - t, 3.0)
                    birthScale = 0.35 + 0.65 * eased
                    birthFade = eased
                } else {
                    birthScale = 1.0
                    birthFade = 1.0
                }

                let screenRadius = max(2.2, baseRadius * radiusScale * birthScale * bloom.scale)
                let haloRadius = screenRadius * ((node.id == activeID || node.id == hoveredID) ? 3.2 : 2.5)
                if screenPt.x + haloRadius < 0 || screenPt.x - haloRadius > size.width
                    || screenPt.y + haloRadius < 0 || screenPt.y - haloRadius > size.height {
                    continue
                }

                let focusAlpha = i < controller.animator.nodeFocusAlpha.count ? controller.animator.nodeFocusAlpha[i] : 1.0
                let matchesSearch = !query.isEmpty && (
                    node.label.lowercased().contains(query) || node.relativePath.lowercased().contains(query)
                )
                let isSearchDimmed = !query.isEmpty && !matchesSearch
                let effectiveAlpha = focusAlpha * birthFade * bloom.alpha * (isSearchDimmed ? 0.18 : 1.0)

                let isHovered = (node.id == hoveredID)
                let isFocused = (node.id == focusedID)
                let isActiveDoc = (node.id == activeID)

                let fillColor: Color
                if isActiveDoc || isFocused || matchesSearch {
                    fillColor = accentColorValue
                } else if node.isUnresolved {
                    fillColor = defaultNodeColor
                } else if node.kind != .markdown {
                    fillColor = attachmentNodeColor
                } else {
                    fillColor = defaultNodeColor
                }

                // Soft radial glow halo (dark mode, <= 2,000 nodes)
                if allowGlow && !node.isUnresolved && effectiveAlpha > 0.04 {
                    let haloOpacity = (isActiveDoc || isHovered ? 0.42 : 0.25) * effectiveAlpha
                    let haloRect = CGRect(
                        x: screenPt.x - haloRadius,
                        y: screenPt.y - haloRadius,
                        width: haloRadius * 2,
                        height: haloRadius * 2
                    )
                    let gradient = Gradient(stops: [
                        .init(color: fillColor.opacity(haloOpacity), location: 0.0),
                        .init(color: fillColor.opacity(haloOpacity * 0.35), location: 0.45),
                        .init(color: fillColor.opacity(0.0), location: 1.0)
                    ])
                    ctx.fill(
                        Path(ellipseIn: haloRect),
                        with: .radialGradient(
                            gradient,
                            center: screenPt,
                            startRadius: screenRadius * 0.35,
                            endRadius: haloRadius
                        )
                    )
                }

                let circleRect = CGRect(
                    x: screenPt.x - screenRadius,
                    y: screenPt.y - screenRadius,
                    width: screenRadius * 2,
                    height: screenRadius * 2
                )
                let circle = Path(ellipseIn: circleRect)
                if node.isUnresolved {
                    ctx.stroke(
                        circle,
                        with: .color(fillColor.opacity(0.40 * effectiveAlpha)),
                        lineWidth: 1.25
                    )
                } else {
                    ctx.fill(circle, with: .color(fillColor.opacity(effectiveAlpha)))
                }

                if isActiveDoc || isFocused || matchesSearch {
                    let ringRect = circleRect.insetBy(dx: -3.0, dy: -3.0)
                    ctx.stroke(
                        Path(ellipseIn: ringRect),
                        with: .color(accentColorValue.opacity(max(0.55, effectiveAlpha) * 0.85)),
                        lineWidth: isActiveDoc ? 1.8 : 1.5
                    )
                }

                // Collect label candidates respecting small-graph always-show (<= 150), zoom threshold (>= 0.25x), top 10% hubs, and >2,000 cap
                let isTopHub = topDegreeIDs.contains(node.id)
                let alwaysShow = isHovered || isFocused || isActiveDoc || matchesSearch || isTopHub
                let zoomShow = (nodeCount <= 150 || (nodeCount <= 2000 && zoomLabelAlpha > 0.02)) && !isSearchDimmed
                if alwaysShow || zoomShow {
                    let labelOpacity = alwaysShow
                        ? effectiveAlpha
                        : (nodeCount <= 150 ? effectiveAlpha : effectiveAlpha * zoomLabelAlpha)
                    if labelOpacity > 0.02 {
                        let priority: Int
                        if isHovered { priority = 4 }
                        else if isActiveDoc { priority = 3 }
                        else if isFocused || matchesSearch { priority = 2 }
                        else if isTopHub { priority = 1 }
                        else { priority = 0 }
                        labelCandidates.append(.init(
                            priority: priority,
                            degree: node.degree,
                            label: node.label,
                            screenPt: screenPt,
                            radius: screenRadius,
                            isHovered: isHovered || isFocused,
                            opacity: labelOpacity
                        ))
                    }
                }
            }

            // 4. Labels with multi-slot collision avoidance
            if !labelCandidates.isEmpty {
                labelCandidates.sort { lhs, rhs in
                    if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                    return lhs.degree > rhs.degree
                }
                var occupiedRects: [CGRect] = []
                occupiedRects.reserveCapacity(min(labelCandidates.count, 160))

                for candidate in labelCandidates {
                    let truncated = truncateLabel(candidate.label)
                    let baseTextOpacity = candidate.isHovered ? 1.0 : (isDark ? 0.70 : 0.74)
                    let textColor: Color = isDark
                        ? Color.white.opacity(baseTextOpacity * candidate.opacity)
                        : Color(red: 0.12, green: 0.12, blue: 0.16).opacity(baseTextOpacity * candidate.opacity)
                    let text = Text(verbatim: truncated)
                        .font(.system(size: 11, weight: candidate.isHovered ? .semibold : .regular, design: .rounded))
                        .foregroundStyle(textColor)
                    let resolved = ctx.resolve(text)
                    let textSize = resolved.measure(in: CGSize(width: 240, height: 32))
                    guard let placement = GraphLabelPlacer.placeLabel(
                        around: candidate.screenPt,
                        radius: candidate.radius,
                        textSize: textSize,
                        occupiedRects: occupiedRects,
                        allowOverlapFallback: nodeCount <= 150 || candidate.priority >= 2
                    ) else {
                        continue
                    }
                    occupiedRects.append(placement.rect)
                    ctx.draw(resolved, at: placement.anchor, anchor: .center)
                }
            }
        }
    }

    private func drawBackground(in ctx: inout GraphicsContext, size: CGSize) {
        let fullRect = CGRect(origin: .zero, size: size)
        ctx.fill(Path(fullRect), with: .color(backgroundColor))
        guard isDark else { return }
        let radius = max(size.width, size.height) * 0.78
        let vignette = Gradient(stops: [
            .init(color: vignetteCenterColor.opacity(0.65), location: 0.0),
            .init(color: vignetteCenterColor.opacity(0.20), location: 0.50),
            .init(color: backgroundColor.opacity(0.0), location: 1.0)
        ])
        ctx.fill(
            Path(fullRect),
            with: .radialGradient(
                vignette,
                center: CGPoint(x: size.width * 0.5, y: size.height * 0.5),
                startRadius: 0,
                endRadius: max(100, radius)
            )
        )
    }

    private func zoomScaleFactor(_ zoom: CGFloat) -> CGFloat {
        max(0.55, min(1.85, zoom))
    }

    private func blendedEdgeColor(blend: Double) -> Color {
        if blend <= 0.01 { return edgeDefaultColor }
        if blend >= 0.99 { return accentColorValue }
        let r1: Double = isDark ? 0.486 : 0.463
        let g1: Double = isDark ? 0.502 : 0.478
        let b1: Double = isDark ? 0.651 : 0.600
        let r2: Double = isDark ? 0.831 : 0.722
        let g2: Double = isDark ? 0.686 : 0.573
        let b2: Double = isDark ? 0.216 : 0.118
        return Color(
            red: r1 + (r2 - r1) * blend,
            green: g1 + (g2 - g1) * blend,
            blue: b1 + (b2 - b1) * blend
        )
    }

    private func truncateLabel(_ text: String) -> String {
        let maxChars = 22
        guard text.count > maxChars else { return text }
        return String(text.prefix(maxChars - 1)) + "…"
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
