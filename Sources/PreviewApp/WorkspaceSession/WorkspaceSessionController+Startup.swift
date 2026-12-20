import AppKit
import Foundation
import PreviewCore

extension WorkspaceSessionController {
    private func availableRecentURL(
        filePath: String,
        title: String,
        listName: String,
        removeFromRecents: () -> Void
    ) -> URL? {
        let url = URL(fileURLWithPath: filePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            removeFromRecents()
            showStatus("\"\(title)\" is no longer available and was removed from \(listName).", duration: 6)
            return nil
        }
        return url
    }

    public func openRecentIndependentFile(_ item: RecentIndependentFile, inNewWindow: Bool = false) {
        guard let url = availableRecentURL(
            filePath: item.filePath,
            title: item.title,
            listName: "Recent Files",
            removeFromRecents: { coordinator.removeRecentIndependentFile(item) }
        ) else { return }

        if inNewWindow {
            coordinator.openInNewIndependentWindow(url, from: self)
        } else {
            openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
        }
    }

    public func revealRecentIndependentFile(_ item: RecentIndependentFile) {
        guard let url = availableRecentURL(
            filePath: item.filePath,
            title: item.title,
            listName: "Recent Files",
            removeFromRecents: { coordinator.removeRecentIndependentFile(item) }
        ) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func revealRecentEPUBBook(_ book: RecentEPUBBook) {
        guard let url = availableRecentURL(
            filePath: book.filePath,
            title: book.title,
            listName: "Books",
            removeFromRecents: { coordinator.removeRecentEPUBBook(book) }
        ) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func startWorkspaceAutoOpenCountdown(seconds: Int = 5, preserveBooksMode: Bool = false) {
        workspaceAutoOpenTask?.cancel()
        guard !isTemporaryWindow, tabs.isEmpty, (!coordinator.workspaces.isEmpty || !coordinator.independentGroups.isEmpty) else {
            isWorkspaceAutoOpenActive = false
            isWorkspaceAutoOpenBooksMode = false
            workspaceAutoOpenStartedAt = nil
            return
        }
        if !preserveBooksMode {
            isWorkspaceAutoOpenBooksMode = false
        }
        let clampedSeconds = max(1, seconds)
        let duration = TimeInterval(clampedSeconds)
        let startedAt = Date()
        workspaceAutoOpenDuration = duration
        workspaceAutoOpenStartedAt = startedAt
        workspaceAutoOpenSecondsRemaining = clampedSeconds
        isWorkspaceAutoOpenActive = true
        workspaceAutoOpenTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // The progress view animates independently. Wake only at second boundaries.
                let elapsed = max(0, Date().timeIntervalSince(startedAt))
                let delay = max(0, min(duration, floor(elapsed) + 1) - elapsed)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled, let self, self.isWorkspaceAutoOpenActive else { break }
                let remaining = max(0, duration - Date().timeIntervalSince(startedAt))
                if remaining <= 0 {
                    self.workspaceAutoOpenSecondsRemaining = 0
                    self.completeWorkspaceAutoOpenTimeout()
                    break
                } else {
                    let whole = max(1, Int(ceil(remaining)))
                    if self.workspaceAutoOpenSecondsRemaining != whole {
                        self.workspaceAutoOpenSecondsRemaining = whole
                    }
                }
            }
        }
    }

    /// Advances the startup countdown by 1 second and opens the previous workspace when reaching zero.
    public func stepWorkspaceAutoOpenCountdownTick() {
        guard isWorkspaceAutoOpenActive else { return }
        if workspaceAutoOpenSecondsRemaining > 1 {
            workspaceAutoOpenSecondsRemaining -= 1
        } else {
            workspaceAutoOpenSecondsRemaining = 0
            completeWorkspaceAutoOpenTimeout()
        }
    }

    func promptForWorkspace(_ candidates: [Workspace], opening files: [URL]) {
        workspaceOpenCandidates = candidates
        workspaceChoiceFiles = files
        startWorkspaceAutoOpenCountdown()
    }

    private func openPendingWorkspaceFiles() {
        let files = workspaceChoiceFiles
        workspaceChoiceFiles = []
        workspaceOpenCandidates = nil
        for file in files { openFile(file, inNewTab: true, allowOutsideWorkspacePrompt: false) }
    }

    public func completeWorkspaceAutoOpenTimeout() {
        let wasBooksMode = isWorkspaceAutoOpenBooksMode
        guard isWorkspaceAutoOpenActive, tabs.isEmpty else {
            cancelWorkspaceAutoOpen()
            return
        }
        cancelWorkspaceAutoOpen()
        if workspaceOpenCandidates != nil {
            stayIndependentWindow()
            return
        }
        if wasBooksMode {
            if let targetBook = coordinator.recentEPUBBooks.first {
                chooseStartupBook(targetBook)
            } else {
                stayIndependentWindow()
            }
            return
        }
        if let target = coordinator.previousUsedWorkspace {
            switchWorkspace(to: target)
        }
    }

    @discardableResult
    public func toggleStartupBooksMode() -> Bool {
        guard isWorkspaceAutoOpenActive, tabs.isEmpty, workspaceOpenCandidates == nil else {
            return false
        }
        coordinator.refreshRecentWelcomeLists()
        isWorkspaceAutoOpenBooksMode.toggle()
        startWorkspaceAutoOpenCountdown(seconds: 5, preserveBooksMode: true)
        return true
    }

    public func chooseStartupWorkspace(_ target: Workspace) {
        cancelWorkspaceAutoOpen()
        switchWorkspace(to: target)
        openPendingWorkspaceFiles()
    }

    public func chooseStartupBook(_ book: RecentEPUBBook) {
        guard let url = availableRecentURL(
            filePath: book.filePath,
            title: book.title,
            listName: "Books",
            removeFromRecents: { coordinator.removeRecentEPUBBook(book) }
        ) else { return }
        becomeIndependentWindow()
        openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
    }

    public func chooseStartupGroup(_ group: WorkspaceGroup) {
        cancelWorkspaceAutoOpen()
        switchToGroup(group)
    }

    public func cancelWorkspaceAutoOpen() {
        workspaceAutoOpenTask?.cancel()
        workspaceAutoOpenTask = nil
        workspaceAutoOpenStartedAt = nil
        isWorkspaceAutoOpenActive = false
        isWorkspaceAutoOpenBooksMode = false
    }

    public func becomeIndependentWindow() {
        cancelWorkspaceAutoOpen()
        isTemporaryWindow = true
        activeGroup = nil
        sidebarSpace = coordinator.appSettings.defaultIndependentSidebarSpace
        if !coordinator.isPersistedWorkspace(workspace.id) {
            workspace.name = NamePolicy.soloName
            workspace.rootPath = nil
            workspace.color = .amber
        }
    }

    /// Commits to a Solo window if the startup countdown is still pending; otherwise no-op.
    func leaveWorkspaceAutoOpen() {
        if isWorkspaceAutoOpenActive { becomeIndependentWindow() }
    }

    public func stayIndependentWindow() {
        becomeIndependentWindow()
        openPendingWorkspaceFiles()
        showStatus("Staying in Solo window")
    }
}
