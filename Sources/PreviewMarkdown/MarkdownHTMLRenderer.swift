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

        // Collect footnote definitions [^id]: text
        var footnotes: [(String, String)] = []
        var filteredLines: [String] = []
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[^"),
               let colonRange = t.range(of: "]: ") {
                let id = String(t[t.index(t.startIndex, offsetBy: 2)..<colonRange.lowerBound])
                let body = String(t[colonRange.upperBound...])
                footnotes.append((id, body))
            } else {
                filteredLines.append(line)
            }
        }
        lines = filteredLines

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

            // Blockquote & Obsidian Callouts (> [!note] Title)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    let stripped = qt.dropFirst().trimmingCharacters(in: .whitespaces)
                    quoteLines.append(stripped)
                    i += 1
                }
                if let first = quoteLines.first,
                   first.hasPrefix("[!"),
                   let closeBracket = first.firstIndex(of: "]") {
                    let kind = String(first[first.index(first.startIndex, offsetBy: 2)..<closeBracket]).lowercased()
                    let customTitle = String(first[first.index(after: closeBracket)...]).trimmingCharacters(in: .whitespaces)
                    let title = customTitle.isEmpty ? kind.capitalized : customTitle
                    let bodyContent = Array(quoteLines.dropFirst()).joined(separator: "\n")
                    html.append("""
                    <div class="callout callout-\(escapeHTML(kind))">
                        <div class="callout-title">\(escapeHTML(title))</div>
                        <div class="callout-body">\(renderBodyHTML(bodyContent))</div>
                    </div>
                    """)
                } else {
                    html.append("<blockquote>\(renderBodyHTML(quoteLines.joined(separator: "\n")))</blockquote>")
                }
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

        if !footnotes.isEmpty {
            var fnHTML = "<div class=\"footnotes\"><ol>"
            for (id, body) in footnotes {
                fnHTML += "<li id=\"fn-\(escapeHTML(id))\">\(renderInline(body))</li>"
            }
            fnHTML += "</ol></div>"
            html.append(fnHTML)
        }

        return html.joined(separator: "\n")
    }

    // MARK: - Inline & Block Helpers

    public func renderInline(_ text: String) -> String {
        var result = escapeHTML(text)

        // Inline code first using placeholder tokens so inner symbols aren't formatted
        var protectedSpans: [String] = []
        result = replacingRegex(#"`([^`]+)`"#, in: result) { groups in
            let idx = protectedSpans.count
            protectedSpans.append("<code>\(groups[1])</code>")
            return "\u{0007}SPAN\(idx)\u{0007}"
        }

        // Inline math $...$
        result = replacingRegex(#"\$([^\s\$][^$\n]*?[^\s\$]|[^\s\$])\$"#, in: result) { groups in
            let idx = protectedSpans.count
            let rendered = TeXMathMLRenderer.render(groups[1], display: false)
            protectedSpans.append("<span class=\"math-inline\">\(rendered)</span>")
            return "\u{0007}SPAN\(idx)\u{0007}"
        }

        // Images ![alt](url)
        result = replacingRegex(#"!\[([^\]]*)\]\(([^\)]+)\)"#, in: result) { groups in
            "<img src=\"\(groups[2])\" alt=\"\(groups[1])\">"
        }

        // Links [label](url)
        result = replacingRegex(#"\[([^\]]+)\]\(([^\)]+)\)"#, in: result) { groups in
            "<a href=\"\(groups[2])\">\(groups[1])</a>"
        }

        // Footnote references [^1]
        result = replacingRegex(#"\[\^([^\]]+)\]"#, in: result) { groups in
            "<sup><a href=\"#fn-\(groups[1])\">[\(groups[1])]</a></sup>"
        }

        // Wikilinks [[Note|Alias]] or [[Note]]
        result = replacingRegex(#"\[\[([^\]]+)\]\]"#, in: result) { groups in
            let parts = groups[1].components(separatedBy: "|")
            let label = parts.count > 1 ? parts[1] : parts[0]
            return "<span class=\"wikilink\">\(label)</span>"
        }

        // Highlight ==text==
        result = replacingRegex(#"==([^=]+)=="#, in: result) { groups in
            "<mark>\(groups[1])</mark>"
        }

        // Obsidian tags #tag
        result = replacingRegex(#"(?<!\S)#([A-Za-z][A-Za-z0-9_/-]*)"#, in: result) { groups in
            "<span class=\"tag\">#\(groups[1])</span>"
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

        for (idx, span) in protectedSpans.enumerated() {
            result = result.replacingOccurrences(of: "\u{0007}SPAN\(idx)\u{0007}", with: span)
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
        var scanner = Scanner(tex)
        let inner = scanner.parseSequence(stopAt: nil)
        let dispAttr = display ? " display=\"block\"" : ""
        return "<math xmlns=\"http://www.w3.org/1998/Math/MathML\"\(dispAttr)><mrow>\(inner)</mrow></math>"
    }

    private struct Scanner {
        let chars: [Character]
        var idx: Int = 0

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
                    break
                }
                if ch == "}" { break }
                out += parseAtomWithScripts()
            }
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
            guard idx < chars.count else { return "<mrow></mrow>" }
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
                    return parseMatrix(env: env)
                default:
                    if let sym = TeXMathMLRenderer.symbols[cmd] {
                        let isFunction = ["lim", "sin", "cos", "tan", "log", "ln", "exp"].contains(cmd)
                        return isFunction ? "<mi>\(sym)</mi>" : "<mo>\(sym)</mo>"
                    }
                    return "<mi>\(escape(cmd))</mi>"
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
            guard idx < chars.count && chars[idx] == "{" else { return "" }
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
            return out
        }

        mutating func parseMatrix(env: String) -> String {
            let endToken = "\\end{\(env)}"
            var content = ""
            while idx < chars.count {
                let remaining = String(chars[idx...])
                if remaining.hasPrefix(endToken) {
                    idx += endToken.count
                    break
                }
                content.append(chars[idx])
                idx += 1
            }
            let rows = content.components(separatedBy: "\\\\").map { row in
                row.components(separatedBy: "&").map { cell in
                    var sub = Scanner(cell)
                    return "<mtd><mrow>\(sub.parseSequence(stopAt: nil))</mrow></mtd>"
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
