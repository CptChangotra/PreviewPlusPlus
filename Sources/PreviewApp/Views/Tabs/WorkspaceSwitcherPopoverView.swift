import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

/// Nested chevron workspace switcher: click a workspace to open it, or hover over it to reveal its groups underneath.
struct WorkspaceSwitcherPopoverView: View {
    @Environment(AppCoordinator.self) var coordinator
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
                        let wsPods = coordinator.pods(in: ws.id)
                        let hasChildren = !wsGroups.isEmpty || !wsPods.isEmpty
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

                                if hasChildren {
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
                                    .help("Show groups and Pods in \(ws.name)")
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

                            if isExpanded && hasChildren {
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
                                            Button("Open in New Window (Solo)") {
                                                onDismiss()
                                                DispatchQueue.main.async {
                                                    coordinator.openGroupInNewIndependentWindow(group)
                                                }
                                            }
                                        }
                                    }
                                    ForEach(wsPods) { pod in
                                        Button {
                                            session.revealPod(pod)
                                            onDismiss()
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: "circle.hexagongrid")
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(ws.color.swiftUIColor)
                                                    .frame(width: 14)
                                                Text(pod.name)
                                                    .font(.system(size: 12))
                                                    .lineLimit(1)
                                                Spacer()
                                            }
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 4)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityHint("Pod")
                                        .help(pod.folderPath)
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

                        sectionTitle("Solo Groups")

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
                                Button("Open in New Window (Solo)") {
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
                WorkspaceColorDots(selected: session.headerColor, size: 11, spacing: 6, ringWidth: 1.5) { color in
                    if var group = session.activeGroup {
                        group.color = color
                        coordinator.updateGroup(group)
                    } else {
                        var updated = session.workspace
                        updated.color = color
                        coordinator.updateWorkspace(updated)
                    }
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
    @Environment(AppCoordinator.self) var coordinator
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
