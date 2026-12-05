import PreviewCore
import SwiftUI

/// Left sidebar (`Cmd+B`) displaying workspace folder structure and workflow tag filters.
struct LeftSidebarView: View {
    @Bindable var session: WorkspaceSessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar

            tagFilterStrip
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            Divider().opacity(0.45)

            if session.workspace.rootURL == nil {
                emptyFolderState
            } else if session.fileTree.isEmpty {
                ContentUnavailableView(
                    session.uiState.activeTagFilter == nil ? "No Supported Files" : "No Matching Files",
                    systemImage: "folder",
                    description: Text("Add PDFs, Markdown notes, or images to this folder.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(session.fileTree) { node in
                            FileTreeRow(node: node, depth: 0, session: session)
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
                }
            }
        }
        .frame(minWidth: 215, idealWidth: 245, maxWidth: 320)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    private var headerBar: some View {
        HStack {
            Text(session.workspace.rootURL?.lastPathComponent ?? "Folder")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Button {
                session.presentNewDocumentPopup()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help("New Document (.md or .pdf) (⌘N)")

            Button {
                session.refreshFileTree()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.borderless)
            .help("Refresh Folder")

            Button {
                session.openFolderPanel()
            } label: {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help("Change Workspace Folder")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var tagFilterStrip: some View {
        HStack(spacing: 4) {
            filterChip(title: "All", tag: nil)
            filterChip(title: "Todo", tag: .todo)
            filterChip(title: "Doing", tag: .doing)
            filterChip(title: "Done", tag: .done)
        }
    }

    private func filterChip(title: String, tag: DocumentTag?) -> some View {
        let isSelected = session.uiState.activeTagFilter == tag
        return Button {
            session.setTagFilter(tag)
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? (tag?.swiftUIColor.opacity(0.22) ?? Color.primary.opacity(0.10)) : Color.clear)
                )
                .foregroundStyle(isSelected ? (tag?.swiftUIColor ?? .primary) : .secondary)
        }
        .buttonStyle(.plain)
    }

    private var emptyFolderState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Folder Linked")
                .font(.callout.weight(.medium))
            Text("Link a course or project folder to browse PDFs, notes, and images.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
            Button("Choose Folder…") {
                session.openFolderPanel()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FileTreeRow: View {
    let node: FileTreeNode
    let depth: Int
    @Bindable var session: WorkspaceSessionController

    @State private var isExpanded = true

    var body: some View {
        if node.isDirectory {
            VStack(alignment: .leading, spacing: 1) {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 10)
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                            .foregroundStyle(session.workspace.color.swiftUIColor)
                        Text(node.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.leading, CGFloat(depth) * 14 + 6)
                    .padding(.trailing, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    ForEach(node.children) { child in
                        FileTreeRow(node: child, depth: depth + 1, session: session)
                    }
                }
            }
        } else {
            let isActive = session.activeTab?.filePath == node.url.path
            let tag = session.tag(for: node.url.path)

            Button {
                session.openFile(node.url)
            } label: {
                HStack(spacing: 6) {
                    Spacer().frame(width: 10)
                    Image(systemName: node.kind.systemImage)
                        .font(.system(size: 12))
                        .foregroundStyle(isActive ? session.workspace.color.swiftUIColor : .secondary)
                    Text(node.name)
                        .font(.system(size: 12.5, weight: isActive ? .medium : .regular))
                        .lineLimit(1)
                    Spacer()
                    if tag != .none {
                        Circle()
                            .fill(tag.swiftUIColor)
                            .frame(width: 7, height: 7)
                            .help(tag.displayName)
                    }
                }
                .padding(.leading, CGFloat(depth) * 14 + 6)
                .padding(.trailing, 8)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isActive ? session.workspace.color.swiftUIColor.opacity(0.15) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Open in Tab") {
                    session.openFile(node.url)
                }
                Button("Open in Split Pane") {
                    session.openFileInSplitPane(node.url)
                }
                Divider()
                Menu("Tag") {
                    ForEach(DocumentTag.allCases) { option in
                        Button {
                            session.setTag(option, for: node.url)
                        } label: {
                            Label(option.displayName, systemImage: option.symbolName)
                        }
                    }
                }
                Divider()
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([node.url])
                }
            }
        }
    }
}
