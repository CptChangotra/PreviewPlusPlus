import Foundation
import PreviewCore
import Synchronization
import UniformTypeIdentifiers

/// A file other than a picture or PDF that a note shows: `![[Note]]`, `![[Note#Heading]]`, `![[Note#^block]]`,
/// `![[song.mp3]]` or `![](clip.mp4)`.
struct MarkdownFileEmbed: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case note, audio, video }

    let kind: Kind
    /// As written, with the part of the note it stands for.
    let target: String
    let isWikilink: Bool
    let source: String
    let range: NSRange

    private static let syntax = try! NSRegularExpression(
        pattern: #"(?<!\\)!\[\[([^\[\]\n]+)\]\]|(?<!\\)!\[[^\[\]\n]*\]\((<[^<>\n]+>|[^\s()\n]+)\)"#
    )

    static func parse(_ markdown: String, ignoring codeRanges: [NSRange]? = nil) -> [Self] {
        guard markdown.contains("![") else { return [] }
        let text = markdown as NSString
        let matches = syntax.matches(in: markdown, range: NSRange(location: 0, length: text.length))
        guard !matches.isEmpty else { return [] }
        let code = codeRanges ?? WorkspaceLinkParser.parse(markdown: markdown).codeBlockRanges
        let ignored = code + (markdown.contains("%%") ? MarkdownExcerpt.hiddenRanges(in: markdown, code: code) : [])
        return matches.compactMap { match in
            guard !ignored.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return nil }
            let isWikilink = match.range(at: 1).location != NSNotFound
            var target = text.substring(with: match.range(at: isWikilink ? 1 : 2))
            if isWikilink {
                target = String(target.prefix { $0 != "|" }).trimmingCharacters(in: .whitespaces)
                if target.hasSuffix("\\") { target.removeLast() }
            } else if target.hasPrefix("<") {
                target = String(target.dropFirst().dropLast())
            }
            guard let kind = kind(of: target, isWikilink: isWikilink) else { return nil }
            return Self(kind: kind, target: target, isWikilink: isWikilink,
                        source: text.substring(with: match.range), range: match.range)
        }
    }

    private static func kind(of target: String, isWikilink: Bool) -> Kind? {
        let path = isWikilink ? WorkspaceLinkParser.splitTargetAndAnchor(target).pathPart
            : WorkspaceLinkParser.splitMarkdownDestination(target).pathPart
        if !isWikilink, path.isEmpty || URL(string: target)?.scheme != nil { return nil }
        let ext = (path as NSString).pathExtension
        if WorkspaceLinkParser.isMediaExtension(ext) {
            return DocumentMedia.isAudio(ext) ? .audio : .video
        }
        let file = DocumentKind.detect(for: URL(fileURLWithPath: path.isEmpty ? "Note.md" : path))
        if file == .markdown { return .note }
        // `[[Version 1.2]]` has no extension, only a dot in its name.
        return isWikilink && file == .unsupported && !WorkspaceLinkParser.isImageExtension(ext) ? .note : nil
    }

    /// Whether an embed that can't be drawn is a link to follow. Pictures and PDFs have their own placeholders.
    static func isShownAsLink(_ source: String) -> Bool {
        guard source.hasPrefix("![[") else { return false }
        let target = source.dropFirst(3).prefix { !"|]#".contains($0) }
        let ext = (String(target).trimmingCharacters(in: .whitespaces) as NSString).pathExtension.lowercased()
        return ext != "pdf" && !WorkspaceLinkParser.isImageExtension(ext)
    }
}

enum DocumentMedia {
    static func isAudio(_ ext: String) -> Bool { UTType(filenameExtension: ext)?.conforms(to: .audio) == true }
}

/// The part of a note that another note shows.
struct EmbeddedNote: Hashable, Sendable {
    let url: URL
    let title: String
    let markdown: String
    /// Tells apart two parts of the same note.
    var id: String { url.path + "#" + title }

