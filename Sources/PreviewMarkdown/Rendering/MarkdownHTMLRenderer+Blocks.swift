import Foundation
import PreviewCore

extension MarkdownHTMLRenderer {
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
        var activeFence: (marker: Character, length: Int)?
        for line in lines {
            if Task.isCancelled { return "" }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let marker = trimmed.first
            let fenceLength = marker == "`" || marker == "~" ? trimmed.prefix { $0 == marker }.count : 0
            if let fence = activeFence {
                if marker == fence.marker && fenceLength >= fence.length && trimmed.dropFirst(fenceLength).allSatisfy(\.isWhitespace) {
                    activeFence = nil
                }
            } else if let marker, fenceLength >= 3 && (marker != "`" || !trimmed.dropFirst(fenceLength).contains("`")) {
                activeFence = (marker, fenceLength)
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
                    html.append(renderMath(inner, display: true))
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
                html.append(renderMath(tex, display: true))
                continue
            }

            let fenceMarker = trimmed.first
            let fenceLength = fenceMarker == "`" || fenceMarker == "~" ? trimmed.prefix { $0 == fenceMarker }.count : 0
            if fenceLength >= 3 && (fenceMarker != "`" || !trimmed.dropFirst(fenceLength).contains("`")) {
                let language = trimmed.dropFirst(fenceLength).split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    let ticks = candidate.prefix(while: { $0 == fenceMarker }).count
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
                    if text.isEmpty || text.hasPrefix("```") || text.hasPrefix("~~~") || text.hasPrefix(">") || text.hasPrefix("$$")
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

    func referenceKey(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    func anchorToken(_ value: String) -> String {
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
}
