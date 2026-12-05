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

    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.openWindow) private var openWindow
    @Bindable var session: WorkspaceSessionController

    var onRequestNewWorkspace: () -> Void

    @State private var showSearchPopover = false
    @State private var hoveredTabID: UUID?

    var body: some View {
        ZStack(alignment: .bottom) {
            // Subtle titlebar track + bottom seam behind tabs; active Chrome tab paints over the seam.
            Rectangle()
                .fill(.bar)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 1)
                }

            HStack(alignment: .center, spacing: 8) {
                // Exact clearance for traffic lights vertically centered at barHeight / 2
                Spacer().frame(width: 72)

                workspaceMenuPill
                    .frame(maxHeight: .infinity, alignment: .center)

                Divider()
                    .frame(height: 16)
                    .opacity(0.4)

                // Chrome-style protruding tabs anchored to the bottom seam
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: -4) {
                        ForEach(Array(session.tabs.enumerated()), id: \.element.id) { index, tab in
                            chromeTabItem(tab, index: index)
                        }
                    }
                    .padding(.horizontal, 4)
                    .frame(height: Self.barHeight, alignment: .bottom)
                }
                .frame(height: Self.barHeight, alignment: .bottom)

                Spacer(minLength: 8)

                // Trailing utility controls vertically centered in the titlebar
                trailingControls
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
                    showSearchPopover.toggle()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .help("Find in PDF")
                .popover(isPresented: $showSearchPopover, arrowEdge: .bottom) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search PDF…", text: $session.pdfSearchQuery)
                            .textFieldStyle(.plain)
                            .frame(width: 190)
                        if !session.pdfSearchQuery.isEmpty {
                            Button {
                                session.pdfSearchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                }
            }

            Button {
                session.presentNewDocumentPopup()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .help("New Document (.md or .pdf) (⌘N)")

            aiKillSwitchButton

            Button {
                session.splitFocusedPane()
            } label: {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 12.5))
                    .foregroundStyle(session.panes.count > 1 ? .primary : .secondary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .disabled(session.tabs.isEmpty || !session.canAddSplitPane)
            .help(
                session.canAddSplitPane
                    ? "Split Pane (⌘\\) — fits up to \(session.maxVisiblePaneCount) panes (min \(Int(session.minimumPaneWidth)) pt)"
                    : "Window width fits up to \(session.maxVisiblePaneCount) pane(s) at \(Int(session.minimumPaneWidth)) pt minimum"
            )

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
        Menu {
            Section("Workspaces") {
                ForEach(coordinator.workspaces) { ws in
                    Button {
                        session.switchWorkspace(to: ws)
                    } label: {
                        HStack {
                            Image(systemName: ws.id == session.workspace.id ? "checkmark.circle.fill" : "circle.fill")
                            Text(ws.name)
                        }
                    }
                }
            }

            Divider()

            Button("Select Workspace Vault…", systemImage: "folder") {
                session.openFolderPanel()
            }

            Menu("Workspace Color") {
                ForEach(WorkspaceColor.allCases) { color in
                    Button {
                        var updated = session.workspace
                        updated.color = color
                        coordinator.updateWorkspace(updated)
                    } label: {
                        HStack {
                            Text(color.displayName)
                            if session.workspace.color == color {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }

            Menu("Open in New Window") {
                ForEach(coordinator.workspaces) { ws in
                    Button(ws.name) {
                        openWindow(value: ws.id)
                    }
                }
            }

            Divider()

            Button("New Workspace…", systemImage: "plus.rectangle.on.folder") {
                onRequestNewWorkspace()
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(session.workspace.color.swiftUIColor)
                    .frame(width: 8, height: 8)
                Text(session.workspace.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                session.workspace.color.swiftUIColor.opacity(0.14),
                in: Capsule()
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Switch Workspace, Vault, or Color")
    }

    private func chromeTabItem(_ tab: TabState, index: Int) -> some View {
        let isActive = session.uiState.activeTabID == tab.id
        let isHovered = hoveredTabID == tab.id
        let isDirty = session.pdfDirtyTabs.contains(tab.id) || session.markdownDirtyTabs.contains(tab.id)
        let tag = session.tag(for: tab.filePath)

        let nextTab = index + 1 < session.tabs.count ? session.tabs[index + 1] : nil
        let nextIsActive = nextTab?.id == session.uiState.activeTabID
        let nextIsHovered = nextTab?.id == hoveredTabID
        let showTrailingSeparator = !isActive && !isHovered && !nextIsActive && !nextIsHovered && nextTab != nil

        return ZStack(alignment: .trailing) {
            Button {
                session.selectTab(tab.id)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: tab.kind.systemImage)
                        .font(.system(size: 11))
                        .foregroundStyle(isActive ? session.workspace.color.swiftUIColor : .secondary)

                    Text(tab.title)
                        .font(.system(size: 12, weight: isActive ? .medium : .regular))
                        .foregroundStyle(isActive ? .primary : .secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 155, alignment: .leading)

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
                    Spacer().frame(width: 14)
                }
                .padding(.leading, 16)
                .padding(.trailing, 14)
                .frame(height: 34)
                .background(
                    Group {
                        if isActive {
                            ChromeTabShape()
                                .fill(Color(nsColor: .windowBackgroundColor))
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
                session.closeTab(tab.id)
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
            .padding(.trailing, 12)

            if showTrailingSeparator {
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 1, height: 15)
                    .padding(.trailing, 2)
                    .allowsHitTesting(false)
            }
        }
        .zIndex(isActive ? 2 : (isHovered ? 1 : 0))
        .onHover { hovering in
            hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
        }
        .contextMenu {
            Button("Open in Split Pane", systemImage: "rectangle.split.2x1") {
                session.splitFocusedPane(withTabID: tab.id)
            }
            .disabled(!session.canAddSplitPane)
            Button("Close Tab", systemImage: "xmark") {
                session.closeTab(tab.id)
            }
        }
    }

    private var aiKillSwitchButton: some View {
        Button {
            coordinator.toggleAIEnabled()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: coordinator.appSettings.isAIEnabled ? "sparkles" : "nosign")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(coordinator.appSettings.isAIEnabled ? "AI On" : "AI Off")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(coordinator.appSettings.isAIEnabled ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule().fill(
                    coordinator.appSettings.isAIEnabled
                        ? Color.accentColor.opacity(0.14)
                        : Color.secondary.opacity(0.10)
                )
            )
        }
        .buttonStyle(.plain)
        .help(coordinator.appSettings.isAIEnabled ? "Click to disable all AI features" : "All AI features are disabled")
    }
}
