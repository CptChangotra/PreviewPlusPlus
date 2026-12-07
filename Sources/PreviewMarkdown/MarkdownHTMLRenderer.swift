import Foundation
import os
import PreviewCore

public struct MarkdownResolvedLinkMeta: Equatable, Sendable {
    public let isResolved: Bool
    public let tooltipPath: String?

    public init(isResolved: Bool, tooltipPath: String? = nil) {
        self.isResolved = isResolved
        self.tooltipPath = tooltipPath
    }
}

public struct MarkdownHTMLRenderContext: Sendable {
    public let baseDirectoryURL: URL?
    public let workspaceRootURL: URL?
    public let isInsideWorkspace: Bool
    public let loadRemoteImages: Bool
    public let resolveImageURL: (@Sendable (String, Bool) -> URL?)?
    public let resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?

    public init(
        baseDirectoryURL: URL? = nil,
        workspaceRootURL: URL? = nil,
        isInsideWorkspace: Bool = true,
        loadRemoteImages: Bool = false,
        resolveImageURL: (@Sendable (String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil
    ) {
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceRootURL = workspaceRootURL
        self.isInsideWorkspace = isInsideWorkspace
        self.loadRemoteImages = loadRemoteImages
        self.resolveImageURL = resolveImageURL
        self.resolveLinkMeta = resolveLinkMeta
    }
}

/// Pure-Swift Markdown-to-HTML renderer producing a soothing, native macOS WebKit document.
public struct MarkdownHTMLRenderer: Sendable {
    private let baseDirectoryURL: URL?
    private let context: MarkdownHTMLRenderContext

    public init(baseDirectoryURL: URL? = nil) {
        self.baseDirectoryURL = baseDirectoryURL
        self.context = MarkdownHTMLRenderContext(
            baseDirectoryURL: baseDirectoryURL,
            isInsideWorkspace: true,
            loadRemoteImages: true
        )
    }

    public init(context: MarkdownHTMLRenderContext) {
        self.baseDirectoryURL = context.baseDirectoryURL
        self.context = context
    }

    public func renderDocument(_ markdown: String, title: String = "Preview") -> String {
        let body = renderBodyHTML(markdown)
        let imgSrcPolicy = context.loadRemoteImages
            ? "file: http: https: previewpp-image:"
            : "previewpp-image:"
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src \(imgSrcPolicy)">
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
        img { max-width: 100%; height: auto; display: block; margin: 0.45em 0; border-radius: 8px; background: transparent; cursor: pointer; }
        .image-click { display: inline-block; max-width: 100%; }
        .image-placeholder {
            display: inline-flex;
            align-items: center;
            gap: 8px;
            padding: 10px 14px;
            border-radius: 8px;
            border: 1px dashed var(--border);
            background: var(--surface);
            color: var(--muted);
            font-size: 0.88em;
            margin: 0.45em 0;
        }
        .wikilink {
            color: var(--accent);
            background: var(--code-bg);
            padding: 0.1em 0.35em;
            border-radius: 4px;
            font-weight: 500;
        }
        .wikilink.unresolved, a.unresolved {
            opacity: 0.68;
            background: transparent;
            border-bottom: 1px dashed var(--muted);
            border-radius: 0;
            padding: 0 0.12em;
        }
        mark {
            background: rgba(255, 224, 102, 0.45);
            color: inherit;
            padding: 0.05em 0.22em;
            border-radius: 3px;
        }
        .tag {
            color: var(--accent);
            background: rgba(61, 107, 130, 0.12);
            padding: 0.08em 0.45em;
            border-radius: 999px;
            font-size: 0.85em;
            font-weight: 500;
        }
        .math-display {
            display: block;
            text-align: center;
            margin: 1.1em 0;
            padding: 10px 14px;
            overflow-x: auto;
            font-size: 1.14em;
        }
        .math-inline {
            font-size: 1.04em;
            padding: 0 2px;
        }
        .callout {
            margin: 1em 0;
            padding: 12px 14px;
            border-radius: 8px;
            border-left: 4px solid var(--callout-color, var(--accent));
            background: var(--surface);
        }
        .callout-title {
            font-weight: 600;
            margin-bottom: 6px;
            color: var(--callout-color, var(--accent));
            display: flex;
            align-items: center;
            gap: 6px;
        }
        .callout-tip { --callout-color: #2f9e73; }
        .callout-warning, .callout-caution { --callout-color: #d97724; }
        .callout-important { --callout-color: #8b5cf6; }
        .callout-note, .callout-info { --callout-color: #3b82f6; }
        .footnotes {
            margin-top: 2em;
            padding-top: 1em;
            border-top: 1px solid var(--border);
            font-size: 0.9em;
            color: var(--muted);
        }
        .table-scroll { overflow-x: auto; }
        .mermaid { overflow-x: auto; }
        figure.mermaid { margin: 1em 0; padding: 1em; background: white; border-radius: 6px; }
        .mermaid svg { display: block; margin: auto; max-width: 100%; height: auto; }
        \(CodeSyntaxHighlighter.htmlCSS)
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
        var lines = normalized.components(separatedBy: "\n")

        // Strip YAML frontmatter if present at top of file
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let endIdx = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines = Array(lines.dropFirst(endIdx + 1))
        }

        var footnotes: [(String, String)] = []
        var references: [String: String] = [:]
        var filteredLines: [String] = []
        var activeFence: Int?
        for line in lines {
            if Task.isCancelled { return "" }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let fenceLength = trimmed.prefix(while: { $0 == "`" }).count
            if let length = activeFence {
                if fenceLength >= length && trimmed.dropFirst(fenceLength).allSatisfy(\.isWhitespace) {
                    activeFence = nil
                }
            } else if fenceLength >= 3 && !trimmed.dropFirst(fenceLength).contains("`") {
                activeFence = fenceLength
            } else if !line.hasPrefix("    "), !line.hasPrefix("\t"),
                      trimmed.hasPrefix("["), let delimiter = trimmed.range(of: "]:") {
                let key = String(trimmed[trimmed.index(after: trimmed.startIndex)..<delimiter.lowerBound])
                let body = trimmed[delimiter.upperBound...].trimmingCharacters(in: .whitespaces)
                if key.hasPrefix("^"), key.count > 1 {
                    footnotes.append((String(key.dropFirst()), body))
                    continue
                }
                if !key.isEmpty, let target = body.split(whereSeparator: \.isWhitespace).first {
                    let normalized = referenceKey(key)
                    if references[normalized] == nil { references[normalized] = String(target) }
                    continue
                }
            }
            filteredLines.append(line)
        }

        var headingOccurrences: [String: Int] = [:]
        var result = renderBlocks(filteredLines, references: references, depth: 0, headings: &headingOccurrences)
        if !footnotes.isEmpty {
            result += "\n<div class=\"footnotes\"><ol>"
            for (id, body) in footnotes {
                let anchor = escapeHTML(anchorToken(id))
                result += "<li id=\"fn-\(anchor)\">\(renderInline(body, references: references)) <a href=\"#fnref-\(anchor)\" aria-label=\"Back to reference\">↩</a></li>"
            }
            result += "</ol></div>"
        }
        return result
    }

    private func renderBlocks(
        _ lines: [String], references: [String: String], depth: Int, headings: inout [String: Int]
    ) -> String {
        guard depth < 32 else { return "<pre>\(escapeHTML(lines.joined(separator: "\n")))</pre>" }
        var inlineCache: [String: String] = [:]
        func inline(_ text: String) -> String {
            if let cached = inlineCache[text] { return cached }
            let html = renderInline(text, references: references)
            if inlineCache.count < 256, text.utf8.count <= 256 { inlineCache[text] = html }
            return html
        }

        var html: [String] = []
        var i = 0

        while i < lines.count {
            if Task.isCancelled { return "" }
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Blank line
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Display math block $$...$$
            if trimmed.hasPrefix("$$") {
                if trimmed.count > 4 && trimmed.hasSuffix("$$") {
                    let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                    html.append("<div class=\"math-display\">\(TeXMathMLRenderer.render(inner, display: true))</div>")
                    i += 1
                    continue
                }
                var mathLines: [String] = []
                let afterOpen = String(trimmed.dropFirst(2))
                if !afterOpen.isEmpty { mathLines.append(afterOpen) }
                i += 1
                while i < lines.count {
                    let mt = lines[i].trimmingCharacters(in: .whitespaces)
                    if mt.hasSuffix("$$") {
                        let beforeClose = String(mt.dropLast(2))
                        if !beforeClose.isEmpty { mathLines.append(beforeClose) }
                        i += 1
                        break
                    }
                    mathLines.append(lines[i])
                    i += 1
                }
                let tex = mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                html.append("<div class=\"math-display\">\(TeXMathMLRenderer.render(tex, display: true))</div>")
                continue
            }

            let fenceLength = trimmed.prefix(while: { $0 == "`" }).count
            if fenceLength >= 3 && !trimmed.dropFirst(fenceLength).contains("`") {
                let language = trimmed.dropFirst(fenceLength).split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    let ticks = candidate.prefix(while: { $0 == "`" }).count
                    if ticks >= fenceLength && candidate.dropFirst(ticks).allSatisfy(\.isWhitespace) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                if language.lowercased() == "mermaid" {
                    html.append("<pre class=\"mermaid\">\(escapeHTML(codeLines.joined(separator: "\n")))</pre>")
                    continue
                }
                let classAttr = language.isEmpty ? "" : " class=\"language-\(escapeHTML(language))\""
                html.append("<pre><code\(classAttr)>\(renderCode(codeLines.joined(separator: "\n"), language: language))</code></pre>")
                continue
            }

            if line.hasPrefix("    ") || line.hasPrefix("\t") {
                var codeLines: [String] = []
                while i < lines.count {
                    if lines[i].hasPrefix("    ") { codeLines.append(String(lines[i].dropFirst(4))) }
                    else if lines[i].hasPrefix("\t") { codeLines.append(String(lines[i].dropFirst())) }
                    else if lines[i].trimmingCharacters(in: .whitespaces).isEmpty { codeLines.append("") }
                    else { break }
                    i += 1
                }
                while codeLines.last == "" { codeLines.removeLast() }
                html.append("<pre><code>\(escapeHTML(codeLines.joined(separator: "\n")))</code></pre>")
                continue
            }

            if isHorizontalRule(trimmed) {
                html.append("<hr>")
                i += 1
                continue
            }

            if let (level, content) = parseHeading(trimmed) {
                html.append(renderHeading(level, text: content, displayed: inline(content), headings: &headings))
                i += 1
                continue
            }

            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                let headers = splitTableRow(trimmed)
                let alignments = splitTableRow(lines[i + 1]).map { marker in
                    switch (marker.hasPrefix(":"), marker.hasSuffix(":")) {
                    case (true, true): " style=\"text-align:center\""
                    case (true, false): " style=\"text-align:left\""
                    case (false, true): " style=\"text-align:right\""
                    default: ""
                    }
                }
                if headers.count == alignments.count {
                    i += 2
                    var table = ["<div class=\"table-scroll\"><table><thead><tr>"]
                    for (header, style) in zip(headers, alignments) {
                        table.append("<th\(style)>\(inline(header))</th>")
                    }
                    table.append("</tr></thead><tbody>")
                    var rowCount = 0
                    while i < lines.count {
                        let row = lines[i].trimmingCharacters(in: .whitespaces)
                        guard row.contains("|") else { break }
                        if rowCount < 2_000 {
                            let cells = splitTableRow(row)
                            table.append("<tr>")
                            for (column, style) in alignments.enumerated() {
                                let cell = column < cells.count ? cells[column] : ""
                                table.append("<td\(style)>\(inline(cell))</td>")
                            }
                            table.append("</tr>")
                        }
                        rowCount += 1
                        i += 1
                    }
                    table.append("</tbody></table></div>")
                    if rowCount > 2_000 { table.append("<p>Showing the first 2,000 of \(rowCount) table rows.</p>") }
                    html.append(table.joined())
                    continue
                }
            }

            // Blockquote & Obsidian Callouts (> [!note] Title)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    let rest = qt.dropFirst()
                    let stripped = String(rest.first == " " ? rest.dropFirst() : rest)
                    quoteLines.append(stripped)
                    i += 1
                }
                if let first = quoteLines.first,
                   first.hasPrefix("[!"),
                   let closeBracket = first.firstIndex(of: "]") {
                    let kind = String(first[first.index(first.startIndex, offsetBy: 2)..<closeBracket]).lowercased()
                    let customTitle = String(first[first.index(after: closeBracket)...]).trimmingCharacters(in: .whitespaces)
                    let title = customTitle.isEmpty ? kind.capitalized : customTitle
                    let body = renderBlocks(Array(quoteLines.dropFirst()), references: references, depth: depth + 1, headings: &headings)
                    html.append("""
                    <div class="callout callout-\(escapeHTML(kind))">
                        <div class="callout-title">\(escapeHTML(title))</div>
                        <div class="callout-body">\(body)</div>
                    </div>
                    """)
                } else {
                    html.append("<blockquote>\(renderBlocks(quoteLines, references: references, depth: depth + 1, headings: &headings))</blockquote>")
                }
                continue
            }

            if let marker = listMarker(line) {
                html.append(renderList(lines, index: &i, marker: marker, references: references, depth: 0))
                continue
            }

            var paragraph: [String] = []
            var setextLevel: Int?
            var headingSource: [String] = []
            while i < lines.count {
                let source = lines[i]
                let text = source.trimmingCharacters(in: .whitespaces)
                if !paragraph.isEmpty {
                    if let first = text.first, (first == "=" || first == "-"),
                       text.allSatisfy({ $0 == first }) {
                        setextLevel = first == "=" ? 1 : 2
                        i += 1
                        break
                    }
                    if text.isEmpty || text.hasPrefix("```") || text.hasPrefix(">") || text.hasPrefix("$$")
                        || parseHeading(text) != nil || isHorizontalRule(text) || listMarker(source) != nil {
                        break
                    }
                }
                headingSource.append(text)
                if source.hasSuffix("  ") {
                    paragraph.append(inline(text) + "<br>\n")
                } else if text.last == "\\", text.reversed().prefix(while: { $0 == "\\" }).count % 2 == 1 {
                    paragraph.append(inline(String(text.dropLast())) + "<br>\n")
                } else {
                    paragraph.append(inline(text))
                }
                i += 1
            }
            let displayed = paragraph.joined(separator: " ")
            if let level = setextLevel {
                html.append(renderHeading(level, text: headingSource.joined(separator: " "), displayed: displayed, headings: &headings))
            } else {
                html.append("<p>\(displayed)</p>")
            }
        }
        return html.joined(separator: "\n")
    }

    private struct ListMarker {
        let indentation: Int
        let number: Int?
        let content: String

        var tag: String { number == nil ? "ul" : "ol" }
    }

    private func listMarker(_ line: String) -> ListMarker? {
        let unindented = line.drop(while: { $0 == " " || $0 == "\t" })
        let indentation = line[..<unindented.startIndex].reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        guard let space = unindented.firstIndex(where: { $0 == " " || $0 == "\t" }) else { return nil }
        let marker = unindented[..<space]
        let content = unindented[space...].trimmingCharacters(in: .whitespaces)
        if marker == "-" || marker == "*" || marker == "+" {
            return ListMarker(indentation: indentation, number: nil, content: content)
        }
        if marker.last == "." || marker.last == ")", marker.count <= 10,
           let number = Int(marker.dropLast()), number >= 0 {
            return ListMarker(indentation: indentation, number: number, content: content)
        }
        return nil
    }

    private func renderList(
        _ lines: [String], index: inout Int, marker: ListMarker, references: [String: String], depth: Int
    ) -> String {
        let start = marker.number.flatMap { $0 == 1 ? nil : " start=\"\($0)\"" } ?? ""
        var result = ["<\(marker.tag)\(start)>"]
        while index < lines.count, let item = listMarker(lines[index]),
              item.indentation == marker.indentation, item.tag == marker.tag {
            let text = item.content
            if text.hasPrefix("[ ] ") || text.lowercased().hasPrefix("[x] ") {
                let checked = text.hasPrefix("[ ] ") ? "" : " checked"
                result.append("<li class=\"task-item\"><input type=\"checkbox\"\(checked) disabled>\(renderInline(String(text.dropFirst(4)), references: references))")
            } else {
                result.append("<li>\(renderInline(text, references: references))")
            }
            index += 1
            while index < lines.count, let child = listMarker(lines[index]), child.indentation > item.indentation {
                if depth < 32 {
                    result.append(renderList(lines, index: &index, marker: child, references: references, depth: depth + 1))
                } else {
                    result.append("<br>" + escapeHTML(child.content))
                    index += 1
                }
            }
            result.append("</li>")
        }
        result.append("</\(marker.tag)>")
        return result.joined()
    }

    private func referenceKey(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    private func anchorToken(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))) ?? ""
    }

