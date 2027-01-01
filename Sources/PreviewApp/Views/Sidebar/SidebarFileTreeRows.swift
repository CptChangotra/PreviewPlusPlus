import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Directory Tree Row

struct SidebarInlineDraftRow: View {
    let draft: SidebarDraftRequest
    let depth: Int
    @Bindable var session: WorkspaceSessionController

    @State var name = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if draft.kind == .folder {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 10)
                } else {
                    Spacer().frame(width: 10)
                }

                InlineRenameTextField(
                    text: $name,
                    isDirectory: draft.kind == .folder,
                    placeholder: draft.kind == .folder ? "New Folder (or a/b/c)" : "File name (e.g. notes.md)",
                    onCommit: commit,
                    onCancel: { session.pendingSidebarDraft = nil }
                )
                .frame(height: 22)
                .onChange(of: name) { _, _ in
                    errorMessage = nil
                }

                Button(action: commit) {
                    Image(systemName: "checkmark")
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(draft.kind == .folder ? "Create Folder" : "Create File")

                Button {
                    session.pendingSidebarDraft = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Cancel")
            }
            .font(.system(size: 10))
            .buttonStyle(.borderless)
            .foregroundStyle(AppSurfaceColors.sidebarLabel)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.leading, 18)
            }
        }
        .padding(.leading, CGFloat(depth) * 14 + 6)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            session.pendingSidebarDraft = nil
            return
        }
        let result: Result<URL, Error> = switch draft.kind {
        case .folder:
            session.createSidebarFolder(named: trimmed, in: draft.parentDirectoryURL)
        case .file:
            session.createSidebarFile(named: trimmed, in: draft.parentDirectoryURL)
        }
        switch result {
        case .success:
            session.pendingSidebarDraft = nil
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

private final class RowFrameBox {
    var rect: CGRect = .zero
}

struct FileTreeRow: View {
    @Environment(AppCoordinator.self) var coordinator
    @State var isHovered = false
    @State private var renameText = ""
    @State private var renameError: String?
    @State private var frameBox = RowFrameBox()
    let node: FileTreeNode
    let depth: Int
    let parentFolder: URL?
    @Bindable var session: WorkspaceSessionController
    let dropTargetFrames: DropTargetFramesBox

    private var stdPath: String { node.id }
    var isSelected: Bool { session.selectedSidebarPaths.contains(stdPath) }
    private var isRenaming: Bool { session.renamingSidebarPath == stdPath }

    var body: some View {
        if node.isDirectory {
            let isExpanded = session.uiState.activeTagFilter != nil || session.expandedFolderPaths.contains(stdPath)
            let pod = depth == 0 ? session.pod(atFolder: node.url) : nil
            let isMissing = pod != nil && session.unavailablePodPaths.contains(stdPath)
            let hasNestedDraft = session.pendingSidebarDraft?.parentDirectoryURL.standardizedFileURL.path == stdPath
            VStack(alignment: .leading, spacing: 1) {
                if isRenaming {
                    inlineRenameRow(isDirectory: true)
                        .modifier(dropTile(node.url, isFolderRow: true))
                } else {
                    Button {
                        let modifiers = NSEvent.modifierFlags
                        session.isSidebarInteractionActive = true
                        session.handleSidebarSelectionClick(for: node, modifiers: modifiers)
                        if !modifiers.contains(.shift) && !modifiers.contains(.option) {
                            withAnimation(.easeOut(duration: 0.14)) {
                                session.toggleFolderExpanded(node.url)
                            }
                        }
                        // Vim's keys carry on from the folder that was clicked.
                        if session.isVimEnabled { session.focusSidebar() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .frame(width: 10)
                            if pod != nil {
                                Image(systemName: isMissing ? "exclamationmark.triangle" : "circle.hexagongrid")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(isMissing ? "Pod, folder not found" : "Pod")
                            }
                            Text(node.name)
                                .font(.system(size: 12.5))
                                .opacity(isMissing ? 0.55 : 1)
                                .foregroundStyle(isHovered ? AppSurfaceColors.sidebarLabelHovered : AppSurfaceColors.sidebarLabel)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.leading, CGFloat(depth) * 14 + 6)
                        .padding(.trailing, 6)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(rowBackground)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(pod == nil ? "" : isMissing
                        ? "Folder not found: \(node.url.path). Right-click to choose its new location."
                        : node.url.path)
                    .id(stdPath)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named("workspaceWindow"))
                    } action: { frame in
                        frameBox.rect = frame
                    }
                    .onHover(perform: updateHover)
                    .modifier(dropTile(node.url, isFolderRow: true))
                    .contextMenu {
                        FolderContextMenu(session: session, folderURL: node.url, anchorWindowRect: frameBox.rect)
                    }
                }

                if let draft = session.pendingSidebarDraft, hasNestedDraft {
                    SidebarInlineDraftRow(draft: draft, depth: depth + 1, session: session)
                        .id(draft.id)
                        .modifier(dropTile(node.url))
                }
            }
        } else {
            let tag = session.tagsByPath[stdPath] ?? .none

            if isRenaming {
                inlineRenameRow(isDirectory: false)
                    .modifier(dropTile(parentFolder))
            } else {
                Button {
                    let modifiers = NSEvent.modifierFlags
                    session.isSidebarInteractionActive = true
                    session.handleSidebarSelectionClick(for: node, modifiers: modifiers)
                    if node.canOpen && !modifiers.contains(.shift) && !modifiers.contains(.option) {
                        session.openFile(node.url, inNewTab: modifiers.contains(.command))
                        session.isSidebarFocused = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        Spacer().frame(width: 10)
                        Text(node.url.deletingPathExtension().lastPathComponent)
                            .font(.system(size: 12.5))
                            .foregroundStyle(fileLabelColor)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if tag != .none {
                            Circle()
                                .fill(tag.swiftUIColor)
                                .frame(width: 7, height: 7)
                                .help(tag.displayName)
                        }

                        FileExtensionBadgeView(url: node.url)
                            .lineLimit(1)
                            .opacity(node.canOpen ? 1 : 0.7)
                    }
                    .padding(.leading, CGFloat(depth) * 14 + 6)
                    .padding(.trailing, 8)
                    .padding(.vertical, 4.5)
                    .background(rowBackground)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id(stdPath)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named("workspaceWindow"))
                } action: { frame in
                    frameBox.rect = frame
                }
                .accessibilityLabel(node.name)
                .accessibilityHint(node.canOpen ? "" : "Preview++ can’t open this file type.")
                .modifier(CommandFileHoverPreview(url: node.url))
                .background {
                    if node.canOpen && isHovered {
                        MiddleClickAction {
                            session.isSidebarInteractionActive = true
                            session.openFile(node.url, inNewTab: true)
                        }
                    }
                }
                .onHover(perform: updateHover)
                .onDrag { NSItemProvider(object: node.url as NSURL) }
                .modifier(dropTile(parentFolder))
                .contextMenu {
                    FileContextMenu(session: session, fileURL: node.url, anchorWindowRect: frameBox.rect)
                }
            }
        }
    }

    private func dropTile(_ folder: URL?, isFolderRow: Bool = false) -> SidebarFolderDropTile {
        SidebarFolderDropTile(
            folder: session.activeGroup == nil ? folder : nil,
            frames: dropTargetFrames,
            isInScrollView: true,
            isFolderRow: isFolderRow,
            root: session.workspace.rootURL
        )
    }

    private var fileLabelColor: Color {
        guard node.canOpen else { return Color(nsColor: .disabledControlTextColor) }
        return isHovered ? AppSurfaceColors.sidebarLabelHovered : AppSurfaceColors.sidebarLabel
    }

    private var rowBackground: some View {
        let isActiveOpenFile = !node.isDirectory
            && session.activeSidebarPath == stdPath
        let fill: Color = if isSelected {
            session.headerColor.swiftUIColor.opacity(session.isSidebarFocused ? 0.34 : 0.20)
        } else if isActiveOpenFile {
            AppSurfaceColors.sidebarButtonHoverFill
        } else if isHovered {
            AppSurfaceColors.sidebarButtonFill
        } else {
            Color.clear
        }
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(fill)
    }

    @ViewBuilder
    private func inlineRenameRow(isDirectory: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if isDirectory {
                    Image(systemName: session.isFolderExpanded(node.url) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 10)
                } else {
                    Spacer().frame(width: 10)
                }

                InlineRenameTextField(
                    text: $renameText,
                    isDirectory: isDirectory,
                    placeholder: node.name,
                    onCommit: commitRename,
                    onCancel: {
                        renameError = nil
                        session.renamingSidebarPath = nil
                    }
                )
                .frame(height: 22)
                .onChange(of: renameText) { _, _ in
                    renameError = nil
                }
            }
            .padding(.leading, CGFloat(depth) * 14 + 6)
            .padding(.trailing, 6)
            .padding(.vertical, 3)

            if let renameError {
                Text(renameError)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.leading, CGFloat(depth) * 14 + 24)
            }
        }
        .onAppear {
            renameText = node.name
            renameError = nil
        }
        .id(stdPath)
    }

    private func commitRename() {
        switch session.renameSidebarItem(at: node.url, to: renameText) {
        case .success:
            renameError = nil
        case .failure(let error):
            renameError = error.localizedDescription
        }
    }

    private func updateHover(_ hovering: Bool) {
        if isHovered != hovering { isHovered = hovering }
    }
}
