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
                || entry.embeddedImageDestinations.contains {
                    let path = Self.imagePath($0).path
                    return mayBeAffected(path.removingPercentEncoding ?? path)
                })
        }.map(\.path).sorted()
    }

    /// `path` is where the note is now. Returns `nil` when no link was affected.
    public func rewrite(_ text: String, inNoteAt path: String) -> Result? {
        let note = URL(fileURLWithPath: path)
        let previousNote = URL(fileURLWithPath: history.original(path))
        let checksEveryLink = hasMoved(path)
        let source = text as NSString

        let parsed = WorkspaceLinkParser.parse(markdown: text)
        let references = Self.references(in: parsed, of: source).sorted { $0.edited.location < $1.edited.location }
        let literal = Self.literalBlocks(in: source, outside: parsed.codeBlockRanges)

        var output = ""
        var copied = 0
        var updated = 0
        var broken = 0
        for reference in references {
            guard reference.edited.location >= copied,
                  checksEveryLink || mayBeAffected(reference.path),
                  !Self.isEscaped(at: reference.range.location, in: source),
                  !literal.contains(where: { NSLocationInRange(reference.range.location, $0) }),
                  let old = resolve(reference, in: before, from: previousNote) else { continue }
            let target = WorkspaceScopeGate.resolveCanonicalURL(URL(fileURLWithPath: history.current(old.url.path)))
            if old.choices.count > 1 {
                // The app asks which file to open, so which one was meant is not known. Say so if the likeliest is gone.
                let choices = resolve(reference, in: after, from: note)?.choices ?? []
                if !choices.contains(where: { Self.isSameFile($0, target) }) { broken += 1 }
                continue
            }
            let goal = Goal(url: target, anchor: reference.anchor)
            if opens(reference, goal, from: note) { continue }
            guard let replacement = replacement(
                for: reference, syntax: source.substring(with: reference.range), previousTarget: old.url, goal: goal, from: note
            ) else {
                broken += 1
                continue
            }
            output += source.substring(with: NSRange(location: copied, length: reference.edited.location - copied))
            output += replacement
            copied = reference.edited.upperBound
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
        /// `![[chart.png]]`, or the same with a PDF.
        let isEmbed: Bool
        let range: NSRange
        /// The part that changes. Only the address, so a picture that is the text of a link changes on its own.
        let edited: NSRange

        var isPDF: Bool { (path as NSString).pathExtension.lowercased() == "pdf" }

        init(_ link: MarkdownParsedLink, in source: NSString) {
            target = link.rawTarget
            path = link.targetPathPart
            anchor = link.headingAnchor
            isWikilink = link.isWikilink
            isEmbed = source.character(at: link.rangeLocation) == 33
            range = NSRange(location: link.rangeLocation, length: link.rangeLength)
            edited = isWikilink ? range : Self.address(in: source.substring(with: range), at: range)
        }

        init(_ image: MarkdownParsedImage) {
            let parts = WorkspaceLinkRewriter.imagePath(image.destination)
            target = parts.path
            path = parts.path.removingPercentEncoding ?? parts.path
            anchor = parts.anchor
            isWikilink = image.isWikilink
            isEmbed = true
            range = NSRange(location: image.rangeLocation, length: image.rangeLength)
            edited = isWikilink ? range : Self.address(in: image.rawSyntax, at: range)
        }

        private static func address(in syntax: String, at range: NSRange) -> NSRange {
            guard let address = WorkspaceLinkParser.address(in: syntax) else { return range }
            let place = NSRange(address, in: syntax)
            return NSRange(location: range.location + place.location, length: place.length)
        }
    }

    private struct Goal {
        let url: URL
        let anchor: String?
    }

    private static func references(in parsed: MarkdownDocumentParseResult, of source: NSString) -> [Reference] {
        parsed.links.map { Reference($0, in: source) } + parsed.images.filter { !$0.isRemote }.map(Reference.init)
    }

    /// `![Paper](Paper.pdf#page=2)` shows a page. In other images, `#` is part of the name.
    private static func imagePath(_ destination: String) -> (path: String, anchor: String?) {
        let (path, anchor) = WorkspaceLinkParser.splitTargetAndAnchor(destination)
        return (path as NSString).pathExtension.lowercased() == "pdf" ? (path, anchor) : (destination, nil)
    }

    /// `choices` has more than one file when the app would ask which to open.
    private func resolve(
        _ reference: Reference, in snapshot: WorkspaceLinkResolverSnapshot, from note: URL
    ) -> (url: URL, choices: [URL])? {
        if reference.isEmbed, !(reference.isPDF && reference.isWikilink) {
            func find(from place: URL) -> URL? {
                snapshot.resolveImageURL(destination: reference.target, isWikilink: reference.isWikilink, from: place)
            }
            // The path to a PDF may also start at the workspace folder.
            return (find(from: note) ?? (reference.isPDF ? find(from: snapshot.rootURL.appendingPathComponent("_")) : nil)).map { ($0, [$0]) }
        }
        guard case .resolved(let url, _, _, let candidates) = snapshot.resolveLink(
            rawTarget: reference.target, isWikilink: reference.isWikilink, from: note
        ) else { return nil }
        return (url, candidates.isEmpty ? [url] : candidates)
    }

    private func opens(_ reference: Reference, _ goal: Goal, from note: URL) -> Bool {
        guard reference.anchor == goal.anchor, let found = resolve(reference, in: after, from: note) else { return false }
        return found.choices.count == 1 && Self.isSameFile(found.url, goal.url)
    }

    private static func isSameFile(_ found: URL, _ target: URL) -> Bool {
        folded(WorkspaceScopeGate.resolveCanonicalURL(found).path) == folded(target.path)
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

    /// Math and `<pre>` blocks are shown as written. The parser finds the other kinds of code.
    private static let literalBlock = try! NSRegularExpression(
        pattern: #"^[ \t>]*(?:\$\$.*?\$\$[ \t\r]*$|<pre\b.*?</pre>)"#,
        options: [.anchorsMatchLines, .dotMatchesLineSeparators, .caseInsensitive]
    )

    private static func literalBlocks(in source: NSString, outside code: [NSRange]) -> [NSRange] {
        // `$$` in a shell script does not start math.
        let text = NSMutableString(string: source)
        for range in code { text.replaceCharacters(in: range, with: String(repeating: " ", count: range.length)) }
        return literalBlock.matches(in: text as String, range: NSRange(location: 0, length: text.length)).map(\.range)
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
        func references(in text: String) -> [Reference] {
            Self.references(in: WorkspaceLinkParser.parse(markdown: text), of: text as NSString)
        }
        let count = references(in: syntax).count
        guard let candidate = candidates.first(where: { candidate in
            let found = references(in: candidate), whole = NSRange(location: 0, length: (candidate as NSString).length)
            guard found.count == count, let link = found.first(where: { $0.range == whole }), link.isEmbed == reference.isEmbed else { return false }
            return opens(link, goal, from: note)
        }) else { return nil }
        // Whatever surrounds the address is as it was.
        let kept = (before: reference.edited.location - reference.range.location, after: reference.range.upperBound - reference.edited.upperBound)
        let text = candidate as NSString
        return text.substring(with: NSRange(location: kept.before, length: text.length - kept.before - kept.after))
    }

    private func wikilinks(
        for reference: Reference, syntax: String, previousTarget: URL, goal: Goal, from note: URL
    ) -> [String] {
        let opening = reference.isEmbed ? "![[" : "[["
        let inner = String(syntax.dropFirst(opening.count).dropLast(2))
        let bar = inner.range(of: #"\\?\|"#, options: .regularExpression)
        let label = bar.map { String(inner[$0.lowerBound...]) } ?? ""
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
        let text = reference.isEmbed ? visible + label : (bar.map { String(inner[$0.upperBound...]) } ?? visible)
        let encodedAnchor = anchor.isEmpty ? "" : "#" + Self.encoded(String(anchor.dropFirst()), keepingUnicode: false)
        let markdown = "\(reference.isEmbed ? "!" : "")[\(text)](\(Self.encoded(relative, keepingUnicode: false))\(encodedAnchor))"
        return links + [markdown]
    }

    private func markdownLinks(
        for reference: Reference, syntax: String, previousTarget: URL, goal: Goal, from note: URL
    ) -> [String] {
        let isHTML = syntax.hasPrefix("<")
        guard let place = WorkspaceLinkParser.address(in: syntax) else { return [] }
        let written = syntax[place], opening = syntax[..<place.lowerBound], closing = syntax[place.upperBound...]
        let isAngled = written.hasPrefix("<")
        let destination = isAngled ? written.dropFirst().dropLast() : written
        let hash = reference.isEmbed && reference.anchor == nil ? nil : destination.firstIndex(of: "#")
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
                if isHTML {
                    // `&` and quotes have a meaning of their own in HTML.
                    let path = Self.encoded(folder + name, keepingUnicode: keepsUnicode)
                        .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "'", with: "%27")
                    return opening + path + anchor + closing
                }
                let path = isAngled
                    ? Self.encoded(folder + name, disallowed: "%#<>")
                    : Self.encoded(folder + name, keepingUnicode: keepsUnicode)
                return opening + (isAngled ? "<\(path)\(anchor)>" : path + anchor) + closing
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
