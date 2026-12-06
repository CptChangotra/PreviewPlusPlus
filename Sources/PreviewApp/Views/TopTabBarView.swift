import PreviewCore
import SwiftUI

/// Chrome-style protruding tab shape: rounded at the top, flaring outward smoothly onto the bottom seam.
struct ChromeTabShape: Shape {
    var topRadius: CGFloat = 9
    var flareRadius: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let flare = min(flareRadius, max(2, w * 0.14))
        let topR = min(topRadius, max(2, (w - flare * 2) * 0.35), h * 0.45)

        var path = Path()
        path.move(to: CGPoint(x: 0, y: h))
        path.addQuadCurve(
            to: CGPoint(x: flare, y: h - flare),
            control: CGPoint(x: flare, y: h)
        )
        path.addLine(to: CGPoint(x: flare, y: topR))
        path.addQuadCurve(
            to: CGPoint(x: flare + topR, y: 0),
            control: CGPoint(x: flare, y: 0)
        )
        path.addLine(to: CGPoint(x: w - flare - topR, y: 0))
        path.addQuadCurve(
            to: CGPoint(x: w - flare, y: topR),
            control: CGPoint(x: w - flare, y: 0)
        )
        path.addLine(to: CGPoint(x: w - flare, y: h - flare))
        path.addQuadCurve(
            to: CGPoint(x: w, y: h),
            control: CGPoint(x: w - flare, y: h)
        )
        path.closeSubpath()
        return path
    }
}

/// Top + side outline only (omitting the bottom seam) so the active Chrome tab blends into the canvas.
struct ChromeTabOutlineShape: Shape {
    var topRadius: CGFloat = 9
    var flareRadius: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let flare = min(flareRadius, max(2, w * 0.14))
        let topR = min(topRadius, max(2, (w - flare * 2) * 0.35), h * 0.45)

        var path = Path()
        path.move(to: CGPoint(x: 0, y: h))
        path.addQuadCurve(
            to: CGPoint(x: flare, y: h - flare),
            control: CGPoint(x: flare, y: h)
        )
        path.addLine(to: CGPoint(x: flare, y: topR))
        path.addQuadCurve(
            to: CGPoint(x: flare + topR, y: 0),
            control: CGPoint(x: flare, y: 0)
        )
        path.addLine(to: CGPoint(x: w - flare - topR, y: 0))
        path.addQuadCurve(
            to: CGPoint(x: w - flare, y: topR),
            control: CGPoint(x: w - flare, y: 0)
        )
        path.addLine(to: CGPoint(x: w - flare, y: h - flare))
        path.addQuadCurve(
            to: CGPoint(x: w, y: h),
            control: CGPoint(x: w - flare, y: h)
        )
        return path
    }
}

/// Top title bar with vertically centered traffic lights & workspace pill and Chrome-style protruding tabs.
struct TopTabBarView: View {
    static let barHeight: CGFloat = 42
    static let standardTabWidth: CGFloat = 216
    static let splitSlotInnerPadding: CGFloat = 8
    static let splitSlotInnerGap: CGFloat = 3

    static func splitSubTabWidth(forPaneCount count: Int, slotWidth: CGFloat = standardTabWidth) -> CGFloat {
        guard count > 1 else { return slotWidth }
        let n = CGFloat(count)
        let totalBuffer = (splitSlotInnerPadding * 2) + (splitSlotInnerGap * (n - 1))
        return max(44, (slotWidth - totalBuffer) / n)
    }

    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController

    var showHorizontalTabs = true
    var onRequestNewWorkspace: () -> Void

    @State private var hoveredTabID: UUID?
    @State private var hoveredPaneID: UUID?
    @State private var isHoveringTabStrip = false

    var body: some View {
        GeometryReader { geometry in
            bar(availableWidth: geometry.size.width)
        }
        .frame(height: Self.barHeight)
    }