    private func renderHeading(_ level: Int, text: String, displayed: String, headings: inout [String: Int]) -> String {
        let slug = text.lowercased().filter { $0.isLetter || $0.isNumber || $0.isWhitespace || $0 == "-" || $0 == "_" }
            .split(whereSeparator: \.isWhitespace).joined(separator: "-")
        let name = slug.isEmpty ? "heading" : slug
        let occurrence = headings[name, default: 0]
        headings[name] = occurrence + 1
        let id = occurrence == 0 ? name : "\(name)-\(occurrence)"
        return "<h\(level) id=\"\(escapeHTML(id))\">\(displayed)</h\(level)>"
    }

    public func renderInline(_ text: String) -> String {
        renderInline(text, references: [:])
    }

    private func renderInline(_ text: String, references: [String: String]) -> String {
        var result = escapeHTML(text.replacingOccurrences(of: "\u{0007}", with: "\u{fffd}"))
        guard text.utf8.count <= 100_000,
              text.utf8.contains(where: Self.inlineMarkers.contains) else { return result }

        // Protect HTML fragments until all Markdown transformations have finished.
        var protected: [String] = []
        func protect(_ html: String) -> String {
            defer { protected.append(html) }
            return "\u{0007}\(protected.count)\u{0007}"
        }

        result = replacingRegex(#"(\\[[:punct:]])|(?<!`)(`+)(?!`)(.+?)(?<!`)\2(?!`)|\$([^\s\$][^$\n]*?[^\s\$]|[^\s\$])\$"#, in: result) { groups in
            if !groups[1].isEmpty { return protect(String(groups[1].dropFirst())) }
            if !groups[4].isEmpty {
                let tex = unescapeHTML(groups[4])
                let rendered = TeXMathMLRenderer.render(tex, display: false)
                return protect("<span class=\"math-inline\">\(rendered)</span>")
            }
            var code = groups[3]
            if code.hasPrefix(" "), code.hasSuffix(" "), !code.allSatisfy(\.isWhitespace) {
                code = String(code.dropFirst().dropLast())
            }
            return protect("<code>\(code)</code>")
        }
        result = replacingRegex(#"!\[\[([^\[\]\n]+)\]\]"#, in: result) { groups in
            let rawInner = unescapeHTML(groups[1])
            let parts = rawInner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let target = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let ext = (target as NSString).pathExtension.lowercased()
            guard !target.isEmpty, WorkspaceLinkParser.isImageExtension(ext) else { return groups[0] }
            guard context.isInsideWorkspace else {
                return protect(groups[0])
            }
            let widthPt = parts.count > 1 ? Double(parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) : nil
            let alt = (parts.count > 1 && widthPt == nil)
                ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                : URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent
            return protect(renderImageElement(destination: target, alt: alt, widthPt: widthPt, isWikilink: true, rawSyntax: unescapeHTML(groups[0])))
        }
        result = replacingRegex(#"(!?)\[([^\[\]]*)\]\((&lt;[^<>\n]+?&gt;|[^\s\(\)]*(?:\([^\s\(\)]*\)[^\s\(\)]*)*)\)"#, in: result) { groups in
            let isImage = !groups[1].isEmpty
            guard let url = safeDestination(groups[3], image: isImage) else {
                return isImage ? groups[2] : groups[2]
            }
            if isImage {
                guard context.isInsideWorkspace else {
                    return protect(groups[0])
                }
                let rawAlt = replacingRegex("\u{0007}[0-9]+\u{0007}", in: groups[2]) { _ in "" }
                let (altText, widthPt) = splitAltWidth(unescapeHTML(rawAlt))
                return protect(renderImageElement(destination: unescapeHTML(url), alt: escapeHTML(altText), widthPt: widthPt, isWikilink: false, rawSyntax: unescapeHTML(groups[0])))
            }
            let label = renderEmphasis(groups[2])
            let unescapedDest = unescapeHTML(url)
            let lower = unescapedDest.lowercased()
            if lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:") || unescapedDest.hasPrefix("#") {
                return protect("<a href=\"\(url)\">\(label)</a>")
            }
            if let meta = context.resolveLinkMeta?(unescapedDest, false) {
                let unresolvedClass = meta.isResolved ? "" : " unresolved"
                let titleAttr = meta.tooltipPath.map { " title=\"\(escapeHTML($0))\"" } ?? ""
                return protect("<a class=\"md-note-link\(unresolvedClass)\" href=\"previewpp-mdlink:\(anchorToken(unescapedDest))\"\(titleAttr)>\(label)</a>")
            }
            return protect("<a href=\"\(url)\">\(label)</a>")
        }
        result = replacingRegex(#"\[([^\[\]]+)\]\[([^\[\]]*)\]"#, in: result) { groups in
            let key = referenceKey(groups[2].isEmpty ? groups[1] : groups[2])
            guard let target = references[key], let url = safeDestination(escapeHTML(target), image: false) else { return groups[0] }
            return protect("<a href=\"\(url)\">\(renderEmphasis(groups[1]))</a>")
        }
        result = replacingRegex(#"&lt;((?:https?://|mailto:)[^\s<>]+?)&gt;"#, in: result) { groups in
            guard let url = safeDestination(groups[1], image: false) else { return groups[0] }
            return protect("<a href=\"\(url)\">\(groups[1])</a>")
        }
        result = replacingRegex(#"\[\^([^\]]+)\]"#, in: result) { groups in
            let token = escapeHTML(anchorToken(groups[1]))
            return protect("<sup id=\"fnref-\(token)\"><a href=\"#fn-\(token)\">[\(groups[1])]</a></sup>")
        }
        result = replacingRegex(#"\[\[([^\]]+)\]\]"#, in: result) { groups in
            let parts = groups[1].split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let target = unescapeHTML(String(parts[0]))
            let label = String(parts.last ?? parts[0])
            guard !target.contains("\u{0007}") else { return groups[0] }
            if target.contains("#^") { return groups[0] }
            if !context.isInsideWorkspace {
                return protect("<a class=\"wikilink unresolved\" href=\"previewpp-note:\(anchorToken(target))\" title=\"Open a workspace to resolve links\">\(label)</a>")
            }
            if let meta = context.resolveLinkMeta?(target, true) {
                let unresolvedClass = meta.isResolved ? "" : " unresolved"
                let titleAttr = meta.tooltipPath.map { " title=\"\(escapeHTML($0))\"" } ?? ""
                return protect("<a class=\"wikilink\(unresolvedClass)\" href=\"previewpp-note:\(anchorToken(target))\"\(titleAttr)>\(label)</a>")
            }
            return protect("<a class=\"wikilink\" href=\"previewpp-note:\(anchorToken(target))\">\(label)</a>")
        }
        result = replacingRegex(#"==([^=]+)=="#, in: result) { "<mark>\($0[1])</mark>" }
        result = replacingRegex(#"(?<!\S)#([A-Za-z][A-Za-z0-9_/-]*)"#, in: result) { "<span class=\"tag\">#\($0[1])</span>" }
        result = renderEmphasis(result)
        // Fragments may contain earlier tokens, so expand references in reverse insertion order.
        for (index, fragment) in protected.enumerated().reversed() {
            result = result.replacingOccurrences(of: "\u{0007}\(index)\u{0007}", with: fragment)
        }
        return result
    }

    private func safeDestination(_ destination: String, image: Bool) -> String? {
        var url = destination
        if url.hasPrefix("&lt;"), url.hasSuffix("&gt;") {
            url = String(url.dropFirst(4).dropLast(4))
        }
        guard !url.isEmpty, !url.contains("\\"), !url.contains("\u{0007}"),
              !url.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let head = url.prefix(while: { $0 != "/" && $0 != "?" && $0 != "#" })
        if let colon = head.firstIndex(of: ":") {
            let scheme = head[..<colon].lowercased()
            let allowed = image ? ["https", "http", "file"] : ["https", "http", "mailto"]
            guard allowed.contains(scheme) else { return nil }
        }
        return url
    }

    private func splitAltWidth(_ rawAlt: String) -> (String, Double?) {
        if let pipe = rawAlt.lastIndex(of: "|") {
            let suffix = String(rawAlt[rawAlt.index(after: pipe)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let width = Double(suffix), width > 0, width <= 10_000 {
                return (String(rawAlt[..<pipe]).trimmingCharacters(in: .whitespacesAndNewlines), width)
            }
        }
        return (rawAlt, nil)
    }

    private func renderImageElement(
        destination: String,
        alt: String,
        widthPt: Double?,
        isWikilink: Bool,
        rawSyntax: String
    ) -> String {
        let lower = destination.lowercased()
        let isRemote = lower.hasPrefix("https://") || lower.hasPrefix("http://")
        if isRemote {
            guard context.loadRemoteImages else {
                return "<span class=\"image-placeholder\" title=\"Remote images are disabled in Markdown preferences\">🖼 Remote image blocked</span>"
            }
            let widthStyle = widthPt.map { " style=\"width: min(100%, \(Int($0))px);\"" } ?? ""
            return "<img src=\"\(escapeHTML(destination))\" alt=\"\(alt)\"\(widthStyle)>"
        }

        // Preserve raw relative fallback when used standalone in tests with nil baseDirectoryURL and nil resolver.
        if !isWikilink && context.resolveImageURL == nil && baseDirectoryURL == nil {
            let widthStyle = widthPt.map { " style=\"width: min(100%, \(Int($0))px);\"" } ?? ""
            return "<img src=\"\(escapeHTML(destination))\" alt=\"\(alt)\"\(widthStyle)>"
        }

        let resolvedFile: URL?
        if let customResolver = context.resolveImageURL {
            resolvedFile = customResolver(destination, isWikilink)
        } else if let baseDirectoryURL {
            let decoded = destination.removingPercentEncoding ?? destination
            let candidate = URL(fileURLWithPath: decoded, relativeTo: baseDirectoryURL).standardizedFileURL
            if let wsRoot = context.workspaceRootURL,
               !WorkspaceScopeGate.isInsideWorkspace(fileURL: candidate, workspaceRootURL: wsRoot) {
                resolvedFile = nil
            } else {
                resolvedFile = candidate
            }
        } else {
            resolvedFile = nil
        }

        guard let resolvedFile, FileManager.default.fileExists(atPath: resolvedFile.path) else {
            let filename = URL(fileURLWithPath: destination.removingPercentEncoding ?? destination).lastPathComponent
            let encoded = anchorToken(rawSyntax)
            return "<a class=\"image-click\" href=\"previewpp-missing-image:\(encoded)\"><span class=\"image-placeholder\" title=\"Missing image: \(escapeHTML(destination))\">🖼 Missing image: \(escapeHTML(filename))</span></a>"
        }

        var components = URLComponents()
        components.scheme = MarkdownLocalImages.scheme
        components.host = "local"
        components.path = resolvedFile.standardizedFileURL.path
        var sizeAttrs = ""
        var styleParts: [String] = []
        if let dims = MarkdownImageCache.readNaturalDimensions(at: resolvedFile) {
            components.queryItems = [URLQueryItem(name: "mtime", value: String(Int64(dims.mtime * 1000)))]
            let maxNatW = max(1, dims.width)
            if let widthPt {
                let capped = Int(widthPt)
                styleParts.append("width: min(100%, \(capped)px)")
            } else {
                styleParts.append("max-width: min(100%, \(maxNatW)px)")
            }
            sizeAttrs = " width=\"\(dims.width)\" height=\"\(dims.height)\""
        } else if let widthPt {
            styleParts.append("width: min(100%, \(Int(widthPt))px)")
        }
        let styleAttr = styleParts.isEmpty ? "" : " style=\"\(styleParts.joined(separator: "; ")); height: auto;\""
        let src = escapeHTML(components.string ?? "")
        let encodedPath = anchorToken(resolvedFile.standardizedFileURL.path)
        return "<a class=\"image-click\" href=\"previewpp-image-click:\(encodedPath)\"><img src=\"\(src)\" alt=\"\(alt)\"\(sizeAttrs)\(styleAttr)></a>"
    }

    private func localImageSource(_ escaped: String) -> String? {
        guard let baseDirectoryURL,
              let file = URL(string: unescapeHTML(escaped), relativeTo: baseDirectoryURL)?.absoluteURL,
              file.isFileURL, file.host == nil || file.host == "" || file.host == "localhost" else { return nil }
        var components = URLComponents()
        components.scheme = MarkdownLocalImages.scheme
        components.host = "local"
        components.path = file.standardizedFileURL.path
        return components.string.map(escapeHTML)
    }

    private func renderEmphasis(_ text: String) -> String {
        var result = text
        for (pattern, before, after) in Self.emphasis {
            result = replacingRegex(pattern, in: result) { "\(before)\($0[1])\(after)" }
        }
        return result
    }

    private static let emphasis: [(String, String, String)] = [
        (#"\*\*\*([^*]+)\*\*\*"#, "<em><strong>", "</strong></em>"),
        (#"\*\*([^*]+)\*\*"#, "<strong>", "</strong>"),
        (#"(?<![\p{L}\p{N}_])__([^_]+)__(?![\p{L}\p{N}_])"#, "<strong>", "</strong>"),
        (#"(?<![\p{L}\p{N}_])_([^_]+)_(?![\p{L}\p{N}_])"#, "<em>", "</em>"),
        (#"\*([^*]+)\*"#, "<em>", "</em>"),
        (#"~~([^~]+)~~"#, "<del>", "</del>")
    ]

    private static let inlineMarkers: Set<UInt8> = [33, 35, 36, 42, 60, 61, 91, 92, 95, 96, 126]

    private func renderCode(_ code: String, language: String) -> String {
        CodeSyntaxHighlighter.renderHTML(code, language: language)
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
        return working.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func unescapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static let regexCache = OSAllocatedUnfairLock(initialState: [String: NSRegularExpression]())

    private func replacingRegex(_ pattern: String, in input: String, transform: ([String]) -> String) -> String {
        let compiled: NSRegularExpression? = Self.regexCache.withLock { cache in
            if let cached = cache[pattern] { return cached }
            let regex = try? NSRegularExpression(pattern: pattern)
            cache[pattern] = regex
            return regex
        }
        guard let regex = compiled else { return input }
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

/// Pure-Swift offline TeX-to-MathML converter for WebKit's native MathML engine.
enum TeXMathMLRenderer {
    private static let symbols: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "iota": "ι", "kappa": "κ", "lambda": "λ",
        "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "rho": "ρ", "sigma": "σ", "tau": "τ",
        "upsilon": "υ", "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π",
        "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "pm": "±", "mp": "∓", "times": "×", "div": "÷", "cdot": "·", "ast": "∗",
        "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "ne": "≠", "neq": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "propto": "∝",
        "infty": "∞", "partial": "∂", "nabla": "∇", "sum": "∑", "prod": "∏", "int": "∫",
        "in": "∈", "notin": "∉", "subset": "⊂", "subseteq": "⊆", "cup": "∪", "cap": "∩",
        "forall": "∀", "exists": "∃", "neg": "¬", "land": "∧", "lor": "∨",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "mapsto": "↦",
        "lim": "lim", "sin": "sin", "cos": "cos", "tan": "tan", "log": "log", "ln": "ln", "exp": "exp"
    ]

    static func render(_ tex: String, display: Bool) -> String {
        guard tex.utf8.count <= 8_192 else { return "<span class=\"math-error\">Math expression is too large.</span>" }
        var scanner = Scanner(tex)
        let inner = scanner.parseSequence(stopAt: nil)
        guard scanner.idx == scanner.chars.count, !scanner.invalid else {
            return "<span class=\"math-error\">Invalid or unsupported LaTeX.</span>"
        }
        let dispAttr = display ? " display=\"block\"" : ""
        return "<math xmlns=\"http://www.w3.org/1998/Math/MathML\"\(dispAttr)><mrow>\(inner)</mrow></math>"
    }

    private struct Scanner {
        let chars: [Character]
        var idx: Int = 0
        var depth = 0
        var invalid = false

        init(_ s: String) {
            self.chars = Array(s)
        }

        mutating func skipSpaces() {
            while idx < chars.count && chars[idx].isWhitespace {
                idx += 1
            }
        }

        mutating func parseSequence(stopAt stop: Character?) -> String {
            var out = ""
            while idx < chars.count {
                skipSpaces()
                if idx >= chars.count { break }
                let ch = chars[idx]
                if let stop, ch == stop {
                    idx += 1
                    return out
                }
                if ch == "}" { break }
                out += parseAtomWithScripts()
            }
            if stop != nil { invalid = true }
            return out
        }

        mutating func parseAtomWithScripts() -> String {
            var base = parseAtom()
            var sub: String?
            var sup: String?
            while true {
                skipSpaces()
                guard idx < chars.count else { break }
                if chars[idx] == "_" && sub == nil {
                    idx += 1
                    sub = parseAtom()
                } else if chars[idx] == "^" && sup == nil {
                    idx += 1
                    sup = parseAtom()
                } else {
                    break
                }
            }
            if let sub, let sup {
                base = "<msubsup>\(base)\(sub)\(sup)</msubsup>"
            } else if let sub {
                base = "<msub>\(base)\(sub)</msub>"
            } else if let sup {
                base = "<msup>\(base)\(sup)</msup>"
            }
            return base
        }

        mutating func parseAtom() -> String {
            skipSpaces()
            guard idx < chars.count, depth < 64 else {
                invalid = true
                idx = chars.count
                return "<mrow></mrow>"
            }
            depth += 1
            defer { depth -= 1 }
            let ch = chars[idx]

            if ch == "{" {
                idx += 1
                return "<mrow>\(parseSequence(stopAt: "}"))</mrow>"
            }

            if ch == "\\" {
                idx += 1
                var cmd = ""
                while idx < chars.count && chars[idx].isLetter {
                    cmd.append(chars[idx])
                    idx += 1
                }
                if cmd.isEmpty && idx < chars.count {
                    let sym = String(chars[idx])
                    idx += 1
                    if let width = [",": "0.1667em", ":": "0.2222em", ";": "0.2778em", " ": "0.3333em"][sym] {
                        return "<mspace width=\"\(width)\"/>"
                    }
                    return "<mo>\(escape(sym))</mo>"
                }
                switch cmd {
                case "frac":
                    let num = parseAtom()
                    let den = parseAtom()
                    return "<mfrac>\(num)\(den)</mfrac>"
                case "sqrt":
                    skipSpaces()
                    if idx < chars.count && chars[idx] == "[" {
                        idx += 1
                        let root = parseSequence(stopAt: "]")
                        let body = parseAtom()
                        return "<mroot>\(body)<mrow>\(root)</mrow></mroot>"
                    }
                    let body = parseAtom()
                    return "<msqrt>\(body)</msqrt>"
                case "text", "mathrm":
                    let txt = parseRawBraced()
                    return "<mtext>\(escape(txt))</mtext>"
                case "mathbf", "mathbb":
                    let inner = parseAtom()
                    return "<mstyle fontweight=\"bold\">\(inner)</mstyle>"
                case "left", "right":
                    skipSpaces()
                    if idx < chars.count {
                        let delim = chars[idx]
                        idx += 1
                        if delim == "." { return "" }
                        return "<mo>\(escape(String(delim)))</mo>"
                    }
                    return ""
                case "begin":
                    let env = parseRawBraced()
                    guard ["matrix", "bmatrix", "pmatrix", "vmatrix", "array"].contains(env) else {
                        invalid = true
                        return ""
                    }
                    return parseMatrix(env: env)
                default:
                    if let sym = TeXMathMLRenderer.symbols[cmd] {
                        let isFunction = ["lim", "sin", "cos", "tan", "log", "ln", "exp"].contains(cmd)
                        return isFunction ? "<mi>\(sym)</mi>" : "<mo>\(sym)</mo>"
                    }
                    invalid = true
                    return ""
                }
            }

            idx += 1
            if ch.isNumber {
                var num = String(ch)
                while idx < chars.count && (chars[idx].isNumber || chars[idx] == ".") {
                    num.append(chars[idx])
                    idx += 1
                }
                return "<mn>\(num)</mn>"
            }
            if ch.isLetter {
                return "<mi>\(ch)</mi>"
            }
            return "<mo>\(escape(String(ch)))</mo>"
        }

        mutating func parseRawBraced() -> String {
            skipSpaces()
            guard idx < chars.count && chars[idx] == "{" else {
                invalid = true
                return ""
            }
            idx += 1
            var depth = 1
            var out = ""
            while idx < chars.count && depth > 0 {
                let c = chars[idx]
                idx += 1
                if c == "{" { depth += 1; out.append(c) }
                else if c == "}" { depth -= 1; if depth > 0 { out.append(c) } }
                else { out.append(c) }
            }
            if depth != 0 { invalid = true }
            return out
        }

        mutating func parseMatrix(env: String) -> String {
            let remaining = String(chars[idx...])
            guard let end = remaining.range(of: "\\end{\(env)}") else {
                invalid = true
                idx = chars.count
                return ""
            }
            let content = String(remaining[..<end.lowerBound])
            idx += remaining[..<end.upperBound].count
            let rows = content.components(separatedBy: "\\\\").map { row in
                row.components(separatedBy: "&").map { cell in
                    var sub = Scanner(cell)
                    sub.depth = depth
                    let value = sub.parseSequence(stopAt: nil)
                    if sub.invalid || sub.idx != sub.chars.count { invalid = true }
                    return "<mtd><mrow>\(value)</mrow></mtd>"
                }.joined()
            }.map { "<mtr>\($0)</mtr>" }.joined()

            let table = "<mtable>\(rows)</mtable>"
            if env == "bmatrix" {
                return "<mrow><mo>[</mo>\(table)<mo>]</mo></mrow>"
            } else if env == "pmatrix" {
                return "<mrow><mo>(</mo>\(table)<mo>)</mo></mrow>"
            }
            return table
        }

        private func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
    }
}
