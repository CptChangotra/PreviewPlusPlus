import Foundation

public struct MarkdownCompletionItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let insertText: String
    public let cursorBacktrack: Int
    public let symbolName: String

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
        MarkdownCompletionItem(id: "hr", title: "Divider", subtitle: "Horizontal rule ---", insertText: "\n---\n", symbolName: "minus")
    ]

    /// Computes context-aware completions at `cursorUTF16Offset`.
    public func completions(
        in text: String,
        cursorUTF16Offset: Int,
        workspaceFileNames: [String] = []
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

                let items = Self.linkNames(matching: query, in: workspaceFileNames).map { name in
                    MarkdownCompletionItem(id: "wiki-\(name)", title: name, subtitle: "", insertText: "[[\(name)]]", symbolName: Self.symbol(for: name))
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
                    let matches = Self.slashCommands.filter {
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

        // 3. Checkbox autocomplete when typing `- [`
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
        for marker in ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] "] {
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

    /// Toggles inline wrapper (`**`, `*`, `` ` ``) around `selectedRange` or inserts an empty pair.
    public func toggleWrap(
        in text: String,
        selectedRange: NSRange,
        marker: String
    ) -> (newText: String, newSelection: NSRange) {
        let nsText = NSMutableString(string: text)
        let selected = nsText.substring(with: selectedRange)
        if selected.hasPrefix(marker) && selected.hasSuffix(marker) && selected.count >= marker.count * 2 {
            let inner = String(selected.dropFirst(marker.count).dropLast(marker.count))
            nsText.replaceCharacters(in: selectedRange, with: inner)
            return (nsText as String, NSRange(location: selectedRange.location, length: (inner as NSString).length))
        }
        let wrapped = "\(marker)\(selected)\(marker)"
        nsText.replaceCharacters(in: selectedRange, with: wrapped)
        let cursorRange: NSRange
        if selected.isEmpty {
            cursorRange = NSRange(location: selectedRange.location + (marker as NSString).length, length: 0)
        } else {
            cursorRange = NSRange(location: selectedRange.location, length: (wrapped as NSString).length)
        }
        return (nsText as String, cursorRange)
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
