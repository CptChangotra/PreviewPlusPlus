import AppKit
import PreviewCore
import SwiftUI

struct WorkspaceContextMenu: View {
    @Bindable var session: WorkspaceSessionController

    private var rootURL: URL? { session.workspace.rootURL }
    private var isReadOnly: Bool { rootURL.map { session.isReadOnly(at: $0) } ?? true }

    var body: some View {
        if let rootURL {
            Button("New File…", systemImage: "doc.badge.plus") {
                session.pendingSidebarDraft = SidebarDraftRequest(kind: .file, parentDirectoryURL: rootURL)
            }
            .disabled(isReadOnly)

            Button("New Folder", systemImage: "folder.badge.plus") {
                session.pendingSidebarDraft = SidebarDraftRequest(kind: .folder, parentDirectoryURL: rootURL)
            }
            .disabled(isReadOnly)

            Button("New Markdown File", systemImage: "doc.text") {
                session.createUntitledMarkdownFile(in: rootURL)
            }
            .disabled(isReadOnly)

            Divider()
        } else {
            Button("Open Workspace Folder…", systemImage: "folder.badge.gearshape") {
                session.openFolderPanel()
            }
            Divider()
        }

        if session.canAddPod {
            Button("Add Pod…", systemImage: "circle.hexagongrid") {
                session.choosePodFolder()
            }
            .help("Search and link to a folder outside this workspace")
            Divider()
        }

        Button("Find in Workspace…", systemImage: "magnifyingglass") {
            session.openSearch(inFolder: nil)
        }

        Button("Open Graph View", systemImage: "point.3.connected.trianglepath.dotted") {
            session.openGraphTab()
        }
        .disabled(!session.isWorkspaceGraphEnabled)
        .help("Open a workspace to use the graph")

        if let rootURL {
            Button("Reveal in Finder", systemImage: "finder") {
                NSWorkspace.shared.activateFileViewerSelecting([rootURL])
            }

            Button("Copy Path", systemImage: "link") {
                FilePasteboardHelper.copyStrings([rootURL.standardizedFileURL.path])
            }

            Button("Paste", systemImage: "doc.on.clipboard") {
                session.pasteSidebarItems(into: rootURL)
            }
            .disabled(isReadOnly || !FilePasteboardHelper.hasFileURLsOnPasteboard)
        }

        Button("Refresh", systemImage: "arrow.clockwise") {
            session.refreshFileTree()
        }

        Button("Collapse All", systemImage: "chevron.up.square") {
            session.collapseAllFolders()
        }
        .disabled(session.expandedFolderPaths.isEmpty)

        if rootURL != nil || !session.isTemporaryWindow {
            Divider()
            Button("Close Workspace", systemImage: "xmark.circle") {
                session.closeWorkspaceInWindow()
            }
        }
    }
}

