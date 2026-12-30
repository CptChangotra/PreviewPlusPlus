import Foundation

/// A place a note links to.
public struct OutgoingLink: Identifiable, Equatable, Sendable {
    public var id: String { "\(isWikilink ? "w" : "m"):\(rawTarget)" }
    public let rawTarget: String
    public let isWikilink: Bool
    /// Nil when there is no such file yet.
    public let url: URL?
    public let title: String
}

/// A note's name in another note, written without linking to it.
public struct UnlinkedMention: Identifiable, Equatable, Sendable {
    public var id: String { mention.id }
    public let mention: BacklinkMention
    public let text: String
}

public struct TagCount: Identifiable, Equatable, Sendable {
    public var id: String { name.lowercased() }
    public let name: String
    public let count: Int
}

extension WorkspaceLinkIndex {
    /// Where a note's links lead, each place once, in the order they appear.
    public func outgoingLinks(from noteURL: URL) -> [OutgoingLink] {
        let resolver = resolverSnapshot()
        let source = WorkspaceScopeGate.resolveCanonicalURL(noteURL)
        var seen = Set<String>()
        return (entriesByPath[source.path]?.outgoingLinks ?? []).compactMap { link in
            guard !link.targetPathPart.isEmpty else { return nil }
            switch resolver.resolveLink(rawTarget: link.rawTarget, isWikilink: link.isWikilink, from: source) {
            case .resolved(let url, _, _, _):
                guard url != source, seen.insert(url.path).inserted else { return nil }
                let title = DocumentKind.detect(for: url) == .markdown ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
                return OutgoingLink(rawTarget: link.rawTarget, isWikilink: link.isWikilink, url: url, title: title)
            case .unresolved(let name, _):
                guard seen.insert("?" + name.lowercased()).inserted else { return nil }
                return OutgoingLink(rawTarget: link.rawTarget, isWikilink: link.isWikilink, url: nil, title: name)
            }
        }
    }

    /// Every tag in the workspace with how many notes use it, the most used first.
    public func tagCounts() -> [TagCount] {
        var counts: [String: (name: String, count: Int)] = [:]
        for entry in entriesByPath.values.sorted(by: { $0.path < $1.path }) {
            var seen = Set<String>()
            for tag in entry.tags where seen.insert(tag.name.lowercased()).inserted {
                counts[tag.name.lowercased(), default: (tag.name, 0)].count += 1
            }
        }
        return counts.values.map { TagCount(name: $0.name, count: $0.count) }.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Reads the other notes for the name or an alias of this one where it is not linked yet.
    public func unlinkedMentions(of noteURL: URL) async -> [UnlinkedMention] {
        let target = WorkspaceScopeGate.resolveCanonicalURL(noteURL)
        let entries = entriesByPath
        let worker = Task.detached(priority: .utility) { Self.findUnlinkedMentions(of: target, in: entries) }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }

    nonisolated static func findUnlinkedMentions(
        of target: URL, in entries: [String: IndexedFileEntry], limit: Int = 200
    ) -> [UnlinkedMention] {
        guard let note = entries[target.path] else { return [] }
        let title = (DocumentTag.removingSuffix(fromFileName: note.fileName) as NSString).deletingPathExtension
        let names = ([title] + note.aliases).filter { $0.count > 1 }.sorted { $0.count > $1.count }
        guard !names.isEmpty, let pattern = try? NSRegularExpression(
            pattern: #"(?<![\p{L}\p{N}_])(?:"# + names.map(NSRegularExpression.escapedPattern).joined(separator: "|") + #")(?![\p{L}\p{N}_])"#,
            options: .caseInsensitive
        ) else { return [] }
        var found: [UnlinkedMention] = []
        for entry in entries.values.sorted(by: { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending })
        where entry.kind == .markdown && entry.path != target.path {
            if Task.isCancelled || found.count >= limit { break }
            let source = URL(fileURLWithPath: entry.path)
            guard let text = try? String(contentsOf: source, encoding: .utf8) else { continue }
            let ns = text as NSString
            let matches = pattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let parsed = WorkspaceLinkParser.parse(markdown: text)
            let taken = parsed.codeBlockRanges
                + parsed.links.map { NSRange(location: $0.rangeLocation, length: $0.rangeLength) }
                + parsed.images.map { NSRange(location: $0.rangeLocation, length: $0.rangeLength) }
                + webLinks.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
            let body = MarkdownExcerpt.bodyStart(of: text)
            for match in matches where match.range.location >= body && found.count < limit {
                guard !taken.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { continue }
                let before = ns.substring(to: match.range.location)
                found.append(UnlinkedMention(
                    mention: BacklinkMention(
                        sourceURL: source, sourceTitle: entry.stem, relativePath: entry.relativePath,
                        lineNumber: before.reduce(1) { $0 + ($1.isNewline ? 1 : 0) },
                        snippet: ns.substring(with: ns.lineRange(for: match.range)).trimmingCharacters(in: .whitespacesAndNewlines),
                        headingAnchor: nil, rangeLocation: match.range.location
                    ),
                    text: ns.substring(with: match.range)
                ))
            }
        }
        return found
    }

    private nonisolated static let webLinks = try! NSRegularExpression(pattern: #"\[[^\]\n]*\]\([^)\n]*\)|https?://\S+"#)
}
