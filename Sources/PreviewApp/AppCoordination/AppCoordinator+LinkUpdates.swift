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
            var unreadable: Set<String> = []
            var openTexts: [String: String] = [:]
            // Another program may have changed a note since its tab was last looked at.
            for (session, tab) in openNoteTabs() { session.checkForExternalDocumentChange(tab.id) }
            for (session, tab) in openNoteTabs() where openTexts[Self.path(of: tab)] == nil || session.isDocumentDirty(tab.id) {
                openTexts[Self.path(of: tab)] = session.markdownTexts[tab.id]
            }
            for index in indices {
                let snapshot = index.resolverSnapshot()
                let open = openTexts
                // Workspaces can be nested. A note in both is changed once.
                let planned = Set(updates.map(\.path))
                let plan = await Task.detached(priority: .userInitiated) {
                    Self.planUpdates(in: snapshot, after: moves, openTexts: open, skipping: planned)
                }.value
                updates += plan.updates
                unreadable.formUnion(plan.unreadable)
            }
            // Another rename arrived. Plan again so both are applied together.
            guard moves == pendingMoves else { continue }
            pendingMoves = WorkspaceMoveHistory()
            pendingMoveIndices = []

            summary.failedNotes += unreadable.sorted().map { ($0 as NSString).lastPathComponent }
            let closed = updates.filter { $0.version != nil }
            if !closed.isEmpty {
                let written = await Task.detached(priority: .userInitiated) { await Self.write(closed) }.value
                summary.links += written.links
                summary.notes += written.notes
                summary.failedNotes += written.failedNotes
                for index in indices { index.scheduleRebuild() }
                for session in sessions.values { session.reloadVisibleDocumentsChangedOnDisk() }
            }
            for update in updates where update.version == nil {
                // Changing the text while an input method is composing a character would lose one or the other.
                while isComposingText(inNoteAt: update.path) { try? await Task.sleep(for: .milliseconds(100)) }
                apply(update, to: &summary)
            }
        }
        return summary
    }

    private nonisolated static func planUpdates(
        in snapshot: WorkspaceLinkResolverSnapshot, after moves: WorkspaceMoveHistory,
        openTexts: [String: String], skipping planned: Set<String>
    ) -> (updates: [NoteUpdate], unreadable: [String]) {
        let rewriter = WorkspaceLinkRewriter(snapshot: snapshot, history: moves)
        // The index does not have unsaved text, so every open note is checked.
        let open = openTexts.keys.filter { snapshot.entriesByPath[$0] != nil }
        var unreadable: [String] = []
        let updates = Set(rewriter.notesToCheck()).union(open).subtracting(planned).sorted().compactMap { path -> NoteUpdate? in
            var version: DocumentFileVersion?
            var text = openTexts[path]
            if text == nil {
                let url = URL(fileURLWithPath: path)
                guard let read = try? DocumentFileVersion.checkedRead(at: url, read: { try FileSystemService().readMarkdown(at: url) }) else {
                    let entry = snapshot.entriesByPath[path]
                    if entry?.outgoingLinks.isEmpty == false || entry?.embeddedImageDestinations.isEmpty == false { unreadable.append(path) }
                    return nil
                }
                (text, version) = (read.0, read.1)
            }
            guard let text, let result = rewriter.rewrite(text, inNoteAt: path) else { return nil }
            return NoteUpdate(path: path, originalText: text, result: result, rewriter: rewriter, version: version)
        }
        return (updates, unreadable)
    }

    private nonisolated static func write(_ updates: [NoteUpdate]) async -> UpdateSummary {
        var summary = UpdateSummary()
        for update in updates {
            let url = URL(fileURLWithPath: update.path)
            var failed = update.result.brokenCount > 0
            if update.result.updatedCount > 0, let version = update.version {
                do {
                    try await waitingForOtherSaves {
                        _ = try version.replacing(at: url) { try replaceText(ofNoteAt: $0, with: update.result.text) }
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

    /// Keeps what the note's owner did not ask to change: Finder tags, dates, and a byte order mark, which reading as text drops.
    nonisolated static func replaceText(ofNoteAt url: URL, with text: String) throws {
        let files = FileManager.default
        let mark = Data([0xEF, 0xBB, 0xBF])
        let hasMark = try Data(contentsOf: url, options: .mappedIfSafe).starts(with: mark)
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? files.removeItem(at: folder) }
        let replacement = folder.appendingPathComponent(url.lastPathComponent)
        try ((hasMark ? mark : Data()) + Data(text.utf8)).write(to: replacement)
        _ = try files.replaceItemAt(url, withItemAt: replacement)
    }

    /// Only one save at a time is allowed in a folder, and the others fail at once.
    private nonisolated static func waitingForOtherSaves(_ save: () throws -> Void) async throws {
        for _ in 0..<40 {
            do { return try save() } catch DocumentFileError.saveInProgress { try await Task.sleep(for: .milliseconds(25)) }
        }
        try save()
    }

    private func isComposingText(inNoteAt path: String) -> Bool {
        openNoteTabs().contains { session, tab in
            Self.path(of: tab) == path && session.markdownControllers[tab.id]?.textView?.hasMarkedText() == true
        }
    }

    /// Accepts what an input method has composed so far, so quitting does not wait for it.
    func finishComposingText() {
        for (session, tab) in openNoteTabs() { session.markdownControllers[tab.id]?.textView?.unmarkText() }
    }

    /// Changes an open note in its tab, so unsaved edits and Undo are kept.
    private func apply(_ update: NoteUpdate, to summary: inout UpdateSummary) {
        for (session, tab) in openNoteTabs() where Self.path(of: tab) == update.path { session.checkForExternalDocumentChange(tab.id) }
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
            saved = session.saveDocument(tab.id, keepsMetadata: true)
            failed = failed || !saved
        }
        if saved {
            summary.links += links
            summary.notes += 1
        }
        if failed { summary.failedNotes.append((update.path as NSString).lastPathComponent) }
    }

    /// Changes one note, in its tab when it is open and otherwise on disk. `edit` returns nil to leave it alone.
    @discardableResult
    func editNote(at url: URL, _ edit: (String) -> String?) -> Bool {
        let note = WorkspaceScopeGate.resolveCanonicalURL(url)
        for (session, tab) in openNoteTabs() where Self.path(of: tab) == note.path { session.checkForExternalDocumentChange(tab.id) }
        let open = openNoteTabs().filter { Self.path(of: $0.tab) == note.path }
        // The tab with unsaved edits has the newest text. The others then pick up what it saved.
        if let (session, tab) = open.first(where: { $0.session.isDocumentDirty($0.tab.id) }) ?? open.first {
            guard let text = session.markdownTexts[tab.id], let changed = edit(text) else { return false }
            session.updateMarkdownText(changed, for: tab.id)
            guard session.saveDocument(tab.id, keepsMetadata: true) else { return false }
            for (other, tab) in open where !other.isDocumentDirty(tab.id) { other.checkForExternalDocumentChange(tab.id) }
        } else {
            do {
                let (text, version) = try DocumentFileVersion.checkedRead(at: note) { try FileSystemService().readMarkdown(at: note) }
                guard let changed = edit(text) else { return false }
                _ = try version.replacing(at: note) { try Self.replaceText(ofNoteAt: $0, with: changed) }
            } catch {
                return false
            }
        }
        for index in linkIndices(containing: note) { index.updateFile(at: note) }
        return true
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
