import AppKit
import PreviewCore
import PreviewMarkdown
import UniformTypeIdentifiers

/// What to do with a linked file that Preview++ has no view for.
enum OutsideFileAction: Equatable {
    case open(UTType)
    case reveal

    /// Only documents and media are opened. A link in a note from someone else must never run a script or an app.
    init(for url: URL) {
        let ext = url.pathExtension.lowercased()
        if let type = UTType(filenameExtension: ext), !type.conforms(to: .executable), !type.conforms(to: .application),
           Self.documents.contains(ext) || [.audiovisualContent, .presentation, .spreadsheet, .zip].contains(where: type.conforms) {
            self = .open(type)
        } else {
            self = .reveal
        }
    }

    private static let documents: Set<String> = ["doc", "docx", "odt", "pages", "numbers", "key", "ppt", "pptx", "odp", "xls", "xlsx", "ods", "rtfd"]

    @MainActor
    func perform(on url: URL) {
        // The app for the type, not for the file: a file can carry a note to open in Terminal instead.
        if case .open(let type) = self, let app = NSWorkspace.shared.urlForApplication(toOpen: type) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

struct WorkspaceNames {
    let index: ObjectIdentifier
    let revision: Int
    let aliases: [(alias: String, note: String)]
    let tags: [TagCount]
}

extension WorkspaceSessionController {
    func openOutsidePreview(_ url: URL) {
        let action = OutsideFileAction(for: url)
        showOutsidePreview(url, action)
        if action == .reveal { showStatus("Showing “\(url.lastPathComponent)” in Finder.") }
    }

    /// Every alias and tag in the workspace.
    var namesInWorkspace: WorkspaceNames? {
        guard let index = activeLinkIndex else { return nil }
        // Read first, so that a view showing these names follows the index.
        let revision = index.indexRevision
        if let names = workspaceNames, names.index == ObjectIdentifier(index), names.revision == revision { return names }
        let names = WorkspaceNames(
            index: ObjectIdentifier(index), revision: revision,
            aliases: index.entriesByPath.values.flatMap { entry in entry.aliases.map { ($0, entry.stem) } }
                .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending },
            tags: index.tagCounts()
        )
        workspaceNames = names
        return names
    }

    func suggestionSource(for tabID: UUID) -> MarkdownSuggestionSource {
        MarkdownSuggestionSource(
            text: { [weak self] in self?.textOfNote(linkedAs: $0, from: tabID) },
            aliases: { [weak self] in self?.isInWorkspace(tabID) == true ? self?.namesInWorkspace?.aliases ?? [] : [] },
            tags: { [weak self] in self?.isInWorkspace(tabID) == true ? self?.namesInWorkspace?.tags.map(\.name) ?? [] : [] },
            nameBlock: { [weak self] in self?.nameBlock($0, from: tabID) }
        )
    }

    private func isInWorkspace(_ tabID: UUID) -> Bool {
        tabs.first { $0.id == tabID }.map(isTabInsideWorkspace) ?? false
    }

    private func note(linkedAs name: String, from tabID: UUID) -> URL? {
        guard let tab = tabs.first(where: { $0.id == tabID }), isTabInsideWorkspace(tab), let resolver = activeLinkResolver,
              case .resolved(let url, _, _, _) = resolver.resolveLink(rawTarget: name, isWikilink: true, from: tab.fileURL),
              DocumentKind.detect(for: url) == .markdown else { return nil }
        return url
    }

    private func textOfNote(linkedAs name: String, from tabID: UUID) -> String? {
        guard let url = note(linkedAs: name, from: tabID) else { return nil }
        let open = tabs.first { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == url.path }
        return open.flatMap { markdownTexts[$0.id] } ?? (try? coordinator.fileSystem.readMarkdown(at: url))
    }

    private func nameBlock(_ block: MarkdownNewBlock, from tabID: UUID) {
        guard let url = note(linkedAs: block.note, from: tabID) else { return }
        let saved = coordinator.editNote(at: url) { text in
            // The note may have changed since the list was shown.
            guard MarkdownExcerpt.linkableBlocks(in: text).contains(where: { $0.range == block.range && $0.id == nil }) else { return nil }
            let mark = MarkdownExcerpt.naming(block.range, id: block.id, in: text)
            return (text as NSString).replacingCharacters(in: NSRange(location: mark.location, length: 0), with: mark.text)
        }
        if !saved { showStatus("Could not mark the paragraph in “\(url.lastPathComponent)”, so this link leads nowhere yet.", duration: 6) }
    }

    /// Turns a plain mention of the note at `target` into a link to it.
    func link(_ mention: UnlinkedMention, to target: URL) {
        let source = mention.mention.sourceURL
        let written = attachmentLinks(to: [target], from: source)
        let name = target.deletingPathExtension().lastPathComponent
        let link: String
        if written.hasPrefix("[["), mention.text != name {
            // The sentence keeps reading as it was written.
            link = written.dropLast(2).prefix { $0 != "|" } + "|\(mention.text)]]"
        } else {
            link = written
        }
        let range = NSRange(location: mention.mention.rangeLocation, length: (mention.text as NSString).length)
        let saved = coordinator.editNote(at: source) { text in
            let text = text as NSString
            guard range.upperBound <= text.length, text.substring(with: range) == mention.text else { return nil }
            return text.replacingCharacters(in: range, with: link)
        }
        showStatus(saved ? "Linked in “\(source.lastPathComponent)”" : "“\(source.lastPathComponent)” has changed. Nothing was linked.")
    }
}
