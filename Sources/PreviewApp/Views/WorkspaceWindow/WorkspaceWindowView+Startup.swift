import AppKit
import Combine
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewImage
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceWindowView {
    var emptyWelcomeCanvas: some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 42, weight: .ultraLight))
                .foregroundStyle(session.workspace.color.swiftUIColor)

            VStack(spacing: 5) {
                Text("Preview++")
                    .font(.title2.weight(.semibold))
                Text("Independent PDF reading, editing, and Markdown notes. Workspaces are optional.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button("Open File…", systemImage: "doc") {
                    session.openFilePanel()
                }
                .buttonStyle(.borderedProminent)

                Button("New (.md / .pdf)", systemImage: "square.and.pencil") {
                    session.presentNewDocumentPopup()
                }
                .buttonStyle(.bordered)

                Button("Open Workspace…", systemImage: "folder") {
                    session.openFolderPanel()
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                shortcutHint("⌘N", label: "New Window") {
                    let id = coordinator.createEmptyWindowID()
                    coordinator.presentWindow(for: id)
                }
                shortcutHint("⌘O", label: "Open File") {
                    session.openFilePanel()
                }
                shortcutHint("⌘⇧O", label: "Open Workspace") {
                    session.openFolderPanel()
                }
                shortcutHint("⌘B", label: "Sidebar") {
                    session.toggleLeftSidebar()
                }
                shortcutHint("⌘⌥B", label: "Tools") {
                    session.toggleRightInspector()
                }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
    }

    var workspaceCountdownOverlay: some View {
        let choosingFileWorkspace = session.workspaceOpenCandidates != nil
        let defaultWS = choosingFileWorkspace ? nil : coordinator.previousUsedWorkspace
        let defaultName = defaultWS?.name ?? "Previous Workspace"
        let defaultColor = defaultWS?.color.swiftUIColor ?? Color.accentColor

        return ZStack {
            Rectangle()
                .fill(.ultraThinMaterial.opacity(0.32))
                .overlay(Color.black.opacity(0.20))
                .ignoresSafeArea()
                .onTapGesture {
                    session.stayIndependentWindow()
                }

            TimelineView(.animation) { timeline in
                let duration = max(0.1, session.workspaceAutoOpenDuration)
                let startedAt = session.workspaceAutoOpenStartedAt ?? timeline.date
                let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                let remaining = max(0, duration - elapsed)
                let progress = max(0, min(1, remaining / duration))
                let displaySec = max(1, Int(ceil(remaining)))

                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .stroke(Color.primary.opacity(0.12), lineWidth: 3)
                            Circle()
                                .trim(from: 0, to: progress)
                                .stroke(defaultColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(displaySec)")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                        .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(choosingFileWorkspace ? "Open in a Workspace" : "Opening “\(defaultName)” in \(displaySec)s")
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()
                            Text(choosingFileWorkspace ? "Opening independently in \(displaySec)s unless you pick a workspace" : "Pick a workspace below, press 1–9, or stay independent (Esc)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 8)

                        Button("Stay Independent") {
                            session.stayIndependentWindow()
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    GeometryReader { barGeo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.10))
                            Capsule()
                                .fill(defaultColor)
                                .frame(width: max(0, barGeo.size.width * progress))
                        }
                    }
                    .frame(height: 3.5)

                    countdownSelectionList(defaultID: defaultWS?.id)
                }
                .padding(18)
                .frame(maxWidth: 460)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
            }
        }
    }

    @ViewBuilder
    private func countdownSelectionList(defaultID: UUID?) -> some View {
        let ordered = session.workspaceOpenCandidates ?? coordinator.workspaces
        let independentGroups = session.workspaceOpenCandidates == nil ? Array(coordinator.independentGroups.prefix(4)) : []
        let listHeight = min(
            385,
            CGFloat(max(1, ordered.count) * 39 + independentGroups.count * 36 + (independentGroups.isEmpty ? 0 : 23))
        )

        ScrollView {
            VStack(spacing: 5) {
                ForEach(ordered) { ws in
                    countdownWorkspaceRow(ws, isDefault: ws.id == defaultID)
                }

                if !independentGroups.isEmpty {
                    HStack {
                        Text("INDEPENDENT GROUPS")
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                    .padding(.top, 6)
                    .padding(.horizontal, 2)

                    ForEach(independentGroups) { group in
                        countdownGroupRow(group)
                    }
                }
            }
        }
        .frame(height: listHeight)
    }

    private func countdownWorkspaceRow(_ ws: Workspace, isDefault: Bool) -> some View {
        Button {
            session.chooseStartupWorkspace(ws)
        } label: {
            HStack(spacing: 8) {
                if let number = ws.number {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        )
                }
                Circle()
                    .fill(ws.color.swiftUIColor)
                    .frame(width: 8, height: 8)
                Text(ws.name)
                    .font(.system(size: 12.5, weight: isDefault ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let folderName = ws.rootURL?.lastPathComponent {
                    Text(folderName)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer()
                if isDefault {
                    Text("Last used")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isDefault ? Color.primary.opacity(0.08) : Color.primary.opacity(0.035))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func countdownGroupRow(_ group: WorkspaceGroup) -> some View {
        Button {
            session.chooseStartupGroup(group)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "t.square")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(group.color.swiftUIColor)
                    .frame(width: 16)
                Text(group.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text("\(group.filePaths.count) \(group.filePaths.count == 1 ? "file" : "files")")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func shortcutHint(_ keys: String, label: String, action: @escaping () -> Void) -> some View {
        WelcomeShortcutButton(keys: keys, label: label, action: action)
    }
}
