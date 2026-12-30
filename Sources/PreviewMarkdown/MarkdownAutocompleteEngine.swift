import Foundation
import PreviewCore

public struct MarkdownCompletionItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let insertText: String
    public let cursorBacktrack: Int
    public let symbolName: String
    /// A block that gets its id once this suggestion is taken.
    public var newBlock: MarkdownNewBlock?

    public init(
        id: String,
        title: String,
        subtitle: String,
        insertText: String,
        cursorBacktrack: Int = 0,
        symbolName: String
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.insertText = insertText
        self.cursorBacktrack = cursorBacktrack
        self.symbolName = symbolName
    }
}

public struct MarkdownNewBlock: Hashable, Sendable {
    /// The note as written in the link. Empty for the note being edited.
    public let note: String
    public let range: NSRange
    public let id: String
}

/// What the workspace knows and the text being edited does not.
@MainActor
public struct MarkdownSuggestionSource {
    /// The text of the note a link names.
    public var text: (String) -> String?
    /// Other names of notes, from their properties.
    public var aliases: () -> [(alias: String, note: String)]
    /// The most used first.
    public var tags: () -> [String]
    /// Writes the id of a block into another note.
    public var nameBlock: (MarkdownNewBlock) -> Void

    public init(
        text: @escaping (String) -> String?, aliases: @escaping () -> [(alias: String, note: String)],
        tags: @escaping () -> [String], nameBlock: @escaping (MarkdownNewBlock) -> Void
    ) {
        (self.text, self.aliases, self.tags, self.nameBlock) = (text, aliases, tags, nameBlock)
    }
}

public struct MarkdownCompletionMatch: Sendable {
    public let replaceRange: NSRange
    public let items: [MarkdownCompletionItem]

    public init(replaceRange: NSRange, items: [MarkdownCompletionItem]) {
        self.replaceRange = replaceRange
        self.items = items
    }
}

/// Pure-Swift autocomplete, smart continuation, pairing, and auto-formatter for Markdown.
public struct MarkdownAutocompleteEngine: Sendable {
    public init() {}

    public static let slashCommands: [MarkdownCompletionItem] = [
        MarkdownCompletionItem(id: "h1", title: "Heading 1", subtitle: "# Section title", insertText: "# ", symbolName: "h.square"),
        MarkdownCompletionItem(id: "h2", title: "Heading 2", subtitle: "## Subsection", insertText: "## ", symbolName: "textformat.size.larger"),
        MarkdownCompletionItem(id: "h3", title: "Heading 3", subtitle: "### Topic", insertText: "### ", symbolName: "textformat.size"),
        MarkdownCompletionItem(id: "todo", title: "Checklist", subtitle: "- [ ] Task item", insertText: "- [ ] ", symbolName: "checklist"),
        MarkdownCompletionItem(id: "bullet", title: "Bullet List", subtitle: "- List item", insertText: "- ", symbolName: "list.bullet"),
        MarkdownCompletionItem(id: "code", title: "Code Block", subtitle: "Fenced code snippet", insertText: "```\n\n```", cursorBacktrack: 4, symbolName: "chevron.left.forwardslash.chevron.right"),
        MarkdownCompletionItem(id: "quote", title: "Blockquote", subtitle: "> Callout or quote", insertText: "> ", symbolName: "text.quote"),
        MarkdownCompletionItem(id: "table", title: "Table", subtitle: "2-column Markdown table", insertText: "| Column 1 | Column 2 |\n| --- | --- |\n|  |  |", cursorBacktrack: 8, symbolName: "tablecells"),
        MarkdownCompletionItem(id: "hr", title: "Divider", subtitle: "Horizontal rule ---", insertText: "\n---\n", symbolName: "minus"),
        MarkdownCompletionItem(id: "callout", title: "Callout", subtitle: "> [!note] Highlighted box", insertText: "> [!note] ", symbolName: "exclamationmark.bubble"),
        MarkdownCompletionItem(id: "tip", title: "Tip", subtitle: "> [!tip] Callout", insertText: "> [!tip] ", symbolName: "lightbulb"),
        MarkdownCompletionItem(id: "warning", title: "Warning", subtitle: "> [!warning] Callout", insertText: "> [!warning] ", symbolName: "exclamationmark.triangle"),
        MarkdownCompletionItem(id: "footnote", title: "Footnote", subtitle: "^[Written in place]", insertText: "^[]", cursorBacktrack: 1, symbolName: "textformat.superscript"),
        MarkdownCompletionItem(id: "comment", title: "Comment", subtitle: "%%Only you see it%%", insertText: "%%%%", cursorBacktrack: 2, symbolName: "eye.slash")
    ]

