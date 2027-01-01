import AppKit
import PreviewCore

public struct SidebarDraftRequest: Identifiable, Equatable {
    public enum Kind: Equatable {
        case file
        case folder
    }

    public let id = UUID()
    public let kind: Kind
    public let parentDirectoryURL: URL
}

enum SideIslandOverlay {
    case hidden
    case hovered
    case pinned

    var isVisible: Bool { self != .hidden }

    mutating func setHovering(_ isHovering: Bool) {
        guard self != .pinned else { return }
        self = isHovering ? .hovered : .hidden
    }

    mutating func toggle() {
        self = isVisible ? .hidden : .pinned
    }
}

extension WorkspaceSessionController {
    public func toggleLeftSidebar() {
        isSidebarInteractionActive = false
        isSidebarFocused = false
        if hidesChrome {
            leftSidebarOverlay.toggle()
            return
        }
        uiState.isLeftSidebarVisible.toggle()
        saveUIState()
    }

    var isRightIslandOpen: Bool {
        hidesChrome ? rightInspectorOverlay.isVisible : uiState.isRightInspectorVisible
    }

    func setRightIslandOpen(_ isOpen: Bool) {
        isSidebarInteractionActive = false
        rightInspectorOverlay = hidesChrome && isOpen ? .pinned : .hidden
        guard !hidesChrome, uiState.isRightInspectorVisible != isOpen else { return }
        uiState.isRightInspectorVisible = isOpen
        saveUIState()
    }

    /// Opens or closes the right island with whatever it showed last: the tools or the terminal.
    public func toggleRightInspector() {
        let showsTerminal = rightIslandShowsTerminal
        if isRightIslandOpen {
            setRightIslandOpen(false)
            if showsTerminal { returnFocusFromTerminal() }
        } else if showsTerminal {
            showTerminal()
        } else {
            setRightIslandOpen(true)
        }
    }

    var areToolsVisible: Bool { isRightIslandOpen && !rightIslandShowsTerminal }

    /// The pencil: shows the tools in the right island, or closes it when they are already there.
    func toggleTools() {
        if areToolsVisible {
            setRightIslandOpen(false)
            return
        }
        if rightIslandShowsTerminal {
            returnFocusFromTerminal()
            terminalPanel.isVisible = false
        }
        setRightIslandOpen(true)
    }

    public func setTagFilter(_ tag: DocumentTag?) {
        uiState.activeTagFilter = tag == DocumentTag.none ? nil : tag
        saveUIState()
        refreshFileTree()
    }

    public func isFolderExpanded(_ url: URL) -> Bool {
        if uiState.activeTagFilter != nil {
            return true
        }
        return expandedFolderPaths.contains(url.standardizedFileURL.path)
    }

    public func toggleFolderExpanded(_ url: URL) {
        let path = url.standardizedFileURL.path
        let nextExpanded: Bool
        if expandedFolderPaths.contains(path) {
            expandedFolderPaths.remove(path)
            nextExpanded = false
        } else {
            expandedFolderPaths.insert(path)
            nextExpanded = true
        }
        try? coordinator.store.setFolderExpanded(nextExpanded, folderPath: path, in: workspace.id)
    }

    public func selectSidebarSpace(_ space: SidebarSpace) {
        guard !coordinator.appSettings.hiddenSidebarSpaces.contains(space) else { return }
        sidebarSpace = space
        showLeftSidebar()
    }

    /// Opens the left pane, over the document when nothing is docked.
    func showLeftSidebar() {
        if hidesChrome {
            // Pinning a pane that hovering already opened would leave it stuck.
            if !leftSidebarOverlay.isVisible { leftSidebarOverlay = .pinned }
        } else if !uiState.isLeftSidebarVisible {
            uiState.isLeftSidebarVisible = true
            persistTabsAndUI()
        }
    }

    public func updateLeftSidebarScrollOffset(_ offsetY: Double) {
        guard recordScrollOffset(offsetY, at: \.leftScrollOffsetY) else { return }
        scheduleUIStateSave()
    }

    public func updateRightInspectorScrollOffset(_ offsetY: Double) {
        guard recordScrollOffset(offsetY, at: \.rightScrollOffsetY) else { return }
        scheduleUIStateSave()
    }