struct FolderContextMenu: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController
    let folderURL: URL
    var anchorWindowRect: CGRect = .zero

    private var targets: [URL] {
        session.selectedSidebarURLs(fallbackURL: folderURL)
    }

    private var isMultiSelect: Bool {
        targets.count > 1
    }

    private var isParentReadOnly: Bool {
        session.isReadOnly(at: folderURL.deletingLastPathComponent())
    }

    private var isFolderReadOnly: Bool {
        session.isReadOnly(at: folderURL)
    }

    var body: some View {
        if let pod = session.pod(atFolder: folderURL) {
            PodContextMenu(session: session, pod: pod)
        } else if isMultiSelect {
            MultiSelectSidebarMenuItems(session: session, targets: targets, anchorWindowRect: anchorWindowRect)
        } else {
            Button("New File…", systemImage: "doc.badge.plus") {
                session.pendingSidebarDraft = SidebarDraftRequest(kind: .file, parentDirectoryURL: folderURL)
            }
            .disabled(isFolderReadOnly)

            Button("New Folder", systemImage: "folder.badge.plus") {
                session.pendingSidebarDraft = SidebarDraftRequest(kind: .folder, parentDirectoryURL: folderURL)
            }
            .disabled(isFolderReadOnly)

            Button("New Markdown File", systemImage: "doc.text") {
                session.createUntitledMarkdownFile(in: folderURL)
            }
            .disabled(isFolderReadOnly)

            Divider()

            Button("Find in Folder…", systemImage: "magnifyingglass") {
                session.openSearch(inFolder: folderURL)
            }

            Button("Reveal in Finder", systemImage: "finder") {
                NSWorkspace.shared.activateFileViewerSelecting([folderURL])
            }

            Button("Open in Terminal", systemImage: "terminal") {
                OpenWithAppHelper.openInTerminal(directoryURL: folderURL)
            }

            Button("Open in New Window (Solo)", systemImage: "macwindow.badge.plus") {
                coordinator.openDirectoryInNewIndependentWindow(folderURL)
            }

            Divider()

            Button("Rename", systemImage: "pencil") {
                session.renamingSidebarPath = folderURL.standardizedFileURL.path
            }
            .disabled(isParentReadOnly)

            Button("Duplicate", systemImage: "plus.square.on.square") {
                session.duplicateSidebarItems([folderURL])
            }
            .disabled(isParentReadOnly)

            Button("Copy", systemImage: "doc.on.doc") {
                FilePasteboardHelper.copyFiles([folderURL])
            }

            Button("Paste", systemImage: "doc.on.clipboard") {
                session.pasteSidebarItems(into: folderURL)
            }
            .disabled(isFolderReadOnly || !FilePasteboardHelper.hasFileURLsOnPasteboard)

            Button("Copy Path", systemImage: "link") {
                FilePasteboardHelper.copyStrings([folderURL.standardizedFileURL.path])
            }

            Button("Copy Relative Path", systemImage: "link.badge.plus") {
                FilePasteboardHelper.copyStrings([session.relativePath(for: folderURL)])
            }

            Button("Get Info", systemImage: "info.circle") {
                FinderInfoHelper.showGetInfo(for: [folderURL])
            }

            Divider()

            Button("Expand All Children", systemImage: "chevron.down.square") {
                session.expandAllChildren(of: folderURL)
            }

            Button("Collapse All Children", systemImage: "chevron.up.square") {
                session.collapseAllChildren(of: folderURL)
            }

            Divider()

            Button("Move to Trash", systemImage: "trash", role: .destructive) {
                session.trashSidebarItems([folderURL])
            }
            .disabled(isParentReadOnly)
        }
    }
}

/// A Pod's folder belongs to the user, so nothing here renames, moves, or deletes it.
private struct PodContextMenu: View {
    @Bindable var session: WorkspaceSessionController
    let pod: WorkspacePod

    var body: some View {
        let isAvailable = !session.unavailablePodPaths.contains(pod.folderURL.path)

        Button("Find in Pod…", systemImage: "magnifyingglass") {
            session.openSearch(inFolder: pod.folderURL)
        }
        .disabled(!isAvailable)

        Button("Reveal in Finder", systemImage: "finder") {
            NSWorkspace.shared.activateFileViewerSelecting([pod.folderURL])
        }
        .disabled(!isAvailable)

        Button("Copy Path", systemImage: "link") {
            FilePasteboardHelper.copyStrings([pod.folderURL.path])
        }

        Divider()

        Button("Expand All Children", systemImage: "chevron.down.square") {
            session.expandAllChildren(of: pod.folderURL)
        }

        Button("Collapse All Children", systemImage: "chevron.up.square") {
            session.collapseAllChildren(of: pod.folderURL)
        }

        Divider()

        Button("Change Folder…", systemImage: "folder.badge.gearshape") {
            session.choosePodFolder(for: pod)
        }

        Button("Remove Pod", systemImage: "minus.circle") {
            session.removePod(pod)
        }
    }
}

