import Foundation
import PreviewCore

/// Keeps links between notes working when the app renames, moves or tags a file or folder.
extension AppCoordinator {
    private struct NoteUpdate: Sendable {
        let path: String
        let originalText: String
        let result: WorkspaceLinkRewriter.Result
        let rewriter: WorkspaceLinkRewriter
        /// `nil` for a note open in a tab, which is changed there and saved as usual.
        let version: DocumentFileVersion?
    }

    private struct UpdateSummary: Sendable {
        var links = 0
        var notes = 0
        var failedNotes: [String] = []
    }

    /// Call after the file is at `destination`.
    func updateLinks(afterMoving source: URL, to destination: URL) {
        let indices = linkIndices(containing: destination)
        guard !indices.isEmpty else { return }
        for index in indices { index.renameFile(from: source, to: destination) }
        // An import has no links to it yet, and its own links were relative to a folder outside the workspace.
        guard indices.contains(where: { WorkspaceScopeGate.isInsideWorkspace(fileURL: source, workspaceRootURL: $0.rootURL) }) else { return }

        pendingMoves.append(from: source, to: destination)
        pendingMoveIndices += indices.filter { index in !pendingMoveIndices.contains { $0 === index } }
        guard linkUpdateTask == nil else { return }
        linkUpdateTask = Task {
            let summary = await updateLinksForPendingMoves()
            linkUpdateTask = nil
            report(summary)
        }
    }

    private func linkIndices(containing file: URL) -> [WorkspaceLinkIndex] {
        var found: [WorkspaceLinkIndex] = []
        for session in sessions.values {
            guard WorkspaceScopeGate.isInsideWorkspace(fileURL: file, workspaceRootURL: session.workspace.rootURL),
                  let index = linkIndex(for: session.workspace), !found.contains(where: { $0 === index }) else { continue }
            found.append(index)
        }
        return found
    }

    private func updateLinksForPendingMoves() async -> UpdateSummary {
        var summary = UpdateSummary()
        while !pendingMoves.isEmpty {
            let moves = pendingMoves
            let indices = pendingMoveIndices
            for index in indices { await index.waitUntilIndexed() }
            guard moves == pendingMoves else { continue }

            var updates: [NoteUpdate] = []
            var openTexts: [String: String] = [:]
            for (session, tab) in openNoteTabs() where openTexts[Self.path(of: tab)] == nil || session.isDocumentDirty(tab.id) {
                openTexts[Self.path(of: tab)] = session.markdownTexts[tab.id]
            }
            for index in indices {
                let snapshot = index.resolverSnapshot()
                let open = openTexts
                // Workspaces can be nested. A note in both is changed once.
                let planned = Set(updates.map(\.path))
                updates += await Task.detached(priority: .userInitiated) {
                    Self.planUpdates(in: snapshot, after: moves, openTexts: open, skipping: planned)
                }.value
            }
            // Another rename arrived. Plan again so both are applied together.
            guard moves == pendingMoves else { continue }
            pendingMoves = WorkspaceMoveHistory()
            pendingMoveIndices = []

            for update in updates where update.version == nil { apply(update, to: &summary) }
            let closed = updates.filter { $0.version != nil }
            guard !closed.isEmpty else { continue }
            let written = await Task.detached(priority: .userInitiated) { Self.write(closed) }.value
            summary.links += written.links
            summary.notes += written.notes
            summary.failedNotes += written.failedNotes
            for index in indices { index.scheduleRebuild() }
            for session in sessions.values { session.reloadVisibleDocumentsChangedOnDisk() }
        }
        return summary
    }

