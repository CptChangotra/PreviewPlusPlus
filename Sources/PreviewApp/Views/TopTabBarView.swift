import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

/// Top title bar with vertically centered traffic lights & workspace pill and Chrome-style protruding tabs.
struct TopTabBarView: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.colorScheme) private var colorScheme
    // Not private: before Swift 6.4 that would make this view's memberwise initializer private too.
    var documentAppearances = DocumentAppearanceChoices()
    static let barHeight = AppGlassLayout.headerHeight
    static let tabHeight: CGFloat = 29
    static let standardTabWidth: CGFloat = 200
    static let tabSpacing: CGFloat = 1
    static let splitSlotInnerPadding: CGFloat = 8
    static let splitSlotInnerGap: CGFloat = 3
    static let splitSubTabHeight: CGFloat = 22
    /// How far tab contents sit above the middle of the strip.
    static let contentLift: CGFloat = 1
    static let closeButton = (size: CGFloat(16), trailing: CGFloat(12))
    static let splitCloseButton = (size: CGFloat(13), trailing: CGFloat(6))

    /// Only the focused tab is drawn as a tab. The rest are faint labels on the strip until the pointer is over them.
    static func contentOpacity(isActive: Bool, isHovered: Bool, highContrast: Bool = false) -> Double {
        if isActive { return 1 }
        if isHovered { return highContrast ? 0.95 : 0.80 }
        return highContrast ? 0.75 : 0.45
    }

    /// A hairline parts two background tabs. Beside the focused or hovered tab its own edge does that.
    static func showsDivider(after index: Int, highlighted: [Bool]) -> Bool {
        highlighted.indices.contains(index + 1) && !highlighted[index] && !highlighted[index + 1]
    }

    static func splitSubTabWidth(forPaneCount count: Int, slotWidth: CGFloat = standardTabWidth) -> CGFloat {
        guard count > 1 else { return slotWidth }
        let n = CGFloat(count)
        let totalBuffer = (splitSlotInnerPadding * 2) + (splitSlotInnerGap * (n - 1))
        return max(44, (slotWidth - totalBuffer) / n)
    }

    nonisolated static func tabSlotCapacity(availableWidth: CGFloat, showLeftSidebarControls: Bool) -> CGFloat {
        let reservedWidth: CGFloat = showLeftSidebarControls ? 372 : 118
        return max(0, availableWidth - reservedWidth)
    }

    @Environment(AppCoordinator.self) var coordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var session: WorkspaceSessionController

    var showHorizontalTabs = true
    var showLeftSidebarControls = true
    /// Over a document, as in Focus Mode: shaded darker, so the tabs stay readable.
    var floatsOverDocument = false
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
        let slotCapacity = Self.tabSlotCapacity(availableWidth: availableWidth, showLeftSidebarControls: showLeftSidebarControls)
        let gaps = Self.tabSpacing * CGFloat(max(0, displayedEntries.count - 1))
        let liveTabWidth = max(104, min(Self.standardTabWidth, (slotCapacity - gaps) / max(1, displayedEntries.reduce(0) { $0 + $1.widthShare })))
        let tabWidth = isDraggingOrSettling ? dragController.frozenTabWidth : liveTabWidth
        let stripWidth = displayedEntries.reduce(gaps) { total, entry in
            total + entry.width(tabWidth: tabWidth)
        }
        let overflow = showHorizontalTabs && stripWidth > slotCapacity
        let stripInteractive = showHorizontalTabs
            && !session.isWorkspaceSwitcherPresented
            && !session.isEntryPanelOpen
            && !session.isTabSwitcherPresented
            && !(session.isWorkspaceAutoOpenActive && session.tabs.isEmpty)
        let highlighted = displayedEntries.map { entryZIndex($0) > 0 }
        let dividedEntryIDs = Set(displayedEntries.indices
            .filter { Self.showsDivider(after: $0, highlighted: highlighted) }
            .map { displayedEntries[$0].id })
        dragController.updateLayout(entries: liveEntries, tabWidth: liveTabWidth, isInteractive: stripInteractive)

        return ZStack(alignment: .bottom) {
            // Subtle titlebar track + bottom seam behind tabs; active Chrome tab paints over the seam.
            Rectangle()
                .fill(AppSurfaceColors.tabStripShade(isFullScreen: session.isFullScreen || floatsOverDocument, isInactive: activeState == .inactive))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(AppSurfaceColors.tabOutlineStroke)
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
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Show Folder Sidebar")
                        .hoverLabel("Show Folder Pane", shortcut: "⌘B")
                        .registerTitleBarRegion(.control)
                    }

                    WorkspaceMenuPillView(session: session)
                        .registerTitleBarRegion(.control)
                        .frame(maxHeight: .infinity, alignment: .center)

                    Divider()
                        .frame(height: 14)
                        .opacity(0.4)
                }

                // Chrome-style protruding tabs (or subdivided split-pane group) + quick-open '+' + hover 't.square'
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: displayedEntries.isEmpty ? 0 : 1) {
                        if !displayedEntries.isEmpty {
                            HStack(alignment: .bottom, spacing: Self.tabSpacing) {
                                ForEach(displayedEntries) { entry in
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
                                            chromeTabItem(
                                                tab,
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
                                    .overlay(alignment: .trailing) {
                                        if !isDraggingOrSettling, dividedEntryIDs.contains(entry.id) {
                                            Rectangle()
                                                .fill(Color.primary.opacity(contrast == .increased ? 0.45 : 0.16))
                                                .frame(width: 1, height: 13)
                                                .offset(x: Self.tabSpacing, y: -1)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                    .opacity(isDraggedEntry && dragController.isOutsideWindow ? 0.45 : 1)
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
                            .overlay(alignment: .leading) {
                                if let entry = dragController.incomingEntry {
                                    Capsule()
                                        .fill(Color.accentColor)
                                        .frame(width: 2, height: 20)
                                        .offset(x: displayedEntries.prefix(entry).reduce(-2) { $0 + $1.width(tabWidth: tabWidth) + Self.tabSpacing })
                                        .allowsHitTesting(false)
                                }
                            }
                            .registerTitleBarRegion(.tabStrip)
                            .onGeometryChange(for: CGRect.self) { proxy in
                                proxy.frame(in: .named("previewTitleBar"))
                            } action: { frame in
                                dragController.stripFrameInTitleBar = frame
                            }
                        } else if dragController.incomingEntry != nil {
                            // No tabs to sit between, but the reader still needs to see where it lands.
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(width: 2, height: 20)
                                .frame(height: Self.barHeight)
                                .allowsHitTesting(false)
                        }

                        HStack(alignment: .center, spacing: 5) {
                            Button {
                                session.focusQuickOpen()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20, alignment: .center)
                                    .background(Circle().fill(AppSurfaceColors.sidebarButtonFill))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open File in New Tab")
                            .hoverLabel("Search & Open Workspace File", shortcut: "⌘T")

                            if session.activeGroup == nil && isHoveringTabStrip {
                                Button {
                                    session.requestNewGroup()
                                } label: {
                                    Image(systemName: "t.square")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 20, height: 20, alignment: .center)
                                        .background(Circle().fill(AppSurfaceColors.sidebarButtonFill))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("New Group")
                                .hoverLabel("New Group")
                                .transition(.opacity.combined(with: .scale(scale: 0.85)))
                            }
                        }
                        .registerTitleBarRegion(.tabItem)
                        .frame(height: session.tabs.isEmpty ? Self.barHeight : Self.tabHeight, alignment: .center)
                        .offset(y: session.tabs.isEmpty ? 0 : -1)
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
                    .accessibilityLabel("Show all tabs")
                    .hoverLabel("Show all tabs in the left pane")
                    .registerTitleBarRegion(.control)
                }

                if session.isFullScreen {
                    NavigationPillView(session: session)
                        .registerTitleBarRegion(.control)
                }

                if session.isFullScreen {
                    WorkspaceDocumentControls(session: session, isCompact: true)
                        .registerTitleBarRegion(.control)
                        .frame(maxHeight: .infinity, alignment: .center)
                }
            }
            .padding(.trailing, 10)
            .frame(height: Self.barHeight)
        }
        .frame(height: Self.barHeight)
        .modifier(TabStripGlass(isFullScreen: session.isFullScreen))
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            WorkspaceFileDrop.accept(providers, in: session, openInTab: true)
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
            if members.contains(where: { $0.id == hoveredPaneID }) { return 1 }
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
        let palette = isActive ? session.epubPalette(for: session.activeTab, systemIsDark: colorScheme == .dark) : nil
        let fixedScheme = isActive ? documentAppearances.colorScheme(for: session.activeTab?.kind) : nil
        let contentScheme = palette?.colorScheme ?? fixedScheme ?? colorScheme

        return ZStack {
            if isActive {
                ChromeTabShape()
                    .fill(palette?.background ?? AppSurfaceColors.focusedTabFill)
                    .overlay(
                        ChromeTabOutlineShape()
                            .stroke(AppSurfaceColors.tabOutlineStroke, lineWidth: 1)
                    )
                    .environment(\.colorScheme, contentScheme)
            }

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
                        .scaleEffect(isDraggedSub ? 1.03 : 1.0)
                        .shadow(color: isDraggedSub ? .black.opacity(0.24) : .clear, radius: 5, y: 2)
                        .offset(x: subOffsetX)
                        .animation(disableSubAnimation ? nil : .snappy(duration: 0.20), value: subOffsetX)
                        .animation(.easeOut(duration: 0.14), value: isDraggedSub)
                        .zIndex(isDraggedSub ? 50 : (session.uiState.activeTabID == tab.id ? 2 : 0))
                }
            }
            .padding(.horizontal, Self.splitSlotInnerPadding)
            .offset(y: -Self.contentLift)
            .environment(\.colorScheme, contentScheme)
        }
        .frame(width: width, height: Self.tabHeight)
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
                    FileTypeIconView(kind: tab.kind, url: tab.fileURL, size: 10.5)
                    Text(tab.title)
                        .font(.system(size: 11.5, weight: isFocused ? .semibold : .regular))
                        .foregroundStyle(.primary)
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
                .opacity(Self.contentOpacity(isActive: isFocused, isHovered: isHovered, highContrast: contrast == .increased))
                .frame(width: width, height: Self.splitSubTabHeight)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            isFocused
                                ? (session.epubPalette(for: tab, systemIsDark: colorScheme == .dark)?.background ?? AppSurfaceColors.focusedTabFill)
                                : (isHovered ? AppSurfaceColors.sidebarButtonHoverFill : Color.clear)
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
                    .frame(width: Self.splitCloseButton.size, height: Self.splitCloseButton.size)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, Self.splitCloseButton.trailing)
            .opacity(isFocused || isHovered ? 0.85 : 0)
            .help("Close Pane from Split")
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
        width: CGFloat,
        isDragged: Bool = false
    ) -> some View {
        let isActive = session.uiState.activeTabID == tab.id
        let isHovered = hoveredTabID == tab.id
        let isDirty = session.pdfDirtyTabs.contains(tab.id) || session.markdownDirtyTabs.contains(tab.id)
        let tag = session.tag(for: tab.filePath)
        let palette = isActive ? session.epubPalette(for: tab, systemIsDark: colorScheme == .dark) : nil
        let contentScheme = palette?.colorScheme
            ?? (isActive ? documentAppearances.colorScheme(for: tab.kind) : nil) ?? colorScheme

        return ZStack(alignment: .trailing) {
            Button {
                session.selectTab(tab.id)
            } label: {
                HStack(spacing: 6) {
                    if tab.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .help("Pinned tab")
                    }

                    FileTypeIconView(kind: tab.kind, url: tab.fileURL, size: 11.5)

                    Text(tab.title)
                        .font(.system(size: 12, weight: isActive ? .medium : .regular))
                        .foregroundStyle(Color.primary.opacity(isActive && activeState == .inactive ? 0.75 : 1))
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
                .opacity(Self.contentOpacity(isActive: isActive, isHovered: isHovered, highContrast: contrast == .increased))
                .offset(y: -1)
                .environment(\.colorScheme, contentScheme)
                .frame(width: width, height: Self.tabHeight)
                .background(
                    Group {
                        if isActive {
                            ChromeTabShape()
                                .fill(palette?.background ?? AppSurfaceColors.focusedTabFill)
                                .overlay(
                                    ChromeTabOutlineShape()
                                        .stroke(AppSurfaceColors.tabOutlineStroke, lineWidth: 1)
                                )
                                .environment(\.colorScheme, contentScheme)
                        } else if isHovered || isDragged {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(AppSurfaceColors.sidebarButtonHoverFill)
                                .padding(.horizontal, 4)
                                .padding(.top, 2)
                                .padding(.bottom, 4)
                        }
                    }
                )
                .contentShape(ChromeTabShape())
            }
            .buttonStyle(.plain)
            .help(tab.title)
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
                    .frame(width: Self.closeButton.size, height: Self.closeButton.size)
                    .background(
                        Circle().fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .environment(\.colorScheme, contentScheme)
            .opacity(isActive || isHovered ? 0.85 : 0)
            .offset(y: -Self.contentLift)
            .padding(.trailing, Self.closeButton.trailing)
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

/// The strip behind the tabs: the same Liquid Glass as the side panels, shaded darker than the document
/// so the focused tab stands out.
private struct TabStripGlass: ViewModifier {
    let isFullScreen: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let corner = AppGlassLayout.workspaceIslandShape.cornerSize.height
        let shape = UnevenRoundedRectangle(topLeadingRadius: corner, topTrailingRadius: corner, style: .circular)
        if isFullScreen {
            // `FullScreenNavigationView` lays one sheet of glass under this bar and the menu bar's space.
            content
        } else if reduceTransparency {
            content.clipShape(shape).background(Color(nsColor: AppSurfaceColors.tabStripTrackBackground), in: shape)
        } else {
            content.clipShape(shape).background { ClippedGlass(cornerRadius: corner).clipShape(shape) }
        }
    }
}

/// Glass whose lower edge is cut off. Glass draws a bright rim over whatever it holds, which along the bottom of
/// the strip is a line between the focused tab and its document. SwiftUI's `glassEffect` ignores `clipShape`.
private struct ClippedGlass: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> ClipView { ClipView(cornerRadius: cornerRadius) }
    func updateNSView(_ view: ClipView, context: Context) {}

    final class ClipView: NSView {
        private let glass = NSGlassEffectView()

        init(cornerRadius: CGFloat) {
            super.init(frame: .zero)
            clipsToBounds = true
            glass.cornerRadius = cornerRadius
            addSubview(glass)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            let overhang = glass.cornerRadius * 2
            glass.frame = NSRect(x: 0, y: -overhang, width: bounds.width, height: bounds.height + overhang)
        }
    }
}
