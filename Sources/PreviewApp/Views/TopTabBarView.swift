import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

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

struct TitleBarHitRegion: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case bar, control, tabViewport, tabStrip, tabItem }

    let kind: Kind
    let frame: CGRect

    static func isEmptySpace(at point: CGPoint, regions: [Self]) -> Bool {
        guard regions.contains(where: { $0.kind == .bar && $0.frame.contains(point) }),
              !regions.contains(where: { $0.kind == .control && $0.frame.contains(point) }) else { return false }
        let inTabViewport = regions.contains { $0.kind == .tabViewport && $0.frame.contains(point) }
        guard inTabViewport else { return true }
        if regions.contains(where: { ($0.kind == .tabItem || $0.kind == .tabStrip) && $0.frame.contains(point) }) {
            return false
        }
        // Treat small horizontal gaps between adjacent tab items as tab edge, not window drag.
        let tabItems = regions.filter { $0.kind == .tabItem }.sorted { $0.frame.minX < $1.frame.minX }
        for index in 0..<max(0, tabItems.count - 1) {
            let left = tabItems[index].frame
            let right = tabItems[index + 1].frame
            let yRange = min(left.minY, right.minY)...max(left.maxY, right.maxY)
            if yRange.contains(point.y),
               point.x >= left.maxX,
               point.x <= right.minX,
               (right.minX - left.maxX) <= 8 {
                return false
            }
        }
        return true
    }
}

struct TitleBarHitRegionKey: PreferenceKey {
    static let defaultValue: [TitleBarHitRegion] = []