    private nonisolated static func planUpdates(
        in snapshot: WorkspaceLinkResolverSnapshot, after moves: WorkspaceMoveHistory,
        openTexts: [String: String], skipping planned: Set<String>
    ) -> [NoteUpdate] {
        let rewriter = WorkspaceLinkRewriter(snapshot: snapshot, history: moves)
        // The index does not have unsaved text, so every open note is checked.
        let open = openTexts.keys.filter { snapshot.entriesByPath[$0] != nil }
        return Set(rewriter.notesToCheck()).union(open).subtracting(planned).sorted().compactMap { path in
            var version: DocumentFileVersion?
            var text = openTexts[path]
            if text == nil {
                let url = URL(fileURLWithPath: path)
                guard let read = try? DocumentFileVersion.checkedRead(at: url, read: { try FileSystemService().readMarkdown(at: url) }) else {
                    return nil
                }
                (text, version) = (read.0, read.1)
            }
            guard let text, let result = rewriter.rewrite(text, inNoteAt: path) else { return nil }
            return NoteUpdate(path: path, originalText: text, result: result, rewriter: rewriter, version: version)
        }
    }

    private nonisolated static func write(_ updates: [NoteUpdate]) -> UpdateSummary {
        var summary = UpdateSummary()
        for update in updates {
            let url = URL(fileURLWithPath: update.path)
            var failed = update.result.brokenCount > 0
            if update.result.updatedCount > 0, let version = update.version {
                do {
                    _ = try version.replacing(at: url) { target in
                        // Reading a note as text drops its byte order mark.
                        let mark = Data([0xEF, 0xBB, 0xBF])
                        let hasMark = try Data(contentsOf: target, options: .mappedIfSafe).starts(with: mark)
                        try ((hasMark ? mark : Data()) + Data(update.result.text.utf8)).write(to: target, options: .atomic)
                    }
                    summary.links += update.result.updatedCount
                    summary.notes += 1
                } catch {
                    failed = true
                }
            }
            if failed { summary.failedNotes.append(url.lastPathComponent) }
        }
        return summary
    }

    /// Changes an open note in its tab, so unsaved edits and Undo are kept.
    private func apply(_ update: NoteUpdate, to summary: inout UpdateSummary) {
        // A tab with unsaved edits goes first. The others then pick up what it saved.
        let tabs = openNoteTabs().filter { Self.path(of: $0.tab) == update.path }
            .sorted { $0.session.isDocumentDirty($0.tab.id) && !$1.session.isDocumentDirty($1.tab.id) }
        var saved = false
        var failed = tabs.isEmpty
        var links = 0
        for (session, tab) in tabs {
            guard let text = session.markdownTexts[tab.id] else { continue }
            if saved, !session.isDocumentDirty(tab.id) {
                session.checkForExternalDocumentChange(tab.id)
                continue
            }
            let result = text == update.originalText ? update.result : update.rewriter.rewrite(text, inNoteAt: update.path)
            guard let result else { continue }
            links = max(links, result.updatedCount)
            failed = failed || result.brokenCount > 0
            guard result.updatedCount > 0 else { continue }
            session.updateMarkdownText(result.text, for: tab.id)
            guard !saved else { continue }
            saved = session.saveDocument(tab.id)
            failed = failed || !saved
        }
        if saved {
            summary.links += links
            summary.notes += 1
        }
        if failed { summary.failedNotes.append((update.path as NSString).lastPathComponent) }
    }

    private func openNoteTabs() -> [(session: WorkspaceSessionController, tab: TabState)] {
        sessions.values.flatMap { session in
            session.tabs.filter {
                $0.kind == .markdown && session.markdownTexts[$0.id] != nil && !session.requiresSaveAs(for: $0.id)
            }.map { (session, $0) }
        }
    }

    private static func path(of tab: TabState) -> String {
        WorkspaceScopeGate.resolveCanonicalURL(tab.fileURL).path
    }

    private func report(_ summary: UpdateSummary) {
        func count(_ number: Int, _ noun: String) -> String { "\(number) \(noun)\(number == 1 ? "" : "s")" }
        var parts: [String] = []
        if summary.links > 0 { parts.append("Updated \(count(summary.links, "link")) in \(count(summary.notes, "note")).") }
        if let first = summary.failedNotes.first {
            let others = summary.failedNotes.count - 1
            parts.append("Could not update every link in \(first)\(others > 0 ? " and \(count(others, "other note"))" : "").")
        }
        guard !parts.isEmpty else { return }
        activeSession?.showStatus(parts.joined(separator: " "), duration: summary.failedNotes.isEmpty ? 4 : 8)
    }
}
