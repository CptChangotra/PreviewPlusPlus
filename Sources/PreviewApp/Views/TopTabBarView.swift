import PreviewCore
import SwiftUI

/// Top bar placing the Workspace name next to the macOS traffic lights and the tabs directly inline.
struct TopTabBarView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.openWindow) private var openWindow
    @Bindable var session: WorkspaceSessionController

    var onRequestNewWorkspace: () -> Void

    @State private var showSearchPopover = false

    var body: some View {
        HStack(spacing: 8) {
            // Leave exact breathing room for macOS window traffic lights
            Spacer().frame(width: 70)

            workspaceMenuPill

            Divider()
                .frame(height: 16)
                .opacity(0.45)

            // Inline scrollable tabs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(session.tabs) { tab in
                        tabChip(tab)
                    }
                }
                .padding(.vertical, 4)
            }

            Spacer(minLength: 8)

            // Trailing minimal utility controls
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

                Menu {
                    Button("New Markdown Note", systemImage: "square.and.pencil") {
                        session.createNewMarkdownNote()
                    }
                    Button("Open File…", systemImage: "doc") {
                        session.openFilePanel()
                    }
                    Button("Set Workspace Folder…", systemImage: "folder") {
                        session.openFolderPanel()
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 26, height: 26)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("New Note or Open File")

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
            .padding(.trailing, 10)
        }
        .frame(height: 40)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.5)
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
            .padding(.vertical, 4)
            .background(
                session.workspace.color.swiftUIColor.opacity(0.14),
                in: Capsule()
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Switch Workspace or Color")
    }

    private func tabChip(_ tab: TabState) -> some View {
        let isActive = session.uiState.activeTabID == tab.id
        let isDirty = session.pdfDirtyTabs.contains(tab.id) || session.markdownDirtyTabs.contains(tab.id)
        let tag = session.tag(for: tab.filePath)

        return HStack(spacing: 6) {
            Image(systemName: tab.kind.systemImage)
                .font(.system(size: 11))
                .foregroundStyle(isActive ? session.workspace.color.swiftUIColor : .secondary)

            Text(tab.title)
                .font(.system(size: 12, weight: isActive ? .medium : .regular))
                .lineLimit(1)
                .frame(maxWidth: 160, alignment: .leading)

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

            Button {
                session.closeTab(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 15, height: 15)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isActive ? 0.85 : 0.45)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isActive ? Color(nsColor: .controlBackgroundColor) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isActive ? Color.primary.opacity(0.09) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            session.selectTab(tab.id)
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