    static func reduce(value: inout [TitleBarHitRegion], nextValue: () -> [TitleBarHitRegion]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func registerTitleBarRegion(_ kind: TitleBarHitRegion.Kind) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear
                    .preference(key: TitleBarHitRegionKey.self, value: [
                        TitleBarHitRegion(kind: kind, frame: proxy.frame(in: .named("previewTitleBar")))
                    ])
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Top title bar with vertically centered traffic lights & workspace pill and Chrome-style protruding tabs.
struct TopTabBarView: View {
    static let barHeight: CGFloat = 42
    static let standardTabWidth: CGFloat = 216
    static let tabSpacing: CGFloat = 3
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
    var showLeftSidebarControls = true
    var onRequestNewWorkspace: () -> Void

    @State private var hoveredTabID: UUID?
    @State private var hoveredPaneID: UUID?
    @State private var isHoveringTabStrip = false

    var body: some View {
        GeometryReader { geometry in
            bar(availableWidth: geometry.size.width)
        }
        .frame(height: Self.barHeight)
        .registerTitleBarRegion(.bar)
        .onPreferenceChange(TitleBarHitRegionKey.self) { regions in
            session.titleBarHitRegions = regions
        }
    }

    private func bar(availableWidth: CGFloat) -> some View {
        let dragController = session.tabDragController
        let liveEntries = showHorizontalTabs ? TabBarEntry.build(from: session.tabs) : []
        let isDraggingOrSettling = dragController.isDragging || dragController.isSettling
        let displayedEntries = isDraggingOrSettling ? (dragController.frozenEntries ?? liveEntries) : liveEntries
        let reservedWidth: CGFloat = showLeftSidebarControls ? 350 : 140
        let slotCapacity = max(0, availableWidth - reservedWidth)
        let gaps = Self.tabSpacing * CGFloat(max(0, displayedEntries.count - 1))
        let liveTabWidth = max(104, min(Self.standardTabWidth, (slotCapacity - gaps) / CGFloat(max(1, displayedEntries.count))))
        let tabWidth = isDraggingOrSettling ? dragController.frozenTabWidth : liveTabWidth
        let stripWidth = displayedEntries.reduce(gaps) { total, entry in
            total + entry.width(tabWidth: tabWidth)
        }
        let overflow = showHorizontalTabs && stripWidth > slotCapacity
        let stripInteractive = showHorizontalTabs
            && !session.isWorkspaceSwitcherPresented
            && !session.isQuickOpenPresented
            && !session.isTabSwitcherPresented
            && !(session.isWorkspaceAutoOpenActive && session.tabs.isEmpty)
        dragController.updateLayout(entries: liveEntries, tabWidth: liveTabWidth, isInteractive: stripInteractive)

        return ZStack(alignment: .bottom) {
            // Subtle titlebar track + bottom seam behind tabs; active Chrome tab paints over the seam.
            Rectangle()
                .fill(Color(nsColor: AppSurfaceColors.tabStripTrackBackground))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(AppSurfaceColors.tabOutlineStroke.opacity(0.55))
                        .frame(height: 1)
                }
                .contextMenu {
                    TabStripEmptyContextMenu(session: session)
                }

            HStack(alignment: .center, spacing: 8) {
                if showLeftSidebarControls {
                    // Exact clearance for traffic lights when left island is collapsed (or in fullscreen)
                    Spacer().frame(width: session.isFullScreen ? 8 : 70)

                    if !session.isFullScreen {
                        Button {
                            session.toggleLeftSidebar()
                        } label: {
                            Image(systemName: "sidebar.leading")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Show Folder Sidebar")
                        .help("Show Folder Pane (⌘B)")
                        .registerTitleBarRegion(.control)
                    }

                    WorkspaceMenuPillView(session: session)
                        .registerTitleBarRegion(.control)
                        .frame(maxHeight: .infinity, alignment: .center)

                    Divider()
                        .frame(height: 16)
                        .opacity(0.4)
                }

                // Chrome-style protruding tabs (or subdivided split-pane group) + quick-open '+' + hover 't.square'
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: displayedEntries.isEmpty ? 0 : 1) {
                        if !displayedEntries.isEmpty {
                            HStack(alignment: .bottom, spacing: Self.tabSpacing) {
                                ForEach(Array(displayedEntries.enumerated()), id: \.element.id) { index, entry in
                                    let isDraggedEntry = dragController.isDraggedEntry(entry.id)
                                    let entryOffsetX = isDraggedEntry
                                        ? dragController.draggedOffsetX
                                        : dragController.neighborOffsetX(
                                            for: entry,
                                            liveEntries: liveEntries,
                                            tabWidth: tabWidth
                                        )
                                    let disableEntryOffsetAnimation = dragController.isDragging && isDraggedEntry

                                    Group {
                                        switch entry {
                                        case .singleTab(let tab):
                                            let nextSingleTab: TabState? = {
                                                guard index + 1 < displayedEntries.count,
                                                      case .singleTab(let next) = displayedEntries[index + 1] else { return nil }
                                                return next
                                            }()
                                            chromeTabItem(
                                                tab,
                                                nextSingleTab: nextSingleTab,
                                                width: tabWidth,
                                                isDragged: isDraggedEntry
                                            )
                                            .transition(
                                                .asymmetric(
                                                    insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .leading)),
                                                    removal: .opacity.combined(with: .scale(scale: 0.85, anchor: .leading))
                                                )
                                            )
                                        case .splitCluster(let groupID, let members):
                                            splitClusterTabItem(
                                                groupID: groupID,
                                                members: members,
                                                width: entry.width(tabWidth: tabWidth),
                                                isClusterDragged: isDraggedEntry
                                            )
                                            .transition(
                                                .asymmetric(
                                                    insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .leading)),
                                                    removal: .opacity.combined(with: .scale(scale: 0.85, anchor: .leading))
                                                )
                                            )
                                        }
                                    }
                                    .registerTitleBarRegion(.tabItem)
                                    .onGeometryChange(for: CGRect.self) { proxy in
                                        proxy.frame(in: .named("previewTitleBar"))
                                    } action: { frame in
                                        if !dragController.isDragging && !dragController.isSettling {
                                            dragController.entryFramesInTitleBar[entry.id] = frame
                                        }
                                    }
                                    .scaleEffect(isDraggedEntry ? 1.02 : 1.0)
                                    .shadow(color: isDraggedEntry ? .black.opacity(0.28) : .clear, radius: 8, y: 3)
                                    .offset(x: entryOffsetX)
                                    .animation(disableEntryOffsetAnimation ? nil : .snappy(duration: 0.20), value: entryOffsetX)
                                    .animation(.easeOut(duration: 0.14), value: isDraggedEntry)
                                    .zIndex(isDraggedEntry ? 100 : (entryZIndex(entry)))
                                }
                            }
                            .registerTitleBarRegion(.tabStrip)
                            .onGeometryChange(for: CGRect.self) { proxy in
                                proxy.frame(in: .named("previewTitleBar"))
                            } action: { frame in
                                if !dragController.isDragging && !dragController.isSettling {
                                    dragController.stripFrameInTitleBar = frame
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
                                    .background(Circle().fill(AppSurfaceColors.sidebarButtonFill))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open File in New Tab")
                            .help("Search & Open Workspace File (⌘T)")

                            if session.activeGroup == nil && isHoveringTabStrip {
                                Button {
                                    session.requestNewGroup()
                                } label: {
                                    Image(systemName: "t.square")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24, height: 24, alignment: .center)
                                        .background(Circle().fill(AppSurfaceColors.sidebarButtonFill))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("New Group")
                                .help("New Group")
                                .transition(.opacity.combined(with: .scale(scale: 0.85)))
                            }
                        }
                        .registerTitleBarRegion(.tabItem)
                        .frame(height: session.tabs.isEmpty ? Self.barHeight : 34, alignment: .center)
                        .offset(y: session.tabs.isEmpty ? 0 : -1.5)
                        .padding(.leading, session.tabs.isEmpty ? 4 : 0)
                    }
                    .animation(isDraggingOrSettling ? nil : .easeInOut(duration: 0.18), value: session.tabs.map(\.id))
                    .animation(isDraggingOrSettling ? nil : .easeInOut(duration: 0.18), value: displayedEntries.map(\.id))
                    .padding(.leading, showLeftSidebarControls ? 4 : 8)
                    .padding(.trailing, 4)
                    .frame(height: Self.barHeight, alignment: .bottom)
                    .background {
                        TabStripScrollViewProbe(dragController: dragController)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: Self.barHeight, maxHeight: Self.barHeight, alignment: .bottomLeading)
                .layoutPriority(1)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named("previewTitleBar"))
                } action: { frame in
                    dragController.viewportFrameInTitleBar = frame
                }
                .registerTitleBarRegion(.tabViewport)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringTabStrip = hovering
                    }
                }

                if overflow && !coordinator.appSettings.hiddenSidebarSpaces.contains(.verticalTabs) {
                    Button {
                        session.selectSidebarSpace(.verticalTabs)
                    } label: {
                        Image(systemName: "rectangle.stack")
                    }
                    .buttonStyle(.borderless)
                    .help("Show all tabs in the left pane")
                    .accessibilityLabel("Show all tabs")
                    .registerTitleBarRegion(.control)
                }

                if session.isFullScreen {
                    NavigationPillView(session: session)
                        .registerTitleBarRegion(.control)
                }

                // Trailing utility controls vertically centered in the titlebar
                trailingControls
                    .registerTitleBarRegion(.control)
                    .frame(maxHeight: .infinity, alignment: .center)
                    .padding(.trailing, 10)
            }
            .frame(height: Self.barHeight)
        }
        .frame(height: Self.barHeight)
    }

    private var trailingControls: some View {
        HStack(spacing: 4) {
            if session.activeTab?.kind == .pdf {
                Button {
                    if session.isFindPresented { session.isFindPresented = false } else { session.openFind() }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(session.isFindPresented ? Color.accentColor : .secondary)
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
            .accessibilityLabel("Split Pane")
            .help(Text(verbatim: "Split Pane with Another Open Tab (⌘\\)"))

            if !session.isFullScreen && !session.uiState.isRightInspectorVisible {
                Button {
                    session.toggleRightInspector()
                } label: {
                    Image(systemName: "sidebar.trailing")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Show Tools Inspector")
                .help("Toggle Tools Pane (⌘⌥B)")
            }
        }
    }

    private func entryZIndex(_ entry: TabBarEntry) -> Double {
        switch entry {
        case .singleTab(let tab):
            if session.uiState.activeTabID == tab.id { return 2 }
            if hoveredTabID == tab.id { return 1 }
            return 0
        case .splitCluster(let groupID, let members):
            if session.activeTab?.splitGroupID == groupID { return 2 }
            if members.contains(where: { session.tabDragController.isDraggedSubTab($0.id) }) { return 2 }
            return 0
        }
    }

    private func splitClusterTabItem(
        groupID: UUID,
        members: [TabState],
        width: CGFloat,
        isClusterDragged: Bool
    ) -> some View {
        let subWidth = Self.splitSubTabWidth(forPaneCount: members.count, slotWidth: width)
        let isActive = session.activeTab?.splitGroupID == groupID
        let liveMembers = session.splitTabs(in: groupID)
        let dragController = session.tabDragController

        return ZStack {
            ChromeTabShape()
                .fill(isActive ? AppSurfaceColors.focusedTabFill : AppSurfaceColors.unfocusedTabFill)
                .overlay(
                    ChromeTabOutlineShape()
                        .stroke(
                            AppSurfaceColors.tabOutlineStroke.opacity(isActive ? 1.0 : 0.45),
                            lineWidth: isActive ? 1 : 0.75
                        )
                )

            HStack(spacing: Self.splitSlotInnerGap) {
                ForEach(members) { tab in
                    let isDraggedSub = dragController.isDraggedSubTab(tab.id)
                    let subOffsetX = dragController.subTabOffsetX(
                        for: tab,
                        inGroup: groupID,
                        liveMembers: liveMembers,
                        subWidth: subWidth
                    )
                    let disableSubAnimation = dragController.isDragging && isDraggedSub
                    splitSubTab(tab, width: subWidth, isDragged: isDraggedSub)
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .named("previewTitleBar"))
                        } action: { frame in
                            if !dragController.isDragging && !dragController.isSettling {
                                dragController.subTabFramesInTitleBar[tab.id] = frame
                            }
                        }
                        .scaleEffect(isDraggedSub ? 1.03 : 1.0)
                        .shadow(color: isDraggedSub ? .black.opacity(0.24) : .clear, radius: 5, y: 2)
                        .offset(x: subOffsetX)
                        .animation(disableSubAnimation ? nil : .snappy(duration: 0.20), value: subOffsetX)
                        .animation(.easeOut(duration: 0.14), value: isDraggedSub)
                        .zIndex(isDraggedSub ? 50 : (session.uiState.activeTabID == tab.id ? 2 : 0))
                }
            }
            .padding(.horizontal, Self.splitSlotInnerPadding)
            .offset(y: -1.5)
        }
        .frame(width: width, height: 34)
        .zIndex(isClusterDragged ? 100 : (isActive ? 2 : 0))
    }

    private func splitSubTab(_ tab: TabState, width: CGFloat, isDragged: Bool = false) -> some View {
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
                        .fill(
                            isFocused
                                ? AppSurfaceColors.focusedTabFill
                                : (isHovered ? AppSurfaceColors.unfocusedTabHoverFill : Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(
                            isFocused
                                ? AppSurfaceColors.tabOutlineStroke.opacity(0.65)
                                : Color.clear,
                            lineWidth: isFocused ? 0.75 : 0
                        )
                )
                .opacity(isFocused ? 1.0 : (isHovered ? 0.78 : 0.54))
                .contentShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(tab.title)
            .accessibilityAction(named: "Move Left") {
                session.moveTabStep(tab.id, direction: -1)
            }
            .accessibilityAction(named: "Move Right") {
                session.moveTabStep(tab.id, direction: 1)
            }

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
            .opacity(isFocused ? 0.85 : (isHovered ? 0.72 : 0.35))
            .help("Close Pane from Split")
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named("previewTitleBar"))
            } action: { frame in
                if !session.tabDragController.isDragging && !session.tabDragController.isSettling {
                    session.tabDragController.closeButtonFramesInTitleBar[tab.id] = frame
                }
            }
        }
        .onHover { hovering in
            hoveredPaneID = hovering ? tab.id : (hoveredPaneID == tab.id ? nil : hoveredPaneID)
        }
        .onDisappear {
            if hoveredPaneID == tab.id { hoveredPaneID = nil }
        }
        .contextMenu {
            TabContextMenu(session: session, tab: tab)
        }
    }

    private func chromeTabItem(
        _ tab: TabState,
        nextSingleTab: TabState?,
        width: CGFloat,
        isDragged: Bool = false
    ) -> some View {
        let isActive = session.uiState.activeTabID == tab.id
        let isHovered = hoveredTabID == tab.id
        let isDirty = session.pdfDirtyTabs.contains(tab.id) || session.markdownDirtyTabs.contains(tab.id)
        let tag = session.tag(for: tab.filePath)

        let nextIsActive = nextSingleTab?.id == session.uiState.activeTabID
        let nextIsHovered = nextSingleTab?.id == hoveredTabID
        let showTrailingSeparator = !isDragged && !isActive && !isHovered && !nextIsActive && !nextIsHovered && nextSingleTab != nil

        return ZStack(alignment: .trailing) {
            Button {
                session.selectTab(tab.id)
            } label: {
                HStack(spacing: 6) {
                    if tab.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(session.headerColor.swiftUIColor)
                            .help("Pinned tab")
                    }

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
                                .fill(AppSurfaceColors.focusedTabFill)
                                .overlay(
                                    ChromeTabOutlineShape()
                                        .stroke(AppSurfaceColors.tabOutlineStroke, lineWidth: 1)
                                )
                        } else {
                            ChromeTabShape()
                                .fill(isHovered ? AppSurfaceColors.unfocusedTabHoverFill : AppSurfaceColors.unfocusedTabFill)
                                .overlay(
                                    ChromeTabOutlineShape()
                                        .stroke(AppSurfaceColors.tabOutlineStroke.opacity(0.45), lineWidth: 0.75)
                                )
                        }
                    }
                )
                .contentShape(ChromeTabShape())
            }
            .buttonStyle(.plain)
            .accessibilityAction(named: "Move Left") {
                session.moveTabStep(tab.id, direction: -1)
            }
            .accessibilityAction(named: "Move Right") {
                session.moveTabStep(tab.id, direction: 1)
            }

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
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named("previewTitleBar"))
            } action: { frame in
                if !session.tabDragController.isDragging && !session.tabDragController.isSettling {
                    session.tabDragController.closeButtonFramesInTitleBar[tab.id] = frame
                }
            }

            if showTrailingSeparator {
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 1, height: 15)
                    .padding(.trailing, 4)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovering in
            hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
        }
        .onDisappear {
            hoveredTabID = (hoveredTabID == tab.id) ? nil : hoveredTabID
        }
        .contextMenu {
            TabContextMenu(session: session, tab: tab)
        }
    }
}

