import Foundation

/// Files and folders that changed path inside the app, oldest first.
public struct WorkspaceMoveHistory: Equatable, Sendable {
    private var moves: [(from: String, to: String)] = []

    public init() {}

    public var isEmpty: Bool { moves.isEmpty }

    public mutating func append(from source: URL, to destination: URL) {
        moves.append((Self.canonicalPath(source), Self.canonicalPath(destination)))
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.moves.elementsEqual(rhs.moves) { $0 == $1 }
    }

    /// Where a path from before the moves is now.
    func current(_ path: String) -> String {
        moves.reduce(path) { Self.replacing($1.from, with: $1.to, in: $0) }
    }

    /// Where a path was before the moves.
    func original(_ path: String) -> String {
        moves.reversed().reduce(path) { Self.replacing($1.to, with: $1.from, in: $0) }
    }

    var leafNames: [String] {
        moves.flatMap { [($0.from as NSString).lastPathComponent, ($0.to as NSString).lastPathComponent] }
    }

    static func replacing(_ prefix: String, with replacement: String, in path: String) -> String {
        if path == prefix { return replacement }
        return path.hasPrefix(prefix + "/") ? replacement + path.dropFirst(prefix.count) : path
    }

    /// Resolves the folder only. A renamed symlink must keep its own path, not its target's.
    private static func canonicalPath(_ url: URL) -> String {
        let url = url.standardizedFileURL
        return WorkspaceScopeGate.resolveCanonicalURL(url.deletingLastPathComponent())
            .appendingPathComponent(url.lastPathComponent).path
    }
}

/// Edits the links in a note so each one still opens the file it opened before a rename or move.
///
/// A link is changed only when it would now open nothing, or something else. Every replacement is
/// parsed and resolved before it is used, and a link with no working replacement is left as it was.
public struct WorkspaceLinkRewriter: Sendable {
    public struct Result: Equatable, Sendable {
        public let text: String
        public let updatedCount: Int
        public let brokenCount: Int
    }

    private let before: WorkspaceLinkResolverSnapshot
    private let after: WorkspaceLinkResolverSnapshot
    private let history: WorkspaceMoveHistory
    private let affectedNames: Set<String>

    /// `snapshot` lists the files where they are now.
    public init(snapshot: WorkspaceLinkResolverSnapshot, history: WorkspaceMoveHistory) {
        after = snapshot
        before = snapshot.undoing(history)
        self.history = history

        // Reading every link in a large workspace from disk is slow. Only these names can be affected.
        var names = Set(history.leafNames.flatMap(Self.spellings))
        for entry in snapshot.entriesByPath.values {
            let original = history.original(entry.path)
            // A folder rename also changes which of several notes with one name comes first.
            guard original != entry.path, snapshot.sharesName(entry) else { continue }
            names.formUnion(Self.spellings(entry.fileName))
        }
        affectedNames = names
    }

    /// Notes whose indexed links may need a change. Checks names only, so it reads no files.
    public func notesToCheck() -> [String] {
        after.entriesByPath.values.filter { entry in
            entry.kind == .markdown && (hasMoved(entry.path)
                || entry.outgoingLinks.contains { mayBeAffected($0.targetPathPart) }
                || entry.embeddedImageDestinations.contains { mayBeAffected($0.removingPercentEncoding ?? $0) })
        }.map(\.path).sorted()
    }

    /// `path` is where the note is now. Returns `nil` when no link was affected.
    public func rewrite(_ text: String, inNoteAt path: String) -> Result? {
        let note = URL(fileURLWithPath: path)
        let previousNote = URL(fileURLWithPath: history.original(path))
        let checksEveryLink = hasMoved(path)
        let source = text as NSString

        let parsed = WorkspaceLinkParser.parse(markdown: text)
        let references = (parsed.links.map(Reference.init) + parsed.images.filter { !$0.isRemote }.map(Reference.init))
            .sorted { $0.range.location < $1.range.location }

        var output = ""
        var copied = 0
        var updated = 0
        var broken = 0
        for reference in references {
            guard reference.range.location >= copied,
                  checksEveryLink || mayBeAffected(reference.path),
                  !Self.isEscaped(at: reference.range.location, in: source),
                  let old = resolve(reference, in: before, from: previousNote) else { continue }
            let target = WorkspaceScopeGate.resolveCanonicalURL(URL(fileURLWithPath: history.current(old.url.path)))
            let goal = Goal(url: target, anchor: reference.anchor, allowsChoice: old.isAmbiguous)
            if opens(reference, goal, from: note) { continue }
            guard let replacement = replacement(
                for: reference, syntax: source.substring(with: reference.range), previousTarget: old.url, goal: goal, from: note
            ) else {
                broken += 1
                continue
            }
            output += source.substring(with: NSRange(location: copied, length: reference.range.location - copied))
            output += replacement
            copied = reference.range.upperBound
            updated += 1
        }
        guard updated > 0 || broken > 0 else { return nil }
        output += source.substring(from: copied)
        return Result(text: output, updatedCount: updated, brokenCount: broken)
    }

