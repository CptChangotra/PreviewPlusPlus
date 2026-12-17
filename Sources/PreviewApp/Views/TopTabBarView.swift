import PreviewCore
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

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

    @Environment(AppCoordinator.self) var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PDFPageAppearance.defaultsKey) private var pdfPageAppearance = PDFPageAppearance.defaultAppearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    }

    func bar(availableWidth: CGFloat) -> some View {
        let dragController = session.tabDragController
        let liveEntries = showHorizontalTabs ? TabBarEntry.build(from: session.tabs) : []
        let isDraggingOrSettling = dragController.isDragging || dragController.isSettling
        let displayedEntries = isDraggingOrSettling ? (dragController.frozenEntries ?? liveEntries) : liveEntries
        let pdfAppearanceButtonWidth: CGFloat = session.activeTab?.kind == .pdf ? 30 : 0
        let reservedWidth: CGFloat = (showLeftSidebarControls ? 350 : 140) + pdfAppearanceButtonWidth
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
                                        case .splitCluster(let groupID, let members):
                                            splitClusterTabItem(
                                                groupID: groupID,
                                                members: members,
                                                width: entry.width(tabWidth: tabWidth),
                                                isClusterDragged: isDraggedEntry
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
                                    .transition(
                                        .asymmetric(
                                            insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .leading)),
                                            removal: .opacity.combined(with: .scale(scale: 0.86, anchor: .leading))
                                        )
                                    )
                                }
                            }
                            .animation((isDraggingOrSettling || reduceMotion) ? nil : .snappy(duration: 0.22), value: displayedEntries.map(\.id))
                            .animation((isDraggingOrSettling || reduceMotion) ? nil : .snappy(duration: 0.22), value: tabWidth)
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
                                session.focusQuickOpen()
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
                    .animation((isDraggingOrSettling || reduceMotion) ? nil : .snappy(duration: 0.22), value: session.tabs.map(\.id))
                    .animation((isDraggingOrSettling || reduceMotion) ? nil : .snappy(duration: 0.22), value: displayedEntries.map(\.id))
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
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            WorkspaceFileDrop.accept(providers, in: session, openInTab: true)
        }
    }

    private var trailingControls: some View {
        HStack(spacing: 4) {
            if session.isFullScreen,
               let tab = session.activeTab,
               tab.kind == .markdown,
               session.markdownViewMode(for: tab.id) != .edit {
                let isFull = session.markdownContentWidth(for: tab.id) == .fullWidth
                Button {
                    session.toggleActiveMarkdownContentWidth()
                } label: {
                    Image(systemName: isFull ? "arrow.right.and.line.vertical.and.arrow.left" : "arrow.left.and.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isFull ? Color.accentColor : .secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .help("Toggle Content Width (⌃⌘W)")
            }

            if session.activeTab?.kind == .pdf {
                let dark = pdfPageAppearance.usesDarkPages(systemIsDark: colorScheme == .dark)
                let appearanceAction = dark ? "Use Light PDF Pages" : "Use Dark PDF Pages"
                Button {
                    pdfPageAppearance = dark ? .alwaysLight : .alwaysDark
                } label: {
                    Image(systemName: dark ? "sun.max" : "moon")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(appearanceAction)
                .help("\(appearanceAction) (⌃⌘⇧D)")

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
                session.requestCloseTab(tab.id)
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
        .background(MiddleClickAction { session.requestCloseTab(tab.id) })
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