struct TabReorderDrag: Codable, Sendable {
    static let contentType = UTType(exportedAs: "com.previewplusplus.tab-reorder", conformingTo: .data)

    let tabID: UUID
    let sessionID: UUID

    static func provider(for tabID: UUID, in sessionID: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        let drag = Self(tabID: tabID, sessionID: sessionID)
        guard let data = try? JSONEncoder().encode(drag) else { return provider }
        provider.registerDataRepresentation(forTypeIdentifier: contentType.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
}

struct TabReorderDropTarget: ViewModifier {
    let tab: TabState
    let session: WorkspaceSessionController
    let axis: Axis

    @State private var size: CGSize = .zero
    @State private var dropAfter: Bool?

    func body(content: Content) -> some View {
        let indicatorAlignment: Alignment = switch (axis, dropAfter == true) {
        case (.horizontal, false): .leading
        case (.horizontal, true): .trailing
        case (.vertical, false): .top
        case (.vertical, true): .bottom
        }

        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onDrop(of: [TabReorderDrag.contentType], delegate: TabReorderDropDelegate(
                targetID: tab.id, session: session, axis: axis, size: size, dropAfter: $dropAfter
            ))
            .overlay(alignment: indicatorAlignment) {
                if dropAfter != nil {
                    if tab.splitGroupID != nil {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.5)
                            .allowsHitTesting(false)
                    } else {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: axis == .horizontal ? 2 : nil, height: axis == .vertical ? 2 : nil)
                            .padding(.horizontal, axis == .horizontal ? 7 : 6)
                            .padding(.vertical, axis == .horizontal ? 5 : 0)
                            .allowsHitTesting(false)
                    }
                }
            }
    }
}

