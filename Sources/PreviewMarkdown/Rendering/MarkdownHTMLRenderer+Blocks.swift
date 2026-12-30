import Foundation
import PreviewCore

extension MarkdownHTMLRenderer {
    public func renderBodyHTML(_ markdown: String) -> String {
        let normalized = MarkdownExcerpt.readable(markdown)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")

        let originalCount = lines.count
        var properties = ""
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let endIdx = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            properties = MarkdownFrontMatter.html(lines[0...endIdx].joined(separator: "\n"), expanded: false)
            lines = Array(lines.dropFirst(endIdx + 1))
        }

        let start = originalCount - lines.count + 1
        var lineNumbers: [Int] = []
        var footnotes: [(String, String)] = []
        var references: [String: String] = [:]
        var filteredLines: [String] = []
        var inlineFootnoteLines: [Int] = []
        var activeFence: (marker: Character, length: Int)?
        for (index, line) in lines.enumerated() {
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
            lineNumbers.append(index + start)
            filteredLines.append(line)
            if activeFence == nil, line.contains("^[") { inlineFootnoteLines.append(filteredLines.count - 1) }
        }
        // `^[Text]` is a footnote written where it belongs. It gets the next free number.
        var number = 1
        for index in inlineFootnoteLines {
            filteredLines[index] = replacingInlineFootnotes(in: filteredLines[index]) { text in
                while footnotes.contains(where: { $0.0 == String(number) }) { number += 1 }
                footnotes.append((String(number), text))
                return "[^\(number)]"
            }
        }

