import Foundation

/// Pure-Swift Markdown-to-HTML renderer producing a soothing, native macOS WebKit document.
public struct MarkdownHTMLRenderer: Sendable {
    public init() {}

    public func renderDocument(_ markdown: String, title: String = "Preview") -> String {
        let body = renderBodyHTML(markdown)
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escapeHTML(title))</title>
        <style>
        :root {
            color-scheme: light dark;
            --bg: #faf9f6;
            --surface: #f2f0ea;
            --text: #25272a;
            --muted: #666b73;
            --border: rgba(0, 0, 0, 0.09);
            --accent: #3d6b82;
            --code-bg: rgba(120, 130, 140, 0.11);
            --quote-bar: #88a496;
        }
        @media (prefers-color-scheme: dark) {
            :root {
                --bg: #181a1c;
                --surface: #202326;
                --text: #e3e5e8;
                --muted: #9aa1aa;
                --border: rgba(255, 255, 255, 0.10);
                --accent: #74a9c4;
                --code-bg: rgba(255, 255, 255, 0.08);
                --quote-bar: #6e9482;
            }
        }
        * { box-sizing: border-box; }
        body {
            margin: 0;
            padding: 36px 40px 64px;
            background: var(--bg);
            color: var(--text);
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
            font-size: 15px;
            line-height: 1.68;
            -webkit-font-smoothing: antialiased;
        }
        main {
            max-width: 74ch;
            margin: 0 auto;
        }
        h1, h2, h3, h4, h5, h6 {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif;
            line-height: 1.28;
            letter-spacing: -0.015em;
            margin: 1.4em 0 0.55em;
            font-weight: 650;
        }
        h1 { font-size: 1.85em; border-bottom: 1px solid var(--border); padding-bottom: 0.3em; margin-top: 0.2em; }
        h2 { font-size: 1.45em; }
        h3 { font-size: 1.2em; }
        p { margin: 0.75em 0; }
        a { color: var(--accent); text-decoration: none; }
        a:hover { text-decoration: underline; }
        code {
            font-family: "SF Mono", ui-monospace, Menlo, monospace;
            font-size: 0.88em;
            background: var(--code-bg);
            padding: 0.15em 0.38em;
            border-radius: 5px;
        }
        pre {
            background: var(--surface);
            border: 1px solid var(--border);
            border-radius: 10px;
            padding: 14px 16px;
            overflow-x: auto;
            margin: 1em 0;
        }
        pre code {
            background: transparent;
            padding: 0;
            font-size: 0.86em;
            line-height: 1.5;
        }
        blockquote {
            margin: 1em 0;
            padding: 4px 0 4px 16px;
            border-left: 3px solid var(--quote-bar);
            color: var(--muted);
        }
        ul, ol { padding-left: 1.5em; margin: 0.65em 0; }
        li { margin: 0.3em 0; }
        li.task-item { list-style: none; margin-left: -1.35em; }
        li.task-item input { margin-right: 0.5em; accent-color: var(--accent); }
        hr { border: none; border-top: 1px solid var(--border); margin: 1.8em 0; }
        table {
            width: 100%;
            border-collapse: collapse;
            margin: 1.1em 0;
            font-size: 0.94em;
        }
        th, td {
            border: 1px solid var(--border);
            padding: 8px 12px;
            text-align: left;
        }
        th { background: var(--surface); font-weight: 600; }
        img { max-width: 100%; border-radius: 8px; }
        .wikilink {
            color: var(--accent);
            background: var(--code-bg);
            padding: 0.1em 0.35em;
            border-radius: 4px;
            font-weight: 500;
        }
        </style>
        </head>
        <body>
        <main>
        \(body)
        </main>
        </body>
        </html>
        """
    }

    public func renderBodyHTML(_ markdown: String) -> String {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var html: [String] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Blank line
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                i += 1 // consume closing ```
                let classAttr = lang.isEmpty ? "" : " class=\"language-\(escapeHTML(lang))\""
                html.append("<pre><code\(classAttr)>\(escapeHTML(codeLines.joined(separator: "\n")))</code></pre>")
                continue
            }

            // Horizontal rule
            if isHorizontalRule(trimmed) {
                html.append("<hr>")
                i += 1
                continue
            }

            // ATX Heading
            if let (level, content) = parseHeading(trimmed) {
                html.append("<h\(level)>\(renderInline(content))</h\(level)>")
                i += 1
                continue
            }

            // Pipe table (header + separator)
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                let headers = splitTableRow(trimmed)
                i += 2
                var bodyRows: [[String]] = []
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") { break }
                    bodyRows.append(splitTableRow(rowTrimmed))
                    i += 1
                }
                var tableHTML = "<table><thead><tr>"
                for cell in headers {
                    tableHTML += "<th>\(renderInline(cell))</th>"
                }
                tableHTML += "</tr></thead><tbody>"
                for row in bodyRows {
                    tableHTML += "<tr>"
                    for colIndex in 0..<headers.count {
                        let cell = colIndex < row.count ? row[colIndex] : ""
                        tableHTML += "<td>\(renderInline(cell))</td>"
                    }
                    tableHTML += "</tr>"
                }
                tableHTML += "</tbody></table>"
                html.append(tableHTML)
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    let stripped = qt.dropFirst().trimmingCharacters(in: .whitespaces)
                    quoteLines.append(stripped)
                    i += 1
                }
                html.append("<blockquote>\(renderBodyHTML(quoteLines.joined(separator: "\n")))</blockquote>")
                continue
            }

            // Unordered list / checklist
            if isUnorderedListLine(trimmed) {
                var itemsHTML: [String] = []
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard isUnorderedListLine(lt) else { break }
                    let content = String(lt.dropFirst(2))
                    if content.hasPrefix("[ ] ") {
                        let taskText = String(content.dropFirst(4))
                        itemsHTML.append("<li class=\"task-item\"><input type=\"checkbox\" disabled>\(renderInline(taskText))</li>")
                    } else if content.hasPrefix("[x] ") || content.hasPrefix("[X] ") {
                        let taskText = String(content.dropFirst(4))
                        itemsHTML.append("<li class=\"task-item\"><input type=\"checkbox\" checked disabled>\(renderInline(taskText))</li>")
                    } else {
                        itemsHTML.append("<li>\(renderInline(content))</li>")
                    }
                    i += 1
                }
                html.append("<ul>\(itemsHTML.joined())</ul>")
                continue
            }

            // Ordered list
            if isOrderedListLine(trimmed) {
                var itemsHTML: [String] = []
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard let dotIdx = orderedListContentStart(lt) else { break }
                    let content = String(lt[dotIdx...])
                    itemsHTML.append("<li>\(renderInline(content))</li>")
                    i += 1
                }
                html.append("<ol>\(itemsHTML.joined())</ol>")
                continue
            }

            // Paragraph
            var paraLines: [String] = []
            while i < lines.count {
                let pt = lines[i].trimmingCharacters(in: .whitespaces)
                if pt.isEmpty || pt.hasPrefix("```") || pt.hasPrefix(">") ||
                    parseHeading(pt) != nil || isHorizontalRule(pt) ||
                    isUnorderedListLine(pt) || isOrderedListLine(pt) {
                    break
                }
                paraLines.append(pt)
                i += 1
            }
            html.append("<p>\(renderInline(paraLines.joined(separator: " ")))</p>")
        }

        return html.joined(separator: "\n")
    }

    // MARK: - Inline & Block Helpers

    public func renderInline(_ text: String) -> String {
        var result = escapeHTML(text)

        // Inline code first using placeholder tokens so inner symbols aren't formatted
        var codeSpans: [String] = []
        result = replacingRegex(#"`([^`]+)`"#, in: result) { groups in
            let idx = codeSpans.count
            codeSpans.append("<code>\(groups[1])</code>")
            return "\u{0007}CODE\(idx)\u{0007}"
        }

        // Images ![alt](url)
        result = replacingRegex(#"!\[([^\]]*)\]\(([^\)]+)\)"#, in: result) { groups in
            "<img src=\"\(groups[2])\" alt=\"\(groups[1])\">"
        }

        // Links [label](url)
        result = replacingRegex(#"\[([^\]]+)\]\(([^\)]+)\)"#, in: result) { groups in
            "<a href=\"\(groups[2])\">\(groups[1])</a>"
        }

        // Wikilinks [[Note Name]]
        result = replacingRegex(#"\[\[([^\]]+)\]\]"#, in: result) { groups in
            "<span class=\"wikilink\">\(groups[1])</span>"
        }

        // Bold **text** or __text__
        result = replacingRegex(#"\*\*([^\*]+)\*\*"#, in: result) { groups in
            "<strong>\(groups[1])</strong>"
        }
        result = replacingRegex(#"__([^_]+)__"#, in: result) { groups in
            "<strong>\(groups[1])</strong>"
        }

        // Italic *text*
        result = replacingRegex(#"\*([^\*]+)\*"#, in: result) { groups in
            "<em>\(groups[1])</em>"
        }

        // Strikethrough ~~text~~
        result = replacingRegex(#"~~([^~]+)~~"#, in: result) { groups in
            "<del>\(groups[1])</del>"
        }

        for (idx, span) in codeSpans.enumerated() {
            result = result.replacingOccurrences(of: "\u{0007}CODE\(idx)\u{0007}", with: span)
        }
        return result
    }

    private func parseHeading(_ line: String) -> (Int, String)? {
        var count = 0
        for ch in line {
            if ch == "#" { count += 1 } else { break }
        }
        guard (1...6).contains(count) else { return nil }
        let restIndex = line.index(line.startIndex, offsetBy: count)
        guard restIndex < line.endIndex, line[restIndex] == " " else { return nil }
        let content = String(line[line.index(after: restIndex)...]).trimmingCharacters(in: .whitespaces)
        return (count, content)
    }

    private func isHorizontalRule(_ line: String) -> Bool {
        let stripped = line.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" }
            || stripped.allSatisfy { $0 == "*" }
            || stripped.allSatisfy { $0 == "_" }
    }

    private func isUnorderedListLine(_ line: String) -> Bool {
        line.hasPrefix("- ") || line.hasPrefix("* ")
    }

    private func isOrderedListLine(_ line: String) -> Bool {
        orderedListContentStart(line) != nil
    }

    private func orderedListContentStart(_ line: String) -> String.Index? {
        var idx = line.startIndex
        var digits = 0
        while idx < line.endIndex, line[idx].isNumber {
            digits += 1
            idx = line.index(after: idx)
        }
        guard digits > 0, idx < line.endIndex, line[idx] == "." else { return nil }
        let afterDot = line.index(after: idx)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        return line.index(after: afterDot)
    }

    private func isTableSeparator(_ line: String) -> Bool {
        guard line.contains("|"), line.contains("-") else { return false }
        let cells = splitTableRow(line)
        return !cells.isEmpty && cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            return c.allSatisfy { $0 == "-" || $0 == ":" } && c.contains("-")
        }
    }

    private func splitTableRow(_ line: String) -> [String] {
        var working = line.trimmingCharacters(in: .whitespaces)
        if working.hasPrefix("|") { working.removeFirst() }
        if working.hasSuffix("|") { working.removeLast() }
        return working.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func replacingRegex(_ pattern: String, in input: String, transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }

        let mutable = NSMutableString(string: input)
        for match in matches.reversed() {
            var groups: [String] = []
            for idx in 0..<match.numberOfRanges {
                let r = match.range(at: idx)
                groups.append(r.location != NSNotFound ? ns.substring(with: r) : "")
            }
            mutable.replaceCharacters(in: match.range, with: transform(groups))
        }
        return mutable as String
    }
}