struct FileContextMenu: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController
    let fileURL: URL
    var anchorWindowRect: CGRect = .zero

    private var targets: [URL] {
        session.selectedSidebarURLs(fallbackURL: fileURL)
    }

    private var isMultiSelect: Bool {
        targets.count > 1
    }

    private var isParentReadOnly: Bool {
        session.isReadOnly(at: fileURL.deletingLastPathComponent())
    }

    var body: some View {
        if isMultiSelect {
            MultiSelectSidebarMenuItems(session: session, targets: targets, anchorWindowRect: anchorWindowRect)
        } else {
            singleFileItems
        }
    }

    @ViewBuilder
    private var singleFileItems: some View {
        let kind = DocumentKind.detect(for: fileURL)
        let stdPath = fileURL.standardizedFileURL.path
        let openTab = session.tabs.first { URL(fileURLWithPath: $0.filePath).standardizedFileURL.path == stdPath }

        if kind != .unsupported {
            Button("Open", systemImage: "doc") {
                session.openFile(fileURL, inNewTab: false)
            }

            Button("Open in New Tab", systemImage: "plus.rectangle.on.rectangle") {
                session.openFile(fileURL, inNewTab: true)
            }

            Button("Open in Split Pane", systemImage: "rectangle.split.2x1") {
                session.openFileInSplitPane(fileURL)
            }

            let inPiP = session.isFileInPicture(fileURL)
            Button(
                inPiP ? "Close PiP" : "Open in PiP",
                systemImage: inPiP ? "pip.exit" : "pip.enter"
            ) {
                session.togglePictureInPicture(for: fileURL)
            }
            .disabled(!inPiP && !session.canShowPictureInPicture(for: fileURL))

            Button("Open in New Window (Solo)", systemImage: "macwindow.badge.plus") {
                coordinator.openInNewIndependentWindow(fileURL, from: session)
            }
        }

        let openWithApps = OpenWithAppHelper.applications(toOpen: fileURL)
        if !openWithApps.isEmpty {
            Menu("Open With", systemImage: "arrow.up.forward.app") {
                ForEach(openWithApps) { app in
                    Button {
                        OpenWithAppHelper.open([fileURL], withApplicationAt: app.url)
                    } label: {
                        Label {
                            Text(app.isDefault ? "\(app.name) (Default)" : app.name)
                        } icon: {
                            Image(nsImage: app.icon)
                        }
                    }
                }
            }
        }

        if kind == .markdown, let openTab {
            Button(
                session.markdownViewMode(for: openTab.id) == .readOnly ? "Switch to Edit View" : "Switch to Read Only",
                systemImage: session.markdownViewMode(for: openTab.id) == .readOnly ? "pencil" : "book"
            ) {
                session.selectTab(openTab.id)
                session.cycleMarkdownViewMode()
            }
        } else if kind == .epub, let openTab {
            Button("Show Table of Contents", systemImage: "list.bullet.indent") {
                session.selectTab(openTab.id)
                session.selectSidebarSpace(.outline)
            }
        }

        if session.externalFilePaths.contains(stdPath)
            || session.activeGroup != nil
            || !coordinator.groups.isEmpty {
            Divider()
            if session.externalFilePaths.contains(stdPath) {
                Button("Remove External File from Workspace", systemImage: "minus.circle") {
                    session.removeExternalFile(fileURL)
                }
            }
            if session.activeGroup != nil {
                Button("Remove from Group", systemImage: "folder.badge.minus") {
                    session.removeFileFromActiveGroup(fileURL)
                }
            } else if !coordinator.groups.isEmpty {
                Menu("Add to Group", systemImage: "t.square") {
                    ForEach(coordinator.groupsByName) { group in
                        Button(group.headerTitle(parentWorkspaceName: session.workspace.name)) {
                            session.addFile(fileURL, toGroup: group)
                        }
                    }
                }
            }
        }

        Divider()

        Menu("Tag", systemImage: "tag") {
            ForEach(DocumentTag.allCases) { option in
                Button {
                    session.setTag(option, for: fileURL)
                } label: {
                    Label(option.displayName, systemImage: option.symbolName)
                }
            }
        }

        Divider()

        Button("Rename", systemImage: "pencil") {
            session.renamingSidebarPath = stdPath
        }
        .disabled(isParentReadOnly)

        Button("Duplicate", systemImage: "plus.square.on.square") {
            session.duplicateSidebarItems([fileURL])
        }
        .disabled(isParentReadOnly)

        Button("Copy", systemImage: "doc.on.doc") {
            FilePasteboardHelper.copyFiles([fileURL])
        }

        Button("Copy Path", systemImage: "link") {
            FilePasteboardHelper.copyStrings([stdPath])
        }

        Button("Copy Relative Path", systemImage: "link.badge.plus") {
            FilePasteboardHelper.copyStrings([session.relativePath(for: fileURL)])
        }

        Button("Reveal in Finder", systemImage: "finder") {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        }

        Button("Get Info", systemImage: "info.circle") {
            FinderInfoHelper.showGetInfo(for: [fileURL])
        }

        Button("Share…", systemImage: "square.and.arrow.up") {
            SharePickerHelper.show(items: [fileURL], anchorWindowRect: anchorWindowRect)
        }

        Divider()

        Button("Move to Trash", systemImage: "trash", role: .destructive) {
            session.trashSidebarItems([fileURL])
        }
        .disabled(isParentReadOnly)
    }
}