        var headingOccurrences: [String: Int] = [:]
        let detailsCounter = MarkdownHTMLSanitizer.DetailsCounter()
        var result = properties + renderBlocks(filteredLines, lineNumbers: lineNumbers, references: references, depth: 0, headings: &headingOccurrences, detailsCounter: detailsCounter)
        if !footnotes.isEmpty {
            result += "\n<div class=\"footnotes\"><ol>"
            for (id, body) in footnotes {
                let anchor = escapeHTML(anchorToken(id))
                result += "<li id=\"fn-\(anchor)\">\(renderInline(body, references: references, detailsCounter: detailsCounter)) <a href=\"#fnref-\(anchor)\" aria-label=\"Back to reference\">↩</a></li>"
            }
            result += "</ol></div>"
        }
        return result
    }

    private func renderBlocks(
        _ lines: [String],
        lineNumbers: [Int] = [],
        references: [String: String],
        depth: Int,
        headings: inout [String: Int],
        detailsCounter: MarkdownHTMLSanitizer.DetailsCounter = MarkdownHTMLSanitizer.DetailsCounter()
    ) -> String {
        guard depth < 32 else { return "<pre>\(escapeHTML(lines.joined(separator: "\n")))</pre>" }
        var inlineCache: [String: String] = [:]
        func inline(_ text: String) -> String {
            if let cached = inlineCache[text] { return cached }
            let html = renderInline(text, references: references, detailsCounter: detailsCounter)
            if inlineCache.count < 256, text.utf8.count <= 256, !text.contains("<details") {
                inlineCache[text] = html
            }
            return html
        }

        var html: [String] = []
        var i = 0

        while i < lines.count {
            if Task.isCancelled { return "" }
            let first = i
            let output = html.count
            defer {
                if context.mapsSourceLines, lineNumbers.indices.contains(first), output < html.count,
                   html[output].first == "<", let end = html[output].firstIndex(where: { $0 == ">" || $0 == " " }) {
                    html[output].insert(contentsOf: " data-md-line=\"\(lineNumbers[first])\"", at: end)
                }
            }
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Blank line
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Display math block $$...$$
            if trimmed.hasPrefix("$$") {
                if trimmed.count >= 4 && trimmed.hasSuffix("$$") {
                    let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                    html.append(inner.isEmpty ? "<pre>\(escapeHTML(line))</pre>" : renderMath(inner, display: true))
                    i += 1
                    continue
                }
                let mathStart = i
                var closed = false
                var mathLines: [String] = []
                let afterOpen = String(trimmed.dropFirst(2))
                if !afterOpen.isEmpty { mathLines.append(afterOpen) }
                i += 1
                while i < lines.count {
                    let mt = lines[i].trimmingCharacters(in: .whitespaces)
                    if mt.hasSuffix("$$") {
                        closed = true
                        let beforeClose = String(mt.dropLast(2))
                        if !beforeClose.isEmpty { mathLines.append(beforeClose) }
                        i += 1
                        break
                    }
                    mathLines.append(lines[i])
                    i += 1
                }
                let tex = mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if closed && !tex.isEmpty {
                    html.append(renderMath(tex, display: true))
                } else {
                    html.append("<pre>\(escapeHTML(lines[mathStart..<i].joined(separator: "\n")))</pre>")
                }
                continue
            }

            let fenceMarker = trimmed.first
            let fenceLength = fenceMarker == "`" || fenceMarker == "~" ? trimmed.prefix { $0 == fenceMarker }.count : 0
            if fenceLength >= 3 && (fenceMarker != "`" || !trimmed.dropFirst(fenceLength).contains("`")) {
                let language = trimmed.dropFirst(fenceLength).split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                var codeLines: [String] = []
                var closed = false
                i += 1
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    let ticks = candidate.prefix(while: { $0 == fenceMarker }).count
                    if ticks >= fenceLength && candidate.dropFirst(ticks).allSatisfy(\.isWhitespace) {
                        closed = true
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                guard closed, codeLines.count <= 2000, codeLines.contains(where: { !$0.allSatisfy(\.isWhitespace) }) else {
                    let source = escapeHTML(lines[first..<i].joined(separator: "\n"))
                    let label = codeLines.count > 2000 ? "<small>Too large to render</small>" : ""
                    html.append("\(label)<pre>\(source)</pre>")
                    continue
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

            if context.renderHTML, trimmed.hasPrefix("<"),
               let renderedHTML = tryRenderHTMLBlock(
                   lines: lines,
                   index: &i,
                   references: references,
                   depth: depth,
                   headings: &headings,
                   detailsCounter: detailsCounter
               ) {
                if !renderedHTML.isEmpty {
                    html.append(renderedHTML)
                }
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
                    let suffix = first[first.index(after: closeBracket)...]
                    let foldable = suffix.first == "-" || suffix.first == "+"
                    let customTitle = String(suffix.dropFirst(foldable ? 1 : 0)).trimmingCharacters(in: .whitespaces)
                    let title = customTitle.isEmpty ? kind.capitalized : customTitle
                    let body = renderBlocks(Array(quoteLines.dropFirst()), references: references, depth: depth + 1, headings: &headings, detailsCounter: detailsCounter)
                    let callout = MarkdownCallout(kind: kind)
                    let css = "callout callout-\(escapeHTML(kind)) tone-\(callout)"
                    let heading = callout.icon + "<span>\(renderInline(title, references: references, detailsCounter: detailsCounter))</span>"
                    let content = "<div class=\"callout-body\">\(body)</div>"
                    if foldable {
                        let open = suffix.first == "+" ? " open" : ""
                        html.append("<details class=\"\(css)\"\(open)><summary class=\"callout-title\">\(heading)\(MarkdownCallout.foldIcon)</summary>\(content)</details>")
                        continue
                    }
                    html.append("<div class=\"\(css)\"><div class=\"callout-title\">\(heading)</div>\(content)</div>")
                } else {
                    html.append("<blockquote>\(renderBlocks(quoteLines, references: references, depth: depth + 1, headings: &headings, detailsCounter: detailsCounter))</blockquote>")
                }
                continue
            }

            if let marker = listMarker(line) {
                html.append(renderList(lines, index: &i, marker: marker, references: references, depth: 0, detailsCounter: detailsCounter))
                continue
            }

            if let embed = noteEmbedHTML(trimmed) {
                html.append(embed)
                i += 1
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
                        || parseHeading(text) != nil || isHorizontalRule(text) || noteEmbedHTML(text) != nil || listMarker(source) != nil
                        || (context.renderHTML && startsHTMLBlock(text)) {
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
            let displayed = paragraph.enumerated().map { index, fragment in
                guard index > 0, !paragraph[index - 1].hasSuffix("<br>\n") else { return fragment }
                return (context.style.strictBreaks ? " " : "<br>\n") + fragment
            }.joined()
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
        _ lines: [String],
        index: inout Int,
        marker: ListMarker,
        references: [String: String],
        depth: Int,
        detailsCounter: MarkdownHTMLSanitizer.DetailsCounter
    ) -> String {
        let start = marker.number.flatMap { $0 == 1 ? nil : " start=\"\($0)\"" } ?? ""
        var result = ["<\(marker.tag)\(start)>"]
        while index < lines.count, let item = listMarker(lines[index]),
              item.indentation == marker.indentation, item.tag == marker.tag {
            let text = item.content
            if let box = ["[ ] ", "[] ", "[x] ", "[X] "].first(where: text.hasPrefix) {
                let checked = box.lowercased() == "[x] " ? " checked" : ""
                result.append("<li class=\"task-item\"><input type=\"checkbox\"\(checked) disabled>\(renderInline(String(text.dropFirst(box.count)), references: references, detailsCounter: detailsCounter))")
            } else {
                result.append("<li>\(renderInline(text, references: references, detailsCounter: detailsCounter))")
            }
            index += 1
            while index < lines.count, let child = listMarker(lines[index]), child.indentation > item.indentation {
                if depth < 32 {
                    result.append(renderList(lines, index: &index, marker: child, references: references, depth: depth + 1, detailsCounter: detailsCounter))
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

    private static let inlineFootnote = try! NSRegularExpression(
        pattern: #"(`+)[^`]*\1|\$[^$\n]+\$|\^\[((?:[^\[\]]|\[[^\[\]]*\](?:\([^()\s]*\))?|\[\[[^\[\]]*\]\])+)\]"#
    )

    private func replacingInlineFootnotes(in line: String, with reference: (String) -> String) -> String {
        let source = line as NSString
        var result = "", end = 0
        for match in Self.inlineFootnote.matches(in: line, range: NSRange(location: 0, length: source.length))
        where match.range(at: 2).location != NSNotFound {
            result += source.substring(with: NSRange(location: end, length: match.range.location - end))
            result += reference(source.substring(with: match.range(at: 2)))
            end = match.range.upperBound
        }
        return result + source.substring(from: end)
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
        MarkdownParsedTable.splitRow(line)
    }

    // MARK: - Block HTML & Blank-Line Markdown Support

    private func startsHTMLBlock(_ trimmedLine: String) -> Bool {
        guard trimmedLine.hasPrefix("<") else { return false }
        if trimmedLine.hasPrefix("<!--") { return true }
        guard let first = MarkdownHTMLSanitizer.tokenize(trimmedLine).first else { return false }
        switch first {
        case let .startTag(name, _, _, _):
            return MarkdownHTMLSanitizer.blockHTMLTags.contains(name)
                || MarkdownHTMLSanitizer.forbiddenContainerTags.contains(name)
                || MarkdownHTMLSanitizer.forbiddenVoidTags.contains(name)
        case let .endTag(name, _):
            return MarkdownHTMLSanitizer.blockHTMLTags.contains(name)
                || MarkdownHTMLSanitizer.forbiddenContainerTags.contains(name)
        case .text, .comment:
            return false
        }
    }

    private func tryRenderHTMLBlock(
        lines: [String],
        index: inout Int,
        references: [String: String],
        depth: Int,
        headings: inout [String: Int],
        detailsCounter: MarkdownHTMLSanitizer.DetailsCounter
    ) -> String? {
        let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("<") else { return nil }

        // HTML comments (hidden, single-line or multi-line)
        if trimmed.hasPrefix("<!--") {
            while index < lines.count {
                let candidate = lines[index]
                index += 1
                if let endRange = candidate.range(of: "-->") {
                    let trailing = String(candidate[endRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if !trailing.isEmpty {
                        return MarkdownHTMLSanitizer.sanitizeFragment(
                            trailing,
                            context: context,
                            detailsCounter: detailsCounter
                        )
                    }
                    return ""
                }
            }
            return ""
        }

        let firstLineTokens = MarkdownHTMLSanitizer.tokenize(trimmed)
        guard let firstToken = firstLineTokens.first else { return nil }

        switch firstToken {
        case .comment:
            index += 1
            return ""
        case .text:
            return nil
        case let .endTag(name, _):
            if MarkdownHTMLSanitizer.blockHTMLTags.contains(name)
                || MarkdownHTMLSanitizer.forbiddenContainerTags.contains(name)
                || MarkdownHTMLSanitizer.forbiddenVoidTags.contains(name) {
                index += 1
                return ""
            }
            return nil

        case let .startTag(tagName, openRaw, _, selfClosing):
            if MarkdownHTMLSanitizer.forbiddenVoidTags.contains(tagName) {
                index += 1
                return ""
            }
            if MarkdownHTMLSanitizer.forbiddenContainerTags.contains(tagName) {
                if !selfClosing, !lineClosesTag(firstLineTokens, tagName: tagName) {
                    if let endLine = findClosingBlockLine(for: tagName, startingAt: index, in: lines) {
                        index = endLine + 1
                    } else {
                        index += 1
                    }
                } else {
                    index += 1
                }
                return ""
            }
            guard MarkdownHTMLSanitizer.blockHTMLTags.contains(tagName) else {
                return nil
            }

            if tagName == "img" {
                let hasTrailingText = firstLineTokens.dropFirst().contains { token in
                    if case .text(let t) = token {
                        return !t.trimmingCharacters(in: .whitespaces).isEmpty
                    }
                    return true
                }
                if hasTrailingText { return nil }
                index += 1
                return MarkdownHTMLSanitizer.sanitizeFragment(trimmed, context: context, detailsCounter: detailsCounter)
            }

            if MarkdownHTMLSanitizer.voidTags.contains(tagName) || selfClosing {
                index += 1
                return MarkdownHTMLSanitizer.sanitizeFragment(trimmed, context: context, detailsCounter: detailsCounter)
            }

            if lineClosesTag(firstLineTokens, tagName: tagName) {
                index += 1
                return MarkdownHTMLSanitizer.sanitizeFragment(trimmed, context: context, detailsCounter: detailsCounter)
            }

            let matchedEndLine = findClosingBlockLine(for: tagName, startingAt: index, in: lines)

            if MarkdownHTMLSanitizer.blockContainerTags.contains(tagName) {
                let openEndOffset = openRaw.count
                let afterOpenOnFirstLine = String(trimmed.dropFirst(openEndOffset))
                var innerLines: [String] = []
                if !afterOpenOnFirstLine.trimmingCharacters(in: .whitespaces).isEmpty {
                    innerLines.append(afterOpenOnFirstLine)
                }

                var trailingAfterClose = ""
                if let endLine = matchedEndLine {
                    if endLine > index + 1 {
                        innerLines.append(contentsOf: lines[(index + 1)..<endLine])
                    }
                    let closingLine = lines[endLine]
                    if let split = splitAtFinalClosingTag(closingLine, tagName: tagName) {
                        if !split.before.trimmingCharacters(in: .whitespaces).isEmpty {
                            innerLines.append(split.before)
                        }
                        trailingAfterClose = split.after.trimmingCharacters(in: .whitespaces)
                    }
                    index = endLine + 1
                } else {
                    // Unclosed container: auto-close at end of block (next blank line / heading / fence / HR)
                    index += 1
                    while index < lines.count {
                        let candidate = lines[index]
                        let ct = candidate.trimmingCharacters(in: .whitespaces)
                        if ct.isEmpty || ct.hasPrefix("```") || ct.hasPrefix("~~~")
                            || parseHeading(ct) != nil || isHorizontalRule(ct) {
                            break
                        }
                        innerLines.append(candidate)
                        index += 1
                    }
                }

                var output = renderContainerHTMLBlock(
                    openTagRaw: openRaw,
                    tagName: tagName,
                    innerLines: innerLines,
                    references: references,
                    depth: depth,
                    headings: &headings,
                    detailsCounter: detailsCounter
                )
                if !trailingAfterClose.isEmpty {
                    output += MarkdownHTMLSanitizer.sanitizeFragment(
                        trailingAfterClose,
                        context: context,
                        detailsCounter: detailsCounter
                    )
                }
                return output
            }

            // Non-container multi-line HTML block (table, ul, ol, dl, pre, p, h1..h6, picture, video, audio)
            var collected: [String] = [lines[index]]
            if let endLine = matchedEndLine {
                if endLine > index {
                    collected.append(contentsOf: lines[(index + 1)...endLine])
                }
                index = endLine + 1
            } else {
                index += 1
                while index < lines.count {
                    let candidate = lines[index]
                    let ct = candidate.trimmingCharacters(in: .whitespaces)
                    if ct.isEmpty || ct.hasPrefix("```") || ct.hasPrefix("~~~") {
                        break
                    }
                    collected.append(candidate)
                    index += 1
                }
            }
            return MarkdownHTMLSanitizer.sanitizeFragment(
                collected.joined(separator: "\n"),
                context: context,
                detailsCounter: detailsCounter
            )
        }
    }

    private func lineClosesTag(_ tokens: [MarkdownHTMLSanitizer.HTMLToken], tagName: String) -> Bool {
        var nesting = 0
        for token in tokens {
            switch token {
            case let .startTag(name, _, _, selfClosing) where name == tagName && !selfClosing:
                nesting += 1
            case let .endTag(name, _) where name == tagName:
                nesting -= 1
                if nesting <= 0 { return true }
            default:
                break
            }
        }
        return false
    }

    private func findClosingBlockLine(for tagName: String, startingAt startIndex: Int, in lines: [String]) -> Int? {
        var nesting = 0
        var activeFence: (marker: Character, length: Int)?
        for idx in startIndex..<lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            let marker = trimmed.first
            let fenceLength = (marker == "`" || marker == "~") ? trimmed.prefix { $0 == marker }.count : 0
            if let fence = activeFence {
                if marker == fence.marker && fenceLength >= fence.length && trimmed.dropFirst(fenceLength).allSatisfy(\.isWhitespace) {
                    activeFence = nil
                }
                continue
            } else if idx > startIndex, let marker, fenceLength >= 3 && (marker != "`" || !trimmed.dropFirst(fenceLength).contains("`")) {
                activeFence = (marker, fenceLength)
                continue
            }

            for token in MarkdownHTMLSanitizer.tokenize(lines[idx]) {
                switch token {
                case let .startTag(name, _, _, selfClosing) where name == tagName && !selfClosing:
                    nesting += 1
                case let .endTag(name, _) where name == tagName:
                    nesting -= 1
                    if nesting <= 0 {
                        return idx
                    }
                default:
                    break
                }
            }
        }
        return nil
    }

    private func splitAtFinalClosingTag(_ line: String, tagName: String) -> (before: String, after: String)? {
        let lowerLine = line.lowercased()
        let needle = "</\(tagName)"
        guard let range = lowerLine.range(of: needle, options: .backwards) else { return nil }
        var closeEnd = range.upperBound
        while closeEnd < line.endIndex && line[closeEnd].isWhitespace {
            closeEnd = line.index(after: closeEnd)
        }
        guard closeEnd < line.endIndex && line[closeEnd] == ">" else { return nil }
        let afterOpen = line.index(after: closeEnd)
        return (String(line[..<range.lowerBound]), String(line[afterOpen...]))
    }

    private func renderContainerHTMLBlock(
        openTagRaw: String,
        tagName: String,
        innerLines: [String],
        references: [String: String],
        depth: Int,
        headings: inout [String: Int],
        detailsCounter: MarkdownHTMLSanitizer.DetailsCounter
    ) -> String {
        guard let pair = MarkdownHTMLSanitizer.sanitizeOpeningContainerTag(
            openTagRaw,
            context: context,
            detailsCounter: detailsCounter
        ) else {
            return ""
        }

        var parts: [String] = [pair.openHTML]
        var remainingLines = innerLines
        var sawBlankBeforeRest = false

        if tagName == "details" {
            while let first = remainingLines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
                remainingLines.removeFirst()
                sawBlankBeforeRest = true
            }
            if let first = remainingLines.first,
               first.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("<summary") {
                var summaryLines: [String] = []
                if let closeIdx = findClosingBlockLine(for: "summary", startingAt: 0, in: remainingLines) {
                    let closeLine = remainingLines[closeIdx]
                    if closeIdx == 0, let split = splitAtFinalClosingTag(closeLine, tagName: "summary") {
                        summaryLines.append(split.before + "</summary>")
                        remainingLines.removeFirst()
                        if !split.after.trimmingCharacters(in: .whitespaces).isEmpty {
                            remainingLines.insert(split.after, at: 0)
                        }
                    } else {
                        summaryLines = Array(remainingLines[0...closeIdx])
                        remainingLines.removeFirst(closeIdx + 1)
                    }
                } else {
                    summaryLines.append(remainingLines.removeFirst())
                }
                parts.append(MarkdownHTMLSanitizer.sanitizeFragment(
                    summaryLines.joined(separator: "\n"),
                    context: context,
                    detailsCounter: detailsCounter
                ))
            }
        }

        // Partition remaining inner lines by blank lines to enforce the CommonMark blank-line rule.
        var chunks: [(lines: [String], precededByBlank: Bool)] = []
        var currentChunk: [String] = []
        var pendingBlank = sawBlankBeforeRest
        for line in remainingLines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !currentChunk.isEmpty {
                    chunks.append((currentChunk, pendingBlank))
                    currentChunk = []
                }
                pendingBlank = true
            } else {
                currentChunk.append(line)
            }
        }
        if !currentChunk.isEmpty {
            chunks.append((currentChunk, pendingBlank))
        }

        for chunk in chunks {
            let trimmedFirst = chunk.lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
            if chunk.precededByBlank {
                let normalizedChunk = chunk.lines.map { line -> String in
                    let lt = line.trimmingCharacters(in: .whitespaces)
                    if lt.hasPrefix("<") { return lt }
                    return line
                }
                let rendered = renderBlocks(
                    normalizedChunk,
                    references: references,
                    depth: depth + 1,
                    headings: &headings,
                    detailsCounter: detailsCounter
                )
                if !rendered.isEmpty { parts.append(rendered) }
            } else if trimmedFirst.hasPrefix("<") {
                let trimmedChunk = chunk.lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
                let sanitized = MarkdownHTMLSanitizer.sanitizeFragment(
                    trimmedChunk,
                    context: context,
                    detailsCounter: detailsCounter
                )
                if !sanitized.isEmpty { parts.append(sanitized) }
            } else {
                let sanitized = MarkdownHTMLSanitizer.sanitizeFragment(
                    chunk.lines.joined(separator: "\n"),
                    context: context,
                    detailsCounter: detailsCounter
                )
                if !sanitized.isEmpty { parts.append(sanitized) }
            }
        }

        parts.append(pair.closeHTML)
        return parts.joined(separator: "\n")
    }
}