    // MARK: - Finding what a link opens

    private struct Reference {
        let target: String
        /// Decoded, without the anchor.
        let path: String
        let anchor: String?
        let isWikilink: Bool
        let isImage: Bool
        let range: NSRange

        init(_ link: MarkdownParsedLink) {
            target = link.rawTarget
            path = link.targetPathPart
            anchor = link.headingAnchor
            isWikilink = link.isWikilink
            isImage = false
            range = NSRange(location: link.rangeLocation, length: link.rangeLength)
        }

        init(_ image: MarkdownParsedImage) {
            target = image.destination
            path = image.destination.removingPercentEncoding ?? image.destination
            anchor = nil
            isWikilink = image.isWikilink
            isImage = true
            range = NSRange(location: image.rangeLocation, length: image.rangeLength)
        }
    }

    private struct Goal {
        let url: URL
        let anchor: String?
        /// The link already asked which file to open.
        let allowsChoice: Bool
    }

    private func resolve(
        _ reference: Reference, in snapshot: WorkspaceLinkResolverSnapshot, from note: URL
    ) -> (url: URL, isAmbiguous: Bool)? {
        if reference.isImage {
            return snapshot.resolveImageURL(destination: reference.target, isWikilink: reference.isWikilink, from: note)
                .map { ($0, false) }
        }
        guard case .resolved(let url, _, let isAmbiguous, _) = snapshot.resolveLink(
            rawTarget: reference.target, isWikilink: reference.isWikilink, from: note
        ) else { return nil }
        return (url, isAmbiguous)
    }

    private func opens(_ reference: Reference, _ goal: Goal, from note: URL) -> Bool {
        guard reference.anchor == goal.anchor, let found = resolve(reference, in: after, from: note) else { return false }
        let path = WorkspaceScopeGate.resolveCanonicalURL(found.url).path
        return Self.folded(path) == Self.folded(goal.url.path) && (goal.allowsChoice || !found.isAmbiguous)
    }

    private func hasMoved(_ path: String) -> Bool { history.original(path) != path }

    private func mayBeAffected(_ path: String) -> Bool {
        path.split(separator: "/").contains { affectedNames.contains(Self.folded(String($0))) }
    }

