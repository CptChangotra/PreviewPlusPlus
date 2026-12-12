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
        if isFullScreen {
            leftSidebarOverlay.toggle()
            return
        }
        uiState.isLeftSidebarVisible.toggle()
        saveUIState()
    }

    public func toggleRightInspector() {
        isSidebarInteractionActive = false
        if isFullScreen {
            rightInspectorOverlay.toggle()
            return
        }
        uiState.isRightInspectorVisible.toggle()
        saveUIState()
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
        if !uiState.isLeftSidebarVisible {
            uiState.isLeftSidebarVisible = true
            persistTabsAndUI()
        }
    }

    public func updateLeftSidebarScrollOffset(_ offsetY: Double) {
        let clamped = max(0, offsetY)
        guard abs(uiState.leftScrollOffsetY - clamped) > 1.0 else { return }
        uiState.leftScrollOffsetY = clamped
        scheduleUIStateSave()
    }

    public func updateRightInspectorScrollOffset(_ offsetY: Double) {
        let clamped = max(0, offsetY)
        guard abs(uiState.rightScrollOffsetY - clamped) > 1.0 else { return }
        uiState.rightScrollOffsetY = clamped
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

    func visibleSidebarNodePaths() -> [String] {
        var result: [String] = []
        func walk(_ nodes: [FileTreeNode]) {
            for node in nodes where node.isDirectory {
                result.append(node.url.standardizedFileURL.path)
                if isFolderExpanded(node.url) {
                    walk(node.children)
                }
            }
            for node in nodes where !node.isDirectory {
                result.append(node.url.standardizedFileURL.path)
            }
        }
        walk(fileTree)
        return result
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
            let ordered = visibleSidebarNodePaths().filter { selectedSidebarPaths.contains($0) }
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
        guard let root = workspace.rootURL?.standardizedFileURL else { return }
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
