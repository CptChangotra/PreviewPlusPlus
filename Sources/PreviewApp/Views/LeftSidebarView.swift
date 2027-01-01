import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

/// The buttons at the bottom of the left pane. Resting the pointer on one names it. The label is drawn here
/// because the text of a macOS tooltip can't be made larger.
struct SidebarSpaceSwitcher: View {
    @Bindable var session: WorkspaceSessionController
    let spaces: [SidebarSpace]
    @State var hoveredSpace: SidebarSpace?
    @State private var spaceToName: SidebarSpace?
    @State var namedSpace: SidebarSpace?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 6) {
            ForEach(spaces) { space in
                button(for: space)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .overlay(alignment: .top) {
            if let namedSpace, spaces.contains(namedSpace) {
                HoverLabel(title: namedSpace.fullTitle, shortcut: "⌥\(namedSpace.shortcutKey)", isHighContrast: contrast == .increased)
                    .fixedSize()
                    // No height of its own, so it grows upwards and never covers the buttons.
                    .frame(height: 0, alignment: .bottom)
                    .offset(y: -4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .zIndex(1)
        .modifier(HoverLabelDelay(hovered: spaceToName, named: $namedSpace))
    }

    private func button(for space: SidebarSpace) -> some View {
        let isActive = session.visibleSidebarSpace == space
        let isHovered = hoveredSpace == space
        return Button {
            spaceToName = nil
            withAnimation(.easeOut(duration: 0.14)) {
                session.selectSidebarSpace(space)
            }
        } label: {
            Image(systemName: space.symbolName)
                .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                .foregroundStyle(
                    isActive
                        ? session.headerColor.swiftUIColor.readableLabel
                        : (isHovered ? AppSurfaceColors.sidebarLabelHovered : AppSurfaceColors.sidebarLabel)
                )
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: ChromeButton.cornerRadius, style: .continuous)
                        .fill(
                            isActive
                                ? session.headerColor.swiftUIColor.opacity(ChromeButton.selectedFillOpacity)
                                : (isHovered ? AppSurfaceColors.sidebarButtonHoverFill : AppSurfaceColors.sidebarButtonFill)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredSpace = space
                spaceToName = space
            } else if hoveredSpace == space {
                hoveredSpace = nil
                spaceToName = nil
            }
        }
        .accessibilityLabel(space.fullTitle)
        .accessibilityHint("⌥\(space.shortcutKey)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// Workspace files, document navigation, and tabs in the left pane.
struct LeftSidebarView: View {
    @Environment(AppCoordinator.self) var coordinator
    @Bindable var session: WorkspaceSessionController
    let dropTargetFrames: DropTargetFramesBox

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch session.visibleSidebarSpace {
                case .directory:
                    directorySpaceView
                case .pdfPages:
                    PDFPagesGridSpaceView(session: session)
                case .notes:
                    NotesAndHighlightsSpaceView(session: session)
                case .outline:
                    TableOfSectionsSpaceView(session: session)
                case .verticalTabs:
                    GeometryReader { geometry in
                        VerticalTabsSpaceView(session: session, availableHeight: geometry.size.height)
                    }
                case nil:
                    ContentUnavailableView(
                        "No Left Pane Spaces",
                        systemImage: "sidebar.left",
                        description: Text("Enable a space in Settings → Panels.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !coordinator.appSettings.visibleSidebarSpaces.isEmpty {
                Divider().opacity(0.45)
                SidebarSpaceSwitcher(session: session, spaces: coordinator.appSettings.visibleSidebarSpaces)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollContentBackground(.hidden)
        .overlay(alignment: .top) {
            if session.isSidebarFocused { FocusedPaneLine(color: session.headerColor.swiftUIColor) }
        }
        .onChange(of: session.workspace.rootURL) { _, _ in
            session.pendingSidebarDraft = nil
            session.renamingSidebarPath = nil
        }
        .onChange(of: session.activeGroup?.id) { _, _ in
            session.pendingSidebarDraft = nil
            session.renamingSidebarPath = nil
        }
        .onChange(of: session.pendingSidebarDraft?.id) { _, _ in
            if let draft = session.pendingSidebarDraft {
                session.expandedFolderPaths.insert(draft.parentDirectoryURL.standardizedFileURL.path)
            }
        }
    }

    // MARK: - Space 1: Directory View

    private var directorySpaceView: some View {
        VStack(alignment: .leading, spacing: 0) {
            directoryHeaderBar
                .modifier(SidebarFolderDropTile(
                    folder: session.activeGroup == nil ? session.workspace.rootURL : nil,
                    frames: dropTargetFrames,
                    isInScrollView: false
                ))

            tagFilterStrip
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            Divider().opacity(0.45)

            if let deniedURL = session.permissionDeniedFolderURL {
                VStack(spacing: 10) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    Text("Permission Needed")
                        .font(.callout.weight(.semibold))
                    Text("macOS denied access to “\(deniedURL.lastPathComponent)”.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        Button("Grant Access…") {
                            session.promptAccessForDeniedWorkspaceFolder()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Privacy Settings") {
                            LocationPermissionPrompter.shared.openPrivacyFilesAndFoldersSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if session.activeGroup == nil && session.workspace.rootURL == nil && session.fileTree.isEmpty {
                emptyFolderState
            } else if session.fileTree.isEmpty && session.pendingSidebarDraft == nil {
                ContentUnavailableView(
                    session.activeGroup != nil
                        ? (session.uiState.activeTagFilter == nil ? "Empty Group" : "No Matching Files")
                        : (session.uiState.activeTagFilter == nil ? "Empty Folder" : "No Matching Files"),
                    systemImage: session.activeGroup != nil ? "rectangle.stack" : "folder",
                    description: Text(
                        session.activeGroup != nil
                            ? "Drop files here to add them to this group."
                            : "Drop files here to copy them into this folder."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .contextMenu {
                    WorkspaceContextMenu(session: session)
                }
            } else {
                directoryRows
            }
        }
    }

    private var directoryRows: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let draft = session.pendingSidebarDraft,
                       let root = session.workspace.rootURL,
                       draft.parentDirectoryURL.standardizedFileURL.path == root.standardizedFileURL.path {
                        SidebarInlineDraftRow(draft: draft, depth: 0, session: session)
                            .id(draft.id)
                    }
                    ForEach(session.visibleSidebarRows()) { row in
                        FileTreeRow(node: row.node, depth: row.depth, parentFolder: row.parentFolder,
                                    session: session, dropTargetFrames: dropTargetFrames)
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .persistVerticalScrollOffset(
                    contextKey: "left:\(session.workspace.id.uuidString):\(session.activeGroup?.id.uuidString ?? "ws"):directory",
                    storedOffsetY: session.uiState.leftScrollOffsetY,
                    onScrollOffsetChanged: { session.updateLeftSidebarScrollOffset($0) }
                )
            }
            .background {
                SidebarDropRegion(frames: dropTargetFrames, kind: .viewport)
            }
            .background(
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        session.isSidebarInteractionActive = true
                        session.selectedSidebarPaths.removeAll()
                    }
            )
            // On the scroll view itself: it covers its background, which never gets the right-click.
            .contextMenu {
                WorkspaceContextMenu(session: session)
            }
            .task(id: session.pendingSidebarDraft?.id) {
                guard let id = session.pendingSidebarDraft?.id else { return }
                await Task.yield()
                guard !Task.isCancelled, session.pendingSidebarDraft?.id == id else { return }
                reader.scrollTo(id, anchor: .center)
            }
            .onChange(of: session.revealScrollTargetPath) { _, path in
                guard let path else { return }
                if session.isSidebarFocused {
                    // Stepping with Vim's keys scrolls only as far as needed.
                    reader.scrollTo(path)
                } else {
                    withAnimation(.easeOut(duration: 0.16)) {
                        reader.scrollTo(path, anchor: .center)
                    }
                }
                session.revealScrollTargetPath = nil
            }
            .onKeyPress(keys: [.return]) { press in
                guard session.isSidebarInteractionActive,
                      session.renamingSidebarPath == nil,
                      session.pendingSidebarDraft == nil,
                      let path = session.lastSelectedSidebarPath ?? session.selectedSidebarPaths.first else {
                    return .ignored
                }
                let url = URL(fileURLWithPath: path).standardizedFileURL
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
                      DocumentKind.detect(for: url) != .unsupported else {
                    return .ignored
                }
                session.openFile(url, inNewTab: press.modifiers.contains(.command))
                return .handled
            }
        }
    }

    private func startFolderDraft() {
        guard session.activeGroup == nil, let root = session.workspace.rootURL else { return }
        session.pendingSidebarDraft = SidebarDraftRequest(kind: .folder, parentDirectoryURL: root)
    }

    private var directoryHeaderBar: some View {
        HStack(alignment: .center, spacing: 4) {
            Text(session.activeGroup?.name ?? session.workspace.rootURL?.lastPathComponent ?? "Folder")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if session.isWorkspaceGraphEnabled {
                Button {
                    session.openGraphTab()
                } label: {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 12))
                        .foregroundStyle(AppSurfaceColors.headerIcon)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Graph View")
                .hoverLabel("Graph View", shortcut: "⌘⌥⇧G")
            }

            if session.canAddPod {
                Button {
                    session.choosePodFolder()
                } label: {
                    Image(systemName: "circle.hexagongrid")
                        .font(.system(size: 12))
                        .foregroundStyle(AppSurfaceColors.headerIcon)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Pod")
                .hoverLabel("Add Pod")
            }

            if session.activeGroup == nil {
                Button {
                    session.requestNewGroup()
                } label: {
                    Image(systemName: "t.square")
                        .font(.system(size: 12))
                        .foregroundStyle(AppSurfaceColors.headerIcon)
                        .offset(y: 1)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(width: 20, height: 20, alignment: .center)
                .accessibilityLabel("New Group")
                .hoverLabel("New Group")
            } else {
                Button {
                    session.openFilePanel()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppSurfaceColors.headerIcon)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add File to Group")
                .hoverLabel("Add File to Group")

                Button {
                    session.exitGroup()
                } label: {
                    Image(systemName: "arrow.uturn.left")
                        .font(.system(size: 11))
                        .foregroundStyle(AppSurfaceColors.headerIcon)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Exit Group")
                .hoverLabel("Exit Group")
            }

            Button {
                session.presentNewDocumentPopup()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12))
                    .foregroundStyle(AppSurfaceColors.headerIcon)
                    .frame(width: 20, height: 20, alignment: .center)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Document")
            .hoverLabel("New Document (.md or .pdf)", shortcut: "⌘⌥N")

            if session.activeGroup == nil {
                Button(action: startFolderDraft) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 12))
                        .foregroundStyle(AppSurfaceColors.headerIcon)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(session.workspace.rootURL == nil || session.permissionDeniedFolderURL != nil)
                .accessibilityLabel("New Folder")
                .hoverLabel("New Folder")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .contextMenu {
            WorkspaceContextMenu(session: session)
        }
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
        ChromeButton(
            title: title,
            isSelected: session.uiState.activeTagFilter == tag,
            tint: tag?.swiftUIColor
        ) {
            session.setTagFilter(tag)
        }
    }

    private var emptyFolderState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Workspace Folder Linked")
                .font(.callout.weight(.medium))
            Text("Preview++ opens files in Solo windows by default. Optionally link a folder to browse files.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
            Button("Open Workspace Folder…") {
                session.openFolderPanel()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .contextMenu {
            WorkspaceContextMenu(session: session)
        }
    }
}