    /// Text that depends on when it is inserted.
    static func dateCommands(at date: Date = Date()) -> [MarkdownCompletionItem] {
        let day = MarkdownTemplate.string(from: date, format: "YYYY-MM-DD"), time = MarkdownTemplate.string(from: date, format: "HH:mm")
        return [
            MarkdownCompletionItem(id: "today", title: "Today’s Date", subtitle: day, insertText: day, symbolName: "calendar"),
            MarkdownCompletionItem(id: "now", title: "Current Time", subtitle: time, insertText: time, symbolName: "clock")
        ]
    }

    /// `[[Note#` and `[[Note#^` go on with the headings and blocks of that note.
    private func anchors(_ inner: String, in text: String, source: ((String) -> String?)?) -> [MarkdownCompletionItem] {
        let hash = inner.firstIndex(of: "#")!
        let note = String(inner[..<hash]), typed = String(inner[inner.index(after: hash)...])
        guard let content = note.isEmpty ? text : source?(note) else { return [] }
        func matches(_ value: String, _ query: String) -> Bool {
            query.isEmpty || value.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        if typed.hasPrefix("^") {
            let query = String(typed.dropFirst())
            return MarkdownExcerpt.linkableBlocks(in: content).lazy.filter {
                // The line being typed is not a place to link to.
                !(note.isEmpty && $0.text.contains("[[#" + typed)) && (matches($0.text, query) || matches($0.id ?? "", query))
            }.prefix(50).map { block in
                let id = block.id ?? Self.blockID(for: block.text)
                var item = MarkdownCompletionItem(
                    id: "block-\(block.range.location)", title: String(block.text.prefix(80)).replacingOccurrences(of: "\n", with: " "),
                    subtitle: block.id.map { "^" + $0 } ?? "", insertText: "[[\(note)#^\(id)]]", symbolName: "text.alignleft"
                )
                if block.id == nil { item.newBlock = MarkdownNewBlock(note: note, range: block.range, id: id) }
                return item
            }
        }
        return WorkspaceLinkParser.parse(markdown: content, outlineOnly: true).headings.filter { matches($0.title, typed) }.prefix(50).map {
            // These characters would end the link.
            let title = $0.title.filter { !"[]|#^".contains($0) }.trimmingCharacters(in: .whitespaces)
            return MarkdownCompletionItem(id: "heading-\($0.characterLocation)", title: $0.title, subtitle: "H\($0.level)",
                                          insertText: "[[\(note)#\(title)]]", symbolName: "number")
        }
    }

    /// The same text always gets the same id, however often the list is built.
    static func blockID(for text: String) -> String {
        let hash = text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        let id = String(hash, radix: 36)
        return String((String(repeating: "0", count: 6) + id).suffix(6))
    }

    /// Computes context-aware completions at `cursorUTF16Offset`.
    public func completions(
        in text: String,
        cursorUTF16Offset: Int,
        workspaceFileNames: [String] = [],
        noteText: ((String) -> String?)? = nil,
        aliases: () -> [(alias: String, note: String)] = { [] },
        tags: () -> [String] = { [] }
    ) -> MarkdownCompletionMatch? {
        let nsText = text as NSString
        guard cursorUTF16Offset >= 0, cursorUTF16Offset <= nsText.length else { return nil }

        let lineRange = nsText.lineRange(for: NSRange(location: cursorUTF16Offset, length: 0))
        let prefixRange = NSRange(location: lineRange.location, length: cursorUTF16Offset - lineRange.location)
        let linePrefix = nsText.substring(with: prefixRange)

        // 1. Wikilink autocomplete: [[query
        if let wikiRange = linePrefix.range(of: "[[", options: .backwards) {
            let afterBrackets = String(linePrefix[wikiRange.upperBound...])
            if !afterBrackets.contains("]]") {
                let query = afterBrackets.lowercased()
                let startUTF16 = lineRange.location + linePrefix[..<wikiRange.lowerBound].utf16.count
                let replaceRange = NSRange(location: startUTF16, length: cursorUTF16Offset - startUTF16)

                if afterBrackets.contains("#"), !afterBrackets.contains("|") {
                    let items = anchors(afterBrackets, in: text, source: noteText)
                    return items.isEmpty ? nil : MarkdownCompletionMatch(replaceRange: replaceRange, items: items)
                }

                var items = Self.linkNames(matching: query, in: workspaceFileNames).map { name in
                    MarkdownCompletionItem(id: "wiki-\(name)", title: name, subtitle: "", insertText: "[[\(name)]]", symbolName: Self.symbol(for: name))
                }
                items += aliases().filter {
                    query.isEmpty || $0.alias.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }.prefix(20).map {
                    MarkdownCompletionItem(id: "alias-\($0.note)-\($0.alias)", title: $0.alias, subtitle: $0.note,
                                           insertText: "[[\($0.note)|\($0.alias)]]", symbolName: "arrowshape.turn.up.right")
                }
                if !items.isEmpty {
                    return MarkdownCompletionMatch(replaceRange: replaceRange, items: items)
                }
            }
        }

        // 2. Slash command at start of line or after whitespace: /query
        if let slashIndex = linePrefix.lastIndex(of: "/") {
            let beforeSlash = linePrefix[..<slashIndex]
            if beforeSlash.isEmpty || beforeSlash.last?.isWhitespace == true {
                let query = String(linePrefix[linePrefix.index(after: slashIndex)...]).lowercased()
                if !query.contains(" ") {
                    let startUTF16 = lineRange.location + beforeSlash.utf16.count
                    let replaceRange = NSRange(location: startUTF16, length: cursorUTF16Offset - startUTF16)
                    let matches = (Self.slashCommands + Self.dateCommands()).filter {
                        query.isEmpty
                            || $0.id.contains(query)
                            || $0.title.lowercased().contains(query)
                    }
                    if !matches.isEmpty {
                        return MarkdownCompletionMatch(replaceRange: replaceRange, items: matches)
                    }
                }
            }
        }

        // 3. Tags that are already used: `#pro`
        if let hash = linePrefix.range(of: #"(?<!\S)#[\p{L}\p{M}\p{N}_/-]+$"#, options: .regularExpression) {
            let typed = String(linePrefix[hash].dropFirst())
            let found = tags().filter { $0.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            // The tag being typed is in the index as well once the note is saved.
            let items = (found.filter { $0.lowercased().hasPrefix(typed.lowercased()) } + found.filter { !$0.lowercased().hasPrefix(typed.lowercased()) })
                .filter { $0 != typed }.prefix(20).map {
                    MarkdownCompletionItem(id: "tag-\($0)", title: "#\($0)", subtitle: "", insertText: "#\($0) ", symbolName: "tag")
                }
            if !items.isEmpty {
                let start = lineRange.location + linePrefix[..<hash.lowerBound].utf16.count
                return MarkdownCompletionMatch(replaceRange: NSRange(location: start, length: cursorUTF16Offset - start), items: Array(items))
            }
        }

        // 4. Checkbox autocomplete when typing `- [`
        let trimmedPrefix = linePrefix.trimmingCharacters(in: .whitespaces)
        if trimmedPrefix == "- [" || trimmedPrefix == "* [" {
            let indent = String(linePrefix.prefix { $0 == " " || $0 == "\t" })
            let replaceRange = prefixRange
            return MarkdownCompletionMatch(
                replaceRange: replaceRange,
                items: [
                    MarkdownCompletionItem(id: "chk-open", title: "Unchecked Task", subtitle: "- [ ] ", insertText: "\(indent)- [ ] ", symbolName: "square"),
                    MarkdownCompletionItem(id: "chk-done", title: "Completed Task", subtitle: "- [x] ", insertText: "\(indent)- [x] ", symbolName: "checkmark.square")
                ]
            )
        }

        return nil
    }

    /// Names that start with what was typed come first, then those with a word that does, then all others that contain it.
    private static func linkNames(matching query: String, in files: [String]) -> [String] {
        var groups: [[String]] = [[], [], []], seen: Set<String> = []
        for file in files {
            let name = file.hasSuffix(".md") ? String(file.dropLast(3)) : file
            var group = 0
            if !query.isEmpty {
                guard let found = name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
                if found.lowerBound > name.startIndex {
                    let before = name[name.index(before: found.lowerBound)]
                    group = before.isLetter || before.isNumber ? 2 : 1
                }
            }
            if seen.insert(name).inserted { groups[group].append(name) }
        }
        return Array(groups.joined().prefix(50))
    }

    /// The same symbols as in the sidebar.
    private static func symbol(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf", "rtf": "doc.richtext.fill"
        case "epub": "book.closed.fill"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "svg": "photo.fill"
        case "json": "curlybraces"
        default: "doc.text.fill"
        }
    }

    /// Computes automatic list/quote continuation (or marker removal on empty item) when pressing Enter.
    public func continuationForNewline(
        in text: String,
        cursorUTF16Offset: Int
    ) -> (replaceRange: NSRange, insertText: String)? {
        let nsText = text as NSString
        guard cursorUTF16Offset >= 0, cursorUTF16Offset <= nsText.length else { return nil }
        let lineRange = nsText.lineRange(for: NSRange(location: cursorUTF16Offset, length: 0))
        let prefixRange = NSRange(location: lineRange.location, length: cursorUTF16Offset - lineRange.location)
        let linePrefix = nsText.substring(with: prefixRange)

        let indent = String(linePrefix.prefix { $0 == " " || $0 == "\t" })
        let rest = String(linePrefix.dropFirst(indent.count))

        // Checklist item: - [ ] or - [x] or * [ ]
        for marker in ["- [ ] ", "- [x] ", "- [X] ", "- [] ", "* [ ] ", "* [x] ", "* [] "] {
            if rest.hasPrefix(marker) {
                let content = rest.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
                if content.isEmpty {
                    return (prefixRange, "")
                }
                let bullet = marker.first ?? "-"
                return (NSRange(location: cursorUTF16Offset, length: 0), "\n\(indent)\(bullet) [ ] ")
            }
        }

        // Unordered list: - or *
        for marker in ["- ", "* ", "+ "] {
            if rest.hasPrefix(marker) {
                let content = rest.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
                if content.isEmpty {
                    return (prefixRange, "")
                }
                return (NSRange(location: cursorUTF16Offset, length: 0), "\n\(indent)\(marker)")
            }
        }

        // Ordered list: 1. 2. etc.
        if let dotRange = rest.range(of: #"^\d+\. "#, options: .regularExpression) {
            let numberPart = rest[dotRange].dropLast(2)
            let content = rest[dotRange.upperBound...].trimmingCharacters(in: .whitespaces)
            if content.isEmpty {
                return (prefixRange, "")
            }
            if let num = Int(numberPart), num < Int.max {
                return (NSRange(location: cursorUTF16Offset, length: 0), "\n\(indent)\(num + 1). ")
            }
        }

        // Blockquote: >
        if rest.hasPrefix("> ") {
            let content = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if content.isEmpty {
                return (prefixRange, "")
            }
            return (NSRange(location: cursorUTF16Offset, length: 0), "\n\(indent)> ")
        }

        if !indent.isEmpty {
            return (NSRange(location: cursorUTF16Offset, length: 0), "\n\(indent)")
        }
        return nil
    }

    public func autoPairClosing(for input: String) -> String? {
        switch input {
        case "[": "]"
        case "(": ")"
        case "*": "*"
        case "$": "$"
        default: nil
        }
    }

    /// Auto-formats a Markdown document cleanly while preserving fenced code blocks.
    public func formatDocument(_ markdown: String) -> String {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalized.components(separatedBy: "\n")
        var output: [String] = []
        var inCodeBlock = false
        var previousWasBlank = false

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeBlock.toggle()
                output.append(rawLine)
                previousWasBlank = false
                continue
            }

            if inCodeBlock {
                output.append(rawLine)
                continue
            }

            // Preserve intentional Markdown two-space hard line break
            let hasHardBreak = rawLine.hasSuffix("  ")
            var line = rawLine.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
            if hasHardBreak && !line.isEmpty {
                line += "  "
            }

            if line.isEmpty {
                if !previousWasBlank && !output.isEmpty {
                    output.append("")
                }
                previousWasBlank = true
                continue
            }
            previousWasBlank = false

            // Normalize ATX heading spacing: `#Title` -> `# Title` and strip trailing spaces on headings
            if line.range(of: #"^#{1,6}(?:\s|[^\s#])"#, options: .regularExpression) != nil {
                line = line.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
                if let headingMatch = line.range(of: #"^(#{1,6})([^\s#])"#, options: .regularExpression) {
                    let hashes = line[headingMatch].prefix { $0 == "#" }
                    let rest = line[line.index(line.startIndex, offsetBy: hashes.count)...]
                    line = "\(hashes) \(rest)"
                }
            }

            // Normalize list indentation tabs -> 2 spaces & unify `+` -> `-` at list start
            if let plusRange = line.range(of: #"^(\s*)\+\s+"#, options: .regularExpression) {
                let indent = line[plusRange].prefix { $0 == " " || $0 == "\t" }
                let rest = line[plusRange.upperBound...]
                line = "\(indent)- \(rest)"
            }

            output.append(line)
        }

        while output.last?.isEmpty == true {
            output.removeLast()
        }

        if output.isEmpty {
            return ""
        }
        return output.joined(separator: "\n") + "\n"
    }
}