private struct TabReorderDropDelegate: DropDelegate {
    let targetID: UUID
    let session: WorkspaceSessionController
    let axis: Axis
    let size: CGSize
    @Binding var dropAfter: Bool?

    func dropEntered(info: DropInfo) {
        dropAfter = isAfter(info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        dropAfter = isAfter(info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        dropAfter = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        dropAfter = nil
        guard let provider = info.itemProviders(for: [TabReorderDrag.contentType]).first else { return false }
        let after = isAfter(info.location)
        provider.loadDataRepresentation(forTypeIdentifier: TabReorderDrag.contentType.identifier) { [weak session] data, _ in
            guard let data, let drag = try? JSONDecoder().decode(TabReorderDrag.self, from: data) else { return }
            Task { @MainActor in
                guard let session, drag.sessionID == session.tabDragSessionID else { return }
                session.reorderTab(drag.tabID, relativeTo: targetID, after: after)
            }
        }
        return true
    }

    private func isAfter(_ location: CGPoint) -> Bool {
        switch axis {
        case .horizontal: location.x >= size.width / 2
        case .vertical: location.y >= size.height / 2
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

                    ForEach(coordinator.workspaces) { ws in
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
                            .modifier(WorkspaceGroupDropTarget(workspace: ws, session: session) {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    _ = pinnedExpandedWorkspaceIDs.insert(ws.id)
                                }
                            })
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
                                        .onDrag { WorkspaceGroupDrag.provider(for: group.id) }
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
                            .onDrag { WorkspaceGroupDrag.provider(for: group.id) }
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

private enum WorkspaceGroupDrag {
    static let type = "com.previewplusplus.workspace-group"

    static func provider(for id: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        let data = Data(id.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
}

private struct WorkspaceGroupDropTarget: ViewModifier {
    @Environment(AppCoordinator.self) private var coordinator
    @State private var isTargeted = false
    let workspace: Workspace
    let session: WorkspaceSessionController
    let onAssigned: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onDrop(of: [WorkspaceGroupDrag.type], isTargeted: $isTargeted, perform: accept)
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(workspace.color.swiftUIColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }

    private func accept(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: WorkspaceGroupDrag.type) { data, _ in
            guard let data, let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return }
            Task { @MainActor in
                do {
                    if try coordinator.assignGroup(id, to: workspace.id) {
                        onAssigned()
                    }
                } catch {
                    session.showStatus("Could not move group. \(error.localizedDescription)", duration: 6)
                }
            }
        }
        return true
    }
}

struct WorkspaceMenuPillView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController
    var isCompact: Bool = false

    var body: some View {
        let wsNumber = session.isTemporaryWindow ? nil : coordinator.workspaceNumber(for: session.workspace.id)
        let pillColor = session.headerColor.swiftUIColor

        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                session.isWorkspaceSwitcherPresented.toggle()
            }
        } label: {
            HStack(alignment: .center, spacing: 5) {
                if let group = session.activeGroup {
                    if !group.isIndependent && !isCompact {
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
                        .font(.system(size: isCompact ? 11.5 : 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    if session.isTemporaryWindow {
                        Text("🪟")
                            .font(.system(size: 11))
                    } else if let wsNumber {
                        Text("\(wsNumber)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(pillColor.opacity(0.28), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Text("📚")
                            .font(.system(size: 11))
                    }
                    Text(session.workspace.name)
                        .font(.system(size: isCompact ? 11.5 : 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, isCompact ? 8 : 10)
            .padding(.vertical, 4)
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
        .fixedSize(horizontal: !isCompact, vertical: true)
        .accessibilityLabel("Workspace: \(session.activeGroup?.name ?? session.workspace.name)")
        .help("Switch Workspace, Group, Folder, or Color")
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("workspaceWindow"))
        } action: { newFrame in
            session.workspacePillFrame = newFrame
        }
    }
}