    private func bar(availableWidth: CGFloat) -> some View {
        let entries = showHorizontalTabs ? buildTabBarEntries() : []
        let slotCapacity = max(0, availableWidth - 350)
        let tabWidth = max(104, min(Self.standardTabWidth, slotCapacity / CGFloat(max(1, entries.count)) + 9))
        let stripWidth = entries.reduce(CGFloat.zero) { total, entry in
            total + entry.width(tabWidth: tabWidth) - 9
        }
        let overflow = showHorizontalTabs && stripWidth > slotCapacity
        return ZStack(alignment: .bottom) {
            // Subtle titlebar track + bottom seam behind tabs; active Chrome tab paints over the seam.
            Rectangle()
                .fill(Color(nsColor: AppSurfaceColors.middleCanvasBackground))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 1)
                }

            HStack(alignment: .center, spacing: 8) {
                // Exact clearance for traffic lights (or shifted left to traffic-light origin in fullscreen)
                Spacer().frame(width: session.isFullScreen ? 12 : 78)

                workspaceMenuPill
                    .frame(maxHeight: .infinity, alignment: .center)
                    .onHover { hovering in
                        setTitlebarHover("workspace-pill", hovering: hovering)
                    }

                Divider()
                    .frame(height: 16)
                    .opacity(0.4)

                // Chrome-style protruding tabs (or subdivided split-pane group) + quick-open '+' + hover 't.square'
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: entries.isEmpty ? 0 : 1) {
                        if !entries.isEmpty {
                            HStack(alignment: .bottom, spacing: -9) {
                                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                    switch entry {
                                    case .singleTab(let tab):
                                        let nextSingleTab: TabState? = {
                                            guard index + 1 < entries.count, case .singleTab(let next) = entries[index + 1] else { return nil }
                                            return next
                                        }()
                                        chromeTabItem(tab, nextSingleTab: nextSingleTab, width: tabWidth)
                                            .transition(
                                                .asymmetric(
                                                    insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .leading)),
                                                    removal: .opacity.combined(with: .scale(scale: 0.85, anchor: .leading))
                                                )
                                            )
                                    case .splitCluster(let groupID, let members):
                                        splitClusterTabItem(
                                            groupID: groupID, members: members,
                                            width: entry.width(tabWidth: tabWidth)
                                        )
                                            .transition(
                                                .asymmetric(
                                                    insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .leading)),
                                                    removal: .opacity.combined(with: .scale(scale: 0.85, anchor: .leading))
                                                )
                                            )
                                    }
                                }
                            }
                        }

                        HStack(alignment: .center, spacing: 5) {
                            Button {
                                session.isQuickOpenPresented = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24, alignment: .center)
                                    .background(Circle().fill(Color.primary.opacity(0.05)))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Search & Open Workspace File (⌘T)")

                            if session.activeGroup == nil && isHoveringTabStrip {
                                Button {
                                    session.requestNewGroup()
                                } label: {
                                    Image(systemName: "t.square")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24, height: 24, alignment: .center)
                                        .background(Circle().fill(Color.primary.opacity(0.06)))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .help("New Group")
                                .transition(.opacity.combined(with: .scale(scale: 0.85)))
                            }
                        }
                        .frame(height: session.tabs.isEmpty ? Self.barHeight : 34, alignment: .center)
                        .offset(y: session.tabs.isEmpty ? 0 : -1.5)
                        .padding(.leading, session.tabs.isEmpty ? 4 : 0)
                        .onHover { hovering in
                            setTitlebarHover("tab-actions", hovering: hovering)
                        }
                    }
                    .animation(.easeInOut(duration: 0.18), value: session.tabs.map(\.id))
                    .animation(.easeInOut(duration: 0.18), value: entries.map(\.id))
                    .padding(.horizontal, 4)
                    .frame(height: Self.barHeight, alignment: .bottom)
                }
                .frame(height: Self.barHeight, alignment: .bottom)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringTabStrip = hovering
                    }
                }

                Spacer(minLength: 8)

                if overflow {
                    Button {
                        session.selectSidebarSpace(.verticalTabs)
                    } label: {
                        Image(systemName: "rectangle.stack")
                    }
                    .buttonStyle(.borderless)
                    .help("Show all tabs in the left pane")
                    .accessibilityLabel("Show all tabs")
                }

                // Trailing utility controls vertically centered in the titlebar
                trailingControls
                    .frame(maxHeight: .infinity, alignment: .center)
                    .padding(.trailing, 10)
                    .onHover { hovering in
                        setTitlebarHover("trailing-controls", hovering: hovering)
                    }
            }
            .frame(height: Self.barHeight)
        }
        .frame(height: Self.barHeight)
    }

    private func setTitlebarHover(_ id: String, hovering: Bool) {
        if hovering {
            session.hoveredTitlebarItemIDs.insert(id)
        } else {
            session.hoveredTitlebarItemIDs.remove(id)
        }
    }

    private var trailingControls: some View {
        HStack(spacing: 4) {
            if session.activeTab?.kind == .pdf {
                Button {
                    session.isPDFSearchPresented.toggle()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(session.isPDFSearchPresented ? Color.accentColor : .secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .help("Find in PDF (⌘F)")
            }

            Button {
                session.splitFocusedPane()
            } label: {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 12.5))
                    .foregroundStyle(session.panes.count > 1 ? .primary : .secondary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .disabled(!session.canSplitFocusedPane)
            .help(Text(verbatim: "Split Pane with Another Open Tab (⌘\\)"))

            Button {
                session.toggleLeftSidebar()
            } label: {
                Image(systemName: "sidebar.leading")
                    .font(.system(size: 13))
                    .foregroundStyle(session.uiState.isLeftSidebarVisible ? .primary : .secondary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .help("Toggle Folder Pane (⌘B)")

            Button {
                session.toggleRightInspector()
            } label: {
                Image(systemName: "sidebar.trailing")
                    .font(.system(size: 13))
                    .foregroundStyle(session.uiState.isRightInspectorVisible ? .primary : .secondary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .help("Toggle Tools Pane (⌘⌥B)")
        }
    }

    private var workspaceMenuPill: some View {
        let wsNumber = session.isTemporaryWindow ? nil : coordinator.workspaceNumber(for: session.workspace.id)
        let pillColor = session.headerColor.swiftUIColor

        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                session.isWorkspaceSwitcherPresented.toggle()
            }
        } label: {
            HStack(alignment: .center, spacing: 5) {
                if let group = session.activeGroup {
                    if !group.isIndependent {
                        if let wsNumber {
                            Text("\(wsNumber)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Text(session.workspace.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(">>")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "t.square")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 14, height: 14, alignment: .center)
                    Text(group.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                } else {
                    if session.isTemporaryWindow {
                        Text("🪟")
                            .font(.system(size: 12))
                    } else if let wsNumber {
                        Text("\(wsNumber)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(pillColor.opacity(0.28), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Text("📚")
                            .font(.system(size: 12))
                    }
                    Text(session.workspace.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(
                pillColor.opacity(0.20),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(pillColor.opacity(0.85), lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Switch Workspace, Group, Folder, or Color")
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("workspaceWindow"))
        } action: { newFrame in
            session.workspacePillFrame = newFrame
        }
    }

    private enum TabBarEntry: Identifiable {
        case singleTab(TabState)
        case splitCluster(UUID, [TabState])

        var id: String {
            switch self {
            case .singleTab(let tab): "tab-\(tab.id.uuidString)"
            case .splitCluster(let groupID, _): "split-\(groupID.uuidString)"
            }
        }

        @MainActor
        func width(tabWidth: CGFloat) -> CGFloat {
            guard case .splitCluster(_, let members) = self else { return tabWidth }
            let count = CGFloat(members.count)
            let minimumWidth = 72 * count + splitSlotInnerGap * (count - 1) + 2 * splitSlotInnerPadding
            return max(tabWidth, minimumWidth)
        }
    }

    private func buildTabBarEntries() -> [TabBarEntry] {
        let groups = Dictionary(grouping: session.tabs.filter { $0.splitGroupID != nil }) { $0.splitGroupID }
        var seen: Set<UUID> = []
        return session.tabs.compactMap { tab in
            guard let groupID = tab.splitGroupID, let members = groups[groupID], members.count > 1 else {
                return .singleTab(tab)
            }
            return seen.insert(groupID).inserted ? .splitCluster(groupID, members) : nil
        }
    }

    private func splitClusterTabItem(groupID: UUID, members: [TabState], width: CGFloat) -> some View {
        let subWidth = Self.splitSubTabWidth(forPaneCount: members.count, slotWidth: width)
        let isActive = session.activeTab?.splitGroupID == groupID

        return ZStack {
            ChromeTabShape()
                .fill(isActive ? Color(nsColor: AppSurfaceColors.sidePanelBackground) : Color.primary.opacity(0.05))
                .overlay(
                    ChromeTabOutlineShape()
                        .stroke(Color.primary.opacity(0.11), lineWidth: 1)
                )

            HStack(spacing: Self.splitSlotInnerGap) {
                ForEach(members) { tab in
                    splitSubTab(tab, width: subWidth)
                }
            }
            .padding(.horizontal, Self.splitSlotInnerPadding)
            .offset(y: -1.5)
        }
        .frame(width: width, height: 34)
        .zIndex(isActive ? 2 : 0)
    }

    private func splitSubTab(_ tab: TabState, width: CGFloat) -> some View {
        let isFocused = session.uiState.activeTabID == tab.id
        let isHovered = hoveredPaneID == tab.id
        let isDirty = session.pdfDirtyTabs.contains(tab.id) || session.markdownDirtyTabs.contains(tab.id)

        return ZStack(alignment: .trailing) {
            Button {
                session.selectTab(tab.id)
            } label: {
                HStack(spacing: 4) {
                    FileTypeIconView(kind: tab.kind, url: tab.fileURL, size: 10.5, isDimmed: !isFocused)
                    Text(tab.title)
                        .font(.system(size: 11.5, weight: isFocused ? .semibold : .regular))
                        .foregroundStyle(isFocused ? .primary : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if isDirty {
                        Circle()
                            .fill(Color.secondary.opacity(0.75))
                            .frame(width: 4, height: 4)
                            .help("Unsaved changes")
                    }
                    Spacer().frame(width: 14)
                }
                .padding(.leading, 7)
                .padding(.trailing, 6)
                .frame(width: width, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isHovered ? Color.primary.opacity(0.07) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(
                            isFocused ? session.headerColor.swiftUIColor.opacity(0.55) : Color.primary.opacity(0.06),
                            lineWidth: isFocused ? 1 : 0.5
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(tab.title)

            Button {
                session.closeSplitPane(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 13, height: 13)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .opacity(isFocused || isHovered ? 0.85 : 0.45)
            .help("Close Pane from Split")
        }
        .onHover { hovering in
            hoveredPaneID = hovering ? tab.id : (hoveredPaneID == tab.id ? nil : hoveredPaneID)
            setTitlebarHover("split-pane-\(tab.id.uuidString)", hovering: hovering)
        }
        .onDisappear {
            if hoveredPaneID == tab.id { hoveredPaneID = nil }
            session.hoveredTitlebarItemIDs.remove("split-pane-\(tab.id.uuidString)")
        }
        .contextMenu {
            SplitTabMenuItems(session: session, tab: tab)
            Divider()
            Button("Close Tab", systemImage: "xmark") {
                session.requestCloseTab(tab.id)
            }
        }
    }

    private func chromeTabItem(_ tab: TabState, nextSingleTab: TabState?, width: CGFloat) -> some View {
        let isActive = session.uiState.activeTabID == tab.id
        let isHovered = hoveredTabID == tab.id
        let isDirty = session.pdfDirtyTabs.contains(tab.id) || session.markdownDirtyTabs.contains(tab.id)
        let tag = session.tag(for: tab.filePath)

        let nextIsActive = nextSingleTab?.id == session.uiState.activeTabID
        let nextIsHovered = nextSingleTab?.id == hoveredTabID
        let showTrailingSeparator = !isActive && !isHovered && !nextIsActive && !nextIsHovered && nextSingleTab != nil

        return ZStack(alignment: .trailing) {
            Button {
                session.selectTab(tab.id)
            } label: {
                HStack(spacing: 6) {
                    FileTypeIconView(
                        kind: tab.kind,
                        url: tab.fileURL,
                        size: 11.5,
                        isDimmed: !isActive
                    )

                    Text(tab.title)
                        .font(.system(size: 12, weight: isActive ? .medium : .regular))
                        .foregroundStyle(isActive ? .primary : .secondary)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    if tag != .none {
                        Circle()
                            .fill(tag.swiftUIColor)
                            .frame(width: 6, height: 6)
                            .help("Tag: \(tag.displayName)")
                    }

                    if isDirty {
                        Circle()
                            .fill(Color.secondary.opacity(0.75))
                            .frame(width: 5, height: 5)
                            .help("Unsaved changes")
                    }

                    // Spacer reserved for close button overlay
                    Spacer().frame(width: 15)
                }
                .padding(.leading, 13)
                .padding(.trailing, 10)
                .offset(y: -1.5)
                .frame(width: width, height: 34)
                .background(
                    Group {
                        if isActive {
                            ChromeTabShape()
                                .fill(Color(nsColor: AppSurfaceColors.sidePanelBackground))
                                .overlay(
                                    ChromeTabOutlineShape()
                                        .stroke(Color.primary.opacity(0.11), lineWidth: 1)
                                )
                        } else if isHovered {
                            ChromeTabShape()
                                .fill(Color.primary.opacity(0.06))
                        }
                    }
                )
                .contentShape(ChromeTabShape())
            }
            .buttonStyle(.plain)

            // Close button placed above the tab button so it never triggers tab selection
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    session.requestCloseTab(tab.id)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .background(
                        Circle().fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(isActive || isHovered ? 0.85 : 0.40)
            .offset(y: -1.5)
            .padding(.trailing, 12)

            if showTrailingSeparator {
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 1, height: 15)
                    .padding(.trailing, 4)
                    .allowsHitTesting(false)
            }
        }
        .zIndex(isActive ? 2 : (isHovered ? 1 : 0))
        .onHover { hovering in
            hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
            setTitlebarHover("tab-\(tab.id.uuidString)", hovering: hovering)
        }
        .onDisappear {
            hoveredTabID = (hoveredTabID == tab.id) ? nil : hoveredTabID
            session.hoveredTitlebarItemIDs.remove("tab-\(tab.id.uuidString)")
        }
        .contextMenu {
            SplitTabMenuItems(session: session, tab: tab)
            Button("Open in New Window (Independent)", systemImage: "macwindow.badge.plus") {
                coordinator.openInNewIndependentWindow(tab.fileURL, from: session)
            }
            Button("Close Tab", systemImage: "xmark") {
                session.requestCloseTab(tab.id)
            }
        }
    }
}

struct SplitTabMenuItems: View {
    let session: WorkspaceSessionController
    let tab: TabState

    var body: some View {
        if let groupID = tab.splitGroupID {
            Button("Swap Left ↔ Right") {
                session.swapOuterSplitPanes(in: groupID)
            }
            Button("Separate Tabs (Unsplit)") {
                session.breakSplitGroup(groupID)
            }
            Button("Close Pane from Split") {
                session.closeSplitPane(tab.id)
            }
        } else if let groupID = session.targetSplitGroupID {
            let members = session.splitTabs(in: groupID)
            if members.count < session.maxVisiblePaneCount {
                Button("Add New Split Pane") {
                    session.addTabToSplitGroup(tab.id, groupID: groupID)
                }
            }
            ForEach(members.indices, id: \.self) { index in
                Button(swapTitle(at: index, paneCount: members.count)) {
                    session.swapSplitPaneTab(atPaneIndex: index, withTabID: tab.id)
                }
            }
            if session.activeTab?.splitGroupID == nil, session.activeTab?.id != tab.id,
               session.maxVisiblePaneCount >= 2 {
                Button("Open in New Split Group") {
                    session.splitFocusedPane(withTabID: tab.id)
                }
            }
        } else if session.activeTab?.id != tab.id, session.maxVisiblePaneCount >= 2 {
            Button("Open in Split Pane", systemImage: "rectangle.split.2x1") {
                session.splitFocusedPane(withTabID: tab.id)
            }
        }
    }

    private func swapTitle(at index: Int, paneCount: Int) -> String {
        if index == 0 { return "Swap Left Pane" }
        if index == paneCount - 1 { return "Swap Right Pane" }
        return "Swap Pane \(index + 1)"
    }
}

/// Nested chevron workspace switcher: click a workspace to open it, or hover over it to reveal its groups underneath.
struct WorkspaceSwitcherPopoverView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController

    var onRequestNewWorkspace: () -> Void
    var onOpenWorkspaceInNewWindow: (Workspace) -> Void
    var onDismiss: () -> Void

    @State private var hoveredWorkspaceID: UUID?
    @State private var pinnedExpandedWorkspaceIDs: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if session.activeGroup != nil {
                Button {
                    session.exitGroup()
                    onDismiss()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.uturn.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Back to \(session.workspace.name)")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider().opacity(0.4)
            }

            VStack(alignment: .leading, spacing: 3) {
                sectionTitle("Workspaces")

                    ForEach(Array(coordinator.workspaces.enumerated()), id: \.element.id) { idx, ws in
                        let wsGroups = coordinator.groups(in: ws.id)
                        let isSelected = (ws.id == session.workspace.id && session.activeGroup == nil && !session.isTemporaryWindow)
                        let isExpanded = hoveredWorkspaceID == ws.id
                            || pinnedExpandedWorkspaceIDs.contains(ws.id)
                            || (ws.id == session.workspace.id && session.activeGroup != nil)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 7) {
                                Button {
                                    session.switchWorkspace(to: ws)
                                    onDismiss()
                                } label: {
                                    HStack(spacing: 7) {
                                        Text(ws.number.map(String.init) ?? "–")
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                            .frame(minWidth: 16, minHeight: 16)
                                            .background(
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .fill(Color.primary.opacity(0.08))
                                            )

                                        Circle()
                                            .fill(ws.color.swiftUIColor)
                                            .frame(width: 8, height: 8)

                                        Text(ws.name)
                                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                            .lineLimit(1)

                                        if let folderName = ws.rootURL?.lastPathComponent {
                                            Text(folderName)
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }

                                        Spacer(minLength: 4)

                                        if isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if !wsGroups.isEmpty {
                                    Button {
                                        withAnimation(.easeOut(duration: 0.14)) {
                                            if pinnedExpandedWorkspaceIDs.contains(ws.id) {
                                                pinnedExpandedWorkspaceIDs.remove(ws.id)
                                            } else {
                                                pinnedExpandedWorkspaceIDs.insert(ws.id)
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                            .frame(width: 18, height: 18)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Show groups in \(ws.name)")
                                }
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? ws.color.swiftUIColor.opacity(0.14)
                                            : (hoveredWorkspaceID == ws.id ? Color.primary.opacity(0.06) : Color.clear)
                                    )
                            )
                            .contextMenu {
                                Button("Open Workspace") {
                                    session.switchWorkspace(to: ws)
                                    onDismiss()
                                }
                                Button("Open in New Window") {
                                    onOpenWorkspaceInNewWindow(ws)
                                }
                                Divider()
                                Button("Delete Workspace…", role: .destructive) {
                                    onDismiss()
                                    DispatchQueue.main.async {
                                        _ = coordinator.confirmAndDeleteWorkspace(ws)
                                    }
                                }
                            }

                            if isExpanded && !wsGroups.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(wsGroups) { group in
                                        let isGroupActive = session.activeGroup?.id == group.id
                                        Button {
                                            session.switchToGroup(group)
                                            onDismiss()
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: isGroupActive ? "checkmark.circle.fill" : "t.square")
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(group.color.swiftUIColor)
                                                    .frame(width: 14)
                                                Text(group.name)
                                                    .font(.system(size: 12, weight: isGroupActive ? .semibold : .regular))
                                                    .lineLimit(1)
                                                Spacer()
                                                Text("\(group.filePaths.count)")
                                                    .font(.caption2)
                                                    .foregroundStyle(.tertiary)
                                            }
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 4)
                                            .background(
                                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                    .fill(isGroupActive ? group.color.swiftUIColor.opacity(0.14) : Color.clear)
                                            )
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button("Open Group") {
                                                session.switchToGroup(group)
                                                onDismiss()
                                            }
                                            Button("Open in New Window (Independent)") {
                                                onDismiss()
                                                DispatchQueue.main.async {
                                                    coordinator.openGroupInNewIndependentWindow(group)
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(.leading, 18)
                                .padding(.top, 1)
                                .padding(.bottom, 3)
                                .overlay(alignment: .leading) {
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.10))
                                        .frame(width: 1)
                                        .padding(.leading, 11)
                                        .padding(.vertical, 2)
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        // Hover wraps both the workspace row and its revealed child groups so moving onto a group keeps it open.
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.14)) {
                                if hovering {
                                    hoveredWorkspaceID = ws.id
                                } else if hoveredWorkspaceID == ws.id {
                                    hoveredWorkspaceID = nil
                                }
                            }
                        }
                    }

                    let independentGroups = coordinator.independentGroups
                    if !independentGroups.isEmpty {
                        Divider()
                            .opacity(0.4)
                            .padding(.vertical, 3)

                        sectionTitle("Independent Groups")

                        ForEach(independentGroups) { group in
                            let isGroupActive = session.activeGroup?.id == group.id
                            Button {
                                session.switchToGroup(group)
                                onDismiss()
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: isGroupActive ? "checkmark.circle.fill" : "t.square")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(group.color.swiftUIColor)
                                        .frame(width: 16)
                                    Text(group.name)
                                        .font(.system(size: 12.5, weight: isGroupActive ? .semibold : .regular))
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(group.filePaths.count)")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isGroupActive ? group.color.swiftUIColor.opacity(0.14) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open Group") {
                                    session.switchToGroup(group)
                                    onDismiss()
                                }
                                Button("Open in New Window (Independent)") {
                                    onDismiss()
                                    DispatchQueue.main.async {
                                        coordinator.openGroupInNewIndependentWindow(group)
                                    }
                                }
                            }
                        }
                    }

            }

            Divider().opacity(0.4)

            // Color picker row for active Workspace or Group
            HStack(spacing: 6) {
                Text(session.activeGroup == nil ? "Color" : "Group Color")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                ForEach(WorkspaceColor.allCases) { color in
                    Button {
                        if var group = session.activeGroup {
                            group.color = color
                            coordinator.updateGroup(group)
                        } else {
                            var updated = session.workspace
                            updated.color = color
                            coordinator.updateWorkspace(updated)
                        }
                    } label: {
                        Circle()
                            .fill(color.swiftUIColor)
                            .frame(width: 11, height: 11)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.primary.opacity(session.headerColor == color ? 0.85 : 0), lineWidth: 1.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(color.displayName)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)

            Divider().opacity(0.4)

            HStack(spacing: 6) {
                Button("New Group…", systemImage: "t.square") {
                    onDismiss()
                    session.requestNewGroup()
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Folder…", systemImage: "folder") {
                    onDismiss()
                    session.openFolderPanel()
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("New Workspace…") {
                    onRequestNewWorkspace()
                }
                .font(.caption)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(10)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.top, 2)
    }
}
