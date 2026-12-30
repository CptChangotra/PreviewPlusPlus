import AppKit
import PreviewCore
import PreviewMarkdown

/// Daily notes, templates, and moving a selection into a note of its own.
extension WorkspaceSessionController {
    var canCreateNotes: Bool { workspace.rootURL != nil }

    func openDailyNote(on date: Date = Date()) {
        guard let root = workspace.rootURL else {
            showStatus("Open a workspace to keep daily notes.")
            return
        }
        let settings = coordinator.appSettings
        let format = settings.dailyNoteFormat.trimmingCharacters(in: .whitespaces)
        let name = MarkdownTemplate.string(from: date, format: format.isEmpty ? AppSettings.standardDailyNoteFormat : format)
        let folder = settings.dailyNoteFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        // The extension is always written, as `2026.12.30` would seem to have one already.
        let path = (folder.isEmpty ? "" : folder + "/") + name + ".md"
        let note = root.appendingPathComponent(path)
        guard WorkspaceScopeGate.isInsideWorkspace(fileURL: note, workspaceRootURL: root) else {
            showStatus("The daily notes folder has to be inside this workspace.")
            return
        }
        if FileManager.default.fileExists(atPath: note.path) {
            openFile(note, inNewTab: true, allowOutsideWorkspacePrompt: false)
            return
        }
        var text = ""
        let wanted = settings.dailyNoteTemplate.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty {
            let templates = root.appendingPathComponent(settings.templatesFolder)
            let file = templates.appendingPathComponent(wanted.lowercased().hasSuffix(".md") ? wanted : wanted + ".md")
            if WorkspaceScopeGate.isInsideWorkspace(fileURL: file, workspaceRootURL: root),
               let template = try? coordinator.fileSystem.readMarkdown(at: file) {
                text = MarkdownTemplate.fill(template, title: note.deletingPathExtension().lastPathComponent, date: date)
            } else {
                showStatus("The template “\(wanted)” was not found in “\(settings.templatesFolder)”.", duration: 6)
            }
        }
        createNote(named: path, in: root, text: text)
    }

    /// The notes in the templates folder, by name.
    var templates: [URL] {
        let folder = coordinator.appSettings.templatesFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")).lowercased()
        guard !folder.isEmpty, let index = activeLinkIndex else { return [] }
        return index.entriesByPath.values
            .filter { $0.kind == .markdown && $0.relativePath.lowercased().hasPrefix(folder + "/") }
            .sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
            .map { URL(fileURLWithPath: $0.path) }
    }

    func insertTemplate(_ template: URL, date: Date = Date()) {
        guard canEditActiveMarkdown, let tab = activeTab else { return }
        do {
            let text = try coordinator.fileSystem.readMarkdown(at: template)
            let title = tab.isUntitled ? tab.title : tab.fileURL.deletingPathExtension().lastPathComponent
            activeMarkdownController?.insertSnippet(MarkdownTemplate.fill(text, title: title, date: date))
        } catch {
            showStatus("Could not read “\(template.lastPathComponent)”. \(error.localizedDescription)", duration: 6)
        }
    }

    /// Moves the selected text into a new note beside this one and leaves a link in its place.
    func extractSelectionToNote() {
        guard canEditActiveMarkdown, let tab = activeTab, !tab.isUntitled, isTabInsideWorkspace(tab),
              let view = activeMarkdownController?.textView else {
            showStatus("Notes can only be split inside a workspace.")
            return
        }
        let range = view.selectedRange()
        guard range.length > 0 else {
            showStatus("Select the text to move into a new note first.")
            return
        }
        let text = (view.string as NSString).substring(with: range)
        guard let note = createNote(
            named: Self.noteName(for: text) + ".md", in: tab.fileURL.deletingLastPathComponent(), text: text, opens: false
        ) else { return }
        let ending = text.hasSuffix("\n") ? "\n" : ""
        activeMarkdownController?.insertSnippet(attachmentLinks(to: [note], from: tab.fileURL) + ending)
        showStatus("Moved to “\(note.lastPathComponent)”")
    }

    /// The first line, without the marks that make it a heading or a list item and what a file name or link can't have.
    static func noteName(for text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) }.map(String.init) ?? ""
        let words = line.replacingOccurrences(of: #"^\s*(?:#{1,6}\s+|>\s*|[-*+]\s+(?:\[.\]\s+)?|\d+[.)]\s+)"#, with: "", options: .regularExpression)
            .filter { !"/\\:#^[]|*`%?\"<>".contains($0) }
        let name = words.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        return name.isEmpty ? "New Note" : String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    @discardableResult
    private func createNote(named name: String, in folder: URL, text: String, opens: Bool = true) -> URL? {
        switch fileOps.createMarkdownFile(named: name, in: folder, defaultExtension: "md", autoSuffixOnCollision: true) {
        case .success(let note):
            do {
                try Data(text.utf8).write(to: note)
            } catch {
                showStatus("Could not write “\(note.lastPathComponent)”. \(error.localizedDescription)", duration: 6)
                return nil
            }
            expandAncestors(of: note)
            refreshFileTree()
            activeLinkIndex?.updateFile(at: note)
            markdownAssetRevision += 1
            if opens { openFile(note, inNewTab: true, allowOutsideWorkspacePrompt: false) }
            return note
        case .failure(let error):
            showStatus("Could not create “\(name)”. \(error.localizedDescription)", duration: 6)
            return nil
        }
    }
}