    private func scheduleUIStateSave() {
        scrollSaveTask?.cancel()
        scrollSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.saveUIState()
        }
    }

    var visibleSidebarSpace: SidebarSpace? {
        coordinator.appSettings.visibleSidebarSpace(preferred: sidebarSpace)
    }

    // MARK: - Tree Expand / Collapse / Reveal / Selection

    func selectSidebarPaths(_ paths: [String]) {
        selectedSidebarPaths = Set(paths)
        lastSelectedSidebarPath = paths.last
    }

    var activeSidebarPath: String? {
        activeTab.map { $0.fileURL.standardizedFileURL.path }
    }

    struct VisibleSidebarRow: Identifiable {
        let node: FileTreeNode
        let depth: Int
        /// The folder whose children include this row, or nil at the top level.
        let parentFolder: URL?
        var id: String { node.id }
    }

    // One LazyVStack child per visible node. Nesting a whole expanded directory
    // in a VStack caused SwiftUI to instantiate every descendant at once.
    func visibleSidebarRows() -> [VisibleSidebarRow] {
        let expanded = expandedFolderPaths
        let showAll = uiState.activeTagFilter != nil
        var rows: [VisibleSidebarRow] = []
        func walk(_ nodes: [FileTreeNode], depth: Int, parent: URL?) {
            for node in nodes where node.isDirectory {
                rows.append(VisibleSidebarRow(node: node, depth: depth, parentFolder: parent))
                if showAll || expanded.contains(node.id) { walk(node.children, depth: depth + 1, parent: node.url) }
            }
            for node in nodes where !node.isDirectory {
                rows.append(VisibleSidebarRow(node: node, depth: depth, parentFolder: parent))
            }
        }
        walk(fileTree, depth: 0, parent: nil)
        return rows
    }

    func visibleSidebarNodePaths() -> [String] {
        visibleSidebarRows().map(\.id)
    }

    func handleSidebarSelectionClick(for node: FileTreeNode, modifiers: NSEvent.ModifierFlags) {
        let path = node.url.standardizedFileURL.path
        if modifiers.contains(.shift), let anchor = lastSelectedSidebarPath {
            let visible = visibleSidebarNodePaths()
            if let startIdx = visible.firstIndex(of: anchor),
               let endIdx = visible.firstIndex(of: path) {
                let low = min(startIdx, endIdx)
                let high = max(startIdx, endIdx)
                selectedSidebarPaths = Set(visible[low...high])
                return
            }
        }
        if modifiers.contains(.option) {
            if selectedSidebarPaths.contains(path) {
                selectedSidebarPaths.remove(path)
            } else {
                selectedSidebarPaths.insert(path)
                lastSelectedSidebarPath = path
            }
            return
        }
        selectedSidebarPaths = [path]
        lastSelectedSidebarPath = path
    }

    func selectedSidebarURLs(fallbackURL: URL) -> [URL] {
        let fallbackPath = fallbackURL.standardizedFileURL.path
        if selectedSidebarPaths.contains(fallbackPath), selectedSidebarPaths.count > 1 {
            // A Pod has its own menu, and commands for several files never act on its folder.
            let ordered = visibleSidebarNodePaths().filter {
                selectedSidebarPaths.contains($0) && pod(atFolder: URL(fileURLWithPath: $0)) == nil
            }
            if !ordered.isEmpty {
                return ordered.map { URL(fileURLWithPath: $0) }
            }
        }
        return [fallbackURL.standardizedFileURL]
    }

    func expandAllChildren(of folderURL: URL) {
        let stdTarget = folderURL.standardizedFileURL.path
        func findAndExpand(_ nodes: [FileTreeNode]) -> Bool {
            for node in nodes where node.isDirectory {
                if node.url.standardizedFileURL.path == stdTarget {
                    expandSubtree(node)
                    return true
                }
                if findAndExpand(node.children) { return true }
            }
            return false
        }
        _ = findAndExpand(fileTree)
    }

    func collapseAllChildren(of folderURL: URL) {
        let stdTarget = folderURL.standardizedFileURL.path
        func findAndCollapse(_ nodes: [FileTreeNode]) -> Bool {
            for node in nodes where node.isDirectory {
                if node.url.standardizedFileURL.path == stdTarget {
                    collapseSubtree(node)
                    return true
                }
                if findAndCollapse(node.children) { return true }
            }
            return false
        }
        _ = findAndCollapse(fileTree)
    }

    func collapseAllFolders() {
        for path in Array(expandedFolderPaths) {
            expandedFolderPaths.remove(path)
            try? coordinator.store.setFolderExpanded(false, folderPath: path, in: workspace.id)
        }
    }

    private func expandSubtree(_ node: FileTreeNode) {
        guard node.isDirectory else { return }
        setFolderExpanded(true, at: node.url)
        for child in node.children where child.isDirectory {
            expandSubtree(child)
        }
    }

    private func collapseSubtree(_ node: FileTreeNode) {
        guard node.isDirectory else { return }
        setFolderExpanded(false, at: node.url)
        for child in node.children where child.isDirectory {
            collapseSubtree(child)
        }
    }

    func setFolderExpanded(_ expanded: Bool, at url: URL) {
        let path = url.standardizedFileURL.path
        if expanded {
            expandedFolderPaths.insert(path)
        } else {
            expandedFolderPaths.remove(path)
        }
        try? coordinator.store.setFolderExpanded(expanded, folderPath: path, in: workspace.id)
    }

    func expandAncestors(of url: URL) {
        let pod = pod(listing: url)
        if let pod { setFolderExpanded(true, at: pod.folderURL) }
        guard let root = pod?.folderURL ?? workspace.rootURL?.standardizedFileURL else { return }
        var current = url.standardizedFileURL.deletingLastPathComponent()
        while current.path.count > root.path.count && current.path.hasPrefix(root.path + "/") {
            setFolderExpanded(true, at: current)
            current = current.deletingLastPathComponent()
        }
    }

    func revealInSidebar(_ url: URL) {
        let std = url.standardizedFileURL
        if uiState.activeTagFilter != nil,
           tagsByPath[std.path] != uiState.activeTagFilter {
            setTagFilter(nil)
        }
        selectSidebarSpace(.directory)
        expandAncestors(of: std)
        selectSidebarPaths([std.path])
        revealScrollTargetPath = std.path
    }
}