    static func load(_ target: String, isWikilink: Bool, resolve: (String, Bool) -> MarkdownResolvedLinkMeta?) -> EmbeddedNote? {
        guard let meta = resolve(target, isWikilink), meta.isResolved, let url = meta.url,
              DocumentKind.detect(for: url) == .markdown, let text = EmbeddedNoteFiles.text(of: url) else { return nil }
        let anchor = (isWikilink ? WorkspaceLinkParser.splitTargetAndAnchor(target)
            : WorkspaceLinkParser.splitMarkdownDestination(target)).anchor
        guard let range = MarkdownExcerpt.range(of: anchor, in: text) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        let title = anchor.map { $0.hasPrefix("^") ? name : "\(name) › \($0.replacingOccurrences(of: "#", with: " › "))" } ?? name
        return EmbeddedNote(url: url, title: title, markdown: (text as NSString).substring(with: range))
    }
}

/// Embedded notes are looked up on every restyling, so their text is only read again once the file has changed.
private enum EmbeddedNoteFiles {
    private struct Entry { let date: Date; let size: Int; let text: String }
    private static let entries = Mutex<[String: Entry]>([:])

    static func text(of url: URL) -> String? {
        guard let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let date = values.contentModificationDate, let size = values.fileSize, size <= 2_000_000 else { return nil }
        if let known = entries.withLock({ $0[url.path] }), known.date == date, known.size == size { return known.text }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        entries.withLock {
            if $0.count >= 64 { $0.removeAll() }
            $0[url.path] = Entry(date: date, size: size, text: text)
        }
        return text
    }
}

extension MarkdownHTMLRenderer {
    /// A line that only embeds a note, drawn as that note. Nil for every other line.
    func noteEmbedHTML(_ line: String) -> String? {
        guard line.hasPrefix("!["), context.isInsideWorkspace, !context.readsOnlyTheNote,
              let embed = MarkdownFileEmbed.parse(line, ignoring: []).first, embed.kind == .note, embed.source == line,
              let note = EmbeddedNote.load(embed.target, isWikilink: embed.isWikilink, resolve: context.linkMeta) else { return nil }
        guard context.embedPath.count < 4, !context.embedPath.contains(note.id) else { return nil }
        return html(for: note, target: embed.target)
    }

    func html(for note: EmbeddedNote, target: String?) -> String {
        var inner = context.embedding(note)
        inner.embedPath.append(note.id)
        let body = MarkdownHTMLRenderer(context: inner).renderBodyHTML(note.markdown)
        let title = escapeHTML(note.title)
        let heading = target.map { "<a class=\"note-embed-title\" href=\"previewpp-note:\(anchorToken($0))\">\(title)</a>" }
            ?? "<span class=\"note-embed-title\">\(title)</span>"
        return "<div class=\"note-embed\">\(heading)\(body)</div>"
    }
}

extension MarkdownHTMLRenderContext {
    /// For the text of a note shown inside another. Its own paths start in its own folder.
    func embedding(_ note: EmbeddedNote) -> MarkdownHTMLRenderContext {
        let folder = note.url.deletingLastPathComponent()
        let root = workspaceRootURL, images = resolveImageURL, links = resolveLinkMeta
        var context = MarkdownHTMLRenderContext(
            baseDirectoryURL: folder, workspaceRootURL: root, isInsideWorkspace: isInsideWorkspace,
            loadRemoteImages: loadRemoteImages, contentWidth: contentWidth, renderHTML: renderHTML,
            resolveImageURL: { path, isWikilink in
                if isWikilink { return images?(path, true) }
                let file = URL(fileURLWithPath: path.removingPercentEncoding ?? path, relativeTo: folder).standardizedFileURL
                guard let root, WorkspaceScopeGate.isInsideWorkspace(fileURL: file, workspaceRootURL: root) else { return nil }
                return file
            },
            resolveLinkMeta: { target, isWikilink in
                if isWikilink, target.hasPrefix("#") {
                    return MarkdownResolvedLinkMeta(isResolved: true, tooltipPath: nil, url: note.url)
                }
                return links?(target, isWikilink) ?? MarkdownResolvedLinkMeta(isResolved: false, tooltipPath: nil)
            }
        )
        context.style = style
        context.accent = accent
        context.onExternalDependency = onExternalDependency
        context.embedPath = embedPath
        return context
    }
}

extension EmbeddedNote {
    /// Only the beginning of a long note is drawn inside another.
    func shortened(to length: Int) -> EmbeddedNote {
        guard markdown.utf16.count > length else { return self }
        let text = markdown as NSString
        let end = text.lineRange(for: NSRange(location: length, length: 0)).location
        return EmbeddedNote(url: url, title: title, markdown: text.substring(to: end > 0 ? end : length))
    }
}