private struct MultiSelectSidebarMenuItems: View {
    @Bindable var session: WorkspaceSessionController
    let targets: [URL]
    var anchorWindowRect: CGRect = .zero

    private var openableFiles: [URL] {
        targets.filter { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                && !isDir.boolValue && DocumentKind.detect(for: url) != .unsupported
        }
    }

    private var anyReadOnlyParent: Bool {
        targets.contains { session.isReadOnly(at: $0.deletingLastPathComponent()) }
    }

    var body: some View {
        let fileTargets = openableFiles
        if !fileTargets.isEmpty {
            Button("Open \(fileTargets.count) Files", systemImage: "doc.on.doc") {
                for url in fileTargets {
                    session.openFile(url, inNewTab: true)
                }
            }
            Divider()
        }

        Button("Duplicate \(targets.count) Items", systemImage: "plus.square.on.square") {
            session.duplicateSidebarItems(targets)
        }
        .disabled(anyReadOnlyParent)

        Button("Copy \(targets.count) Items", systemImage: "doc.on.doc") {
            FilePasteboardHelper.copyFiles(targets)
        }

        Button("Copy Paths", systemImage: "link") {
            FilePasteboardHelper.copyStrings(targets.map(\.path))
        }

        Button("Reveal in Finder", systemImage: "finder") {
            NSWorkspace.shared.activateFileViewerSelecting(targets)
        }

        Button("Share…", systemImage: "square.and.arrow.up") {
            SharePickerHelper.show(items: targets, anchorWindowRect: anchorWindowRect)
        }

        Divider()

        Button("Move \(targets.count) Items to Trash", systemImage: "trash", role: .destructive) {
            session.trashSidebarItems(targets)
        }
        .disabled(anyReadOnlyParent)
    }
}