    private static func folded(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Every way a link can spell a file name.
    private static func spellings(_ name: String) -> [String] {
        [name, DocumentTag.removingSuffix(fromFileName: name)].flatMap {
            [folded($0), folded(($0 as NSString).deletingPathExtension)]
        }
    }

    /// `\[[Note]]` is plain text.
    private static func isEscaped(at location: Int, in source: NSString) -> Bool {
        var backslashes = 0
        while location - backslashes > 0, source.character(at: location - backslashes - 1) == 92 { backslashes += 1 }
        return !backslashes.isMultiple(of: 2)
    }

    // MARK: - Writing the new link

    private func replacement(
        for reference: Reference, syntax: String, previousTarget: URL, goal: Goal, from note: URL
    ) -> String? {
        let candidates = reference.isWikilink
            ? wikilinks(for: reference, syntax: syntax, previousTarget: previousTarget, goal: goal, from: note)
            : markdownLinks(for: reference, syntax: syntax, previousTarget: previousTarget, goal: goal, from: note)
        return candidates.first { candidate in
            let parsed = WorkspaceLinkParser.parse(markdown: candidate)
            let found = parsed.links.map(Reference.init) + parsed.images.map(Reference.init)
            guard found.count == 1, let only = found.first, only.isImage == reference.isImage,
                  only.range == NSRange(location: 0, length: (candidate as NSString).length) else { return false }
            return opens(only, goal, from: note)
        }
    }

    private func wikilinks(
        for reference: Reference, syntax: String, previousTarget: URL, goal: Goal, from note: URL
    ) -> [String] {
        let opening = reference.isImage ? "![[" : "[["
        let inner = String(syntax.dropFirst(opening.count).dropLast(2))
        let label = inner.firstIndex(of: "|").map { String(inner[$0...]) } ?? ""
        let target = inner.dropLast(label.count)
        let anchor = target.firstIndex(of: "#").map { String(target[$0...]) } ?? ""

        let relative = Self.relativePath(to: goal.url, from: note.deletingLastPathComponent())
        let fromRoot = Self.relativePath(to: goal.url, from: after.rootURL)
        let previousFromRoot = Self.relativePath(to: previousTarget, from: before.rootURL)
        let typedFolder = Self.folder(of: reference.path)
        let usedRoot = Self.folded(typedFolder) == Self.folded(Self.folder(of: previousFromRoot))
        let folders = [typedFolder] + (usedRoot || typedFolder.isEmpty
            ? [Self.folder(of: fromRoot), Self.folder(of: relative)]
            : [Self.folder(of: relative), Self.folder(of: fromRoot)]) + [""]
        let names = Self.names(for: goal.url, like: reference.path, previousTarget: previousTarget)
        let links = folders.flatMap { folder in names.map { "\(opening)\(folder)\($0)\(anchor)\(label)]]" } }

        // A name containing #, |, [ or ] cannot be written inside [[ ]].
        let name = DocumentTag.removingSuffix(fromFileName: goal.url.lastPathComponent) as NSString
        let visible = name.deletingPathExtension.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        let text = reference.isImage ? visible + label : (label.isEmpty ? visible : String(label.dropFirst()))
        let encodedAnchor = anchor.isEmpty ? "" : "#" + Self.encoded(String(anchor.dropFirst()), keepingUnicode: false)
        let markdown = "\(reference.isImage ? "!" : "")[\(text)](\(Self.encoded(relative, keepingUnicode: false))\(encodedAnchor))"
        return links + [markdown]
    }

    private func markdownLinks(
        for reference: Reference, syntax: String, previousTarget: URL, goal: Goal, from note: URL
    ) -> [String] {
        guard let bracket = syntax.range(of: "](") else { return [] }
        let written = syntax[bracket.upperBound...].dropLast()
        let isAngled = written.hasPrefix("<")
        let destination = isAngled ? written.dropFirst().dropLast() : written
        let hash = reference.isImage ? nil : destination.firstIndex(of: "#")
        let anchor = hash.map { String(destination[$0...]) } ?? ""
        let writtenPath = destination[..<(hash ?? destination.endIndex)]

        let typedFolder = Self.folder(of: reference.path)
        let folders = reference.path.hasPrefix("/")
            ? ["/" + Self.folder(of: Self.relativePath(to: goal.url, from: after.rootURL))]
            : [typedFolder, Self.folder(of: Self.relativePath(to: goal.url, from: note.deletingLastPathComponent()))]
        let names = Self.names(for: goal.url, like: reference.path, previousTarget: previousTarget)
        let keepsUnicode = !writtenPath.allSatisfy(\.isASCII)
        return folders.flatMap { folder in
            names.map { name in
                let path = isAngled
                    ? Self.encoded(folder + name, disallowed: "%#<>")
                    : Self.encoded(folder + name, keepingUnicode: keepsUnicode)
                return syntax[..<bracket.upperBound] + (isAngled ? "<\(path)\(anchor)>" : path + anchor) + ")"
            }
        }
    }

    /// The new file name, with or without its extension to match how the link was typed.
    private static func names(for target: URL, like typed: String, previousTarget: URL) -> [String] {
        let full = [target.lastPathComponent, DocumentTag.removingSuffix(fromFileName: target.lastPathComponent)]
        let short = full.map { ($0 as NSString).deletingPathExtension }
        let previous = previousTarget.pathExtension
        let typedExtension = !previous.isEmpty && folded(typed).hasSuffix("." + folded(previous))
        return typedExtension ? full : short + full
    }

    /// Everything up to and including the last slash.
    private static func folder(of path: String) -> String {
        path.lastIndex(of: "/").map { String(path[...$0]) } ?? ""
    }

    private static func relativePath(to target: URL, from folder: URL) -> String {
        let base = folder.standardizedFileURL.pathComponents
        let path = target.standardizedFileURL.pathComponents
        let shared = zip(base, path).prefix { $0 == $1 }.count
        return (Array(repeating: "..", count: base.count - shared) + path.dropFirst(shared)).joined(separator: "/")
    }

    private static let linkSafe = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "%#?()<>[]\\ "))

    private static func encoded(_ path: String, keepingUnicode: Bool) -> String {
        String(path.flatMap { character -> String in
            if keepingUnicode, !character.isASCII { return String(character) }
            return String(character).addingPercentEncoding(withAllowedCharacters: linkSafe) ?? String(character)
        })
    }

    private static func encoded(_ path: String, disallowed: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: disallowed).inverted) ?? path
    }
}