struct TabContextMenu: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController
    let tab: TabState

    var body: some View {
        Button("Close Tab", systemImage: "xmark") {
            session.requestCloseTab(tab.id)
        }

        Button("Close Other Tabs", systemImage: "xmark.circle") {
            session.closeOtherTabs(keeping: tab.id)
        }
        .disabled(!session.canCloseOtherTabs(keeping: tab.id))

        Button("Close Tabs to the Right", systemImage: "arrow.right.to.line") {
            session.closeTabsToRight(of: tab.id)
        }
        .disabled(!session.canCloseTabsToRight(of: tab.id))

        Button("Close All Tabs", systemImage: "xmark.square") {
            session.closeAllTabs()
        }
        .disabled(session.tabs.isEmpty)

        Divider()

        Button(
            tab.isPinned ? "Unpin Tab" : "Pin Tab",
            systemImage: tab.isPinned ? "pin.slash" : "pin"
        ) {
            session.togglePinTab(tab.id)
        }

        Divider()

        SplitTabMenuItems(session: session, tab: tab)

        if let groupID = tab.splitGroupID {
            Button("Equalize Pane Sizes", systemImage: "rectangle.split.2x1") {
                session.equalizeSplitPaneSizes(in: groupID)
            }
        }

        let inPiP = session.isTabInPicture(tab.id)
        Button(
            inPiP ? "Close PiP" : "Open in PiP",
            systemImage: inPiP ? "pip.exit" : "pip.enter"
        ) {
            session.togglePictureInPicture(for: tab.id)
        }
        .disabled(!inPiP && !session.canShowPictureInPicture(for: tab.id))

        if tab.kind.isFile {
            Button("Open in New Window (Solo)", systemImage: "macwindow.badge.plus") {
                coordinator.openInNewIndependentWindow(tab.fileURL, from: session)
            }
        }

        Menu("Move to Window", systemImage: "macwindow.and.cursorarrow") {
            Button("New Window") {
                coordinator.moveTab(tab.id, from: session, to: .newWindow())
            }
            .disabled(session.isTemporaryWindow && session.tabs.count == 1)
            let others = coordinator.otherWindowSessions(than: session)
            if !others.isEmpty { Divider() }
            ForEach(others, id: \.tabDragSessionID) { other in
                Button(other.dockWindowTitle) {
                    coordinator.moveTab(tab.id, from: session, to: .window(other))
                }
            }
        }
        .disabled(tab.kind == .graph)

        Divider()

        Button("Move Tab Left", systemImage: "arrow.left") {
            session.moveTabStep(tab.id, direction: -1)
        }
        .disabled(!session.canMoveTabStep(tab.id, direction: -1))

        Button("Move Tab Right", systemImage: "arrow.right") {
            session.moveTabStep(tab.id, direction: 1)
        }
        .disabled(!session.canMoveTabStep(tab.id, direction: 1))

        if tab.kind == .markdown {
            Divider()
            Button("Toggle Edit / Read Only", systemImage: "book") {
                session.selectTab(tab.id)
                session.cycleMarkdownViewMode()
            }
        } else if tab.kind == .epub || tab.kind == .pdf {
            Divider()
            Button(
                tab.kind == .epub ? "Show Table of Contents" : "Show Table of Sections",
                systemImage: "list.bullet.indent"
            ) {
                session.selectTab(tab.id)
                session.selectSidebarSpace(.outline)
            }
        }

        if tab.kind.isFile {
            Divider()

            Menu("Tag", systemImage: "tag") {
                ForEach(DocumentTag.allCases) { option in
                    Button {
                        session.setTag(option, for: tab.fileURL)
                    } label: {
                        Label(option.displayName, systemImage: option.symbolName)
                    }
                }
            }

            Button("Copy Path", systemImage: "link") {
                FilePasteboardHelper.copyStrings([tab.fileURL.standardizedFileURL.path])
            }

            Button("Copy Relative Path", systemImage: "link.badge.plus") {
                FilePasteboardHelper.copyStrings([session.relativePath(for: tab.fileURL)])
            }

            Button("Reveal in Sidebar", systemImage: "sidebar.leading") {
                session.revealInSidebar(tab.fileURL)
            }

            Button("Reveal in Finder", systemImage: "finder") {
                NSWorkspace.shared.activateFileViewerSelecting([tab.fileURL])
            }

            Button("Rename…", systemImage: "pencil") {
                session.renamingTab = tab
            }
            .disabled(session.isReadOnly(at: tab.fileURL.deletingLastPathComponent()))
        }
    }
}

struct TabStripEmptyContextMenu: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController

    var body: some View {
        Button("New Markdown Note", systemImage: "doc.text") {
            if let folder = session.selectedNoteFolder ?? session.workspace.rootURL {
                session.createUntitledMarkdownFile(in: folder)
            } else {
                session.createUntitledMarkdownNote()
            }
        }

        Button("New Document…", systemImage: "doc.badge.plus") {
            session.presentNewDocumentPopup()
        }

        Button("Quick Open…", systemImage: "magnifyingglass") {
            session.openSearch(inFolder: nil)
        }

        Button(coordinator.restoreClosedMenuTitle, systemImage: "arrow.uturn.backward") {
            coordinator.restoreLastClosed(preferringSession: session)
        }
        .disabled(!coordinator.canRestoreClosedEntry)

        if let groupID = session.activeTab?.splitGroupID {
            Divider()
            Button("Swap Panes", systemImage: "arrow.left.arrow.right") {
                session.swapOuterSplitPanes(in: groupID)
            }
            Button("Equalize Pane Sizes", systemImage: "rectangle.split.2x1") {
                session.equalizeSplitPaneSizes(in: groupID)
            }
            Button("Separate Tabs (Unsplit)", systemImage: "rectangle.on.rectangle") {
                session.breakSplitGroup(groupID)
            }
            Button("Close All Tabs in Split", systemImage: "xmark.circle") {
                session.closeAllTabsInSplitGroup(groupID)
            }
        }

        Divider()

        Button("Close All Tabs", systemImage: "xmark.square") {
            session.closeAllTabs()
        }
        .disabled(session.tabs.isEmpty)

        Divider()

        Toggle("Focus Mode", isOn: Binding(
            get: { session.isFocusMode },
            set: { session.setFocusMode($0) }
        ))
        .disabled(session.isFullScreen || session.isWorkspaceAutoOpenActive)
    }
}
