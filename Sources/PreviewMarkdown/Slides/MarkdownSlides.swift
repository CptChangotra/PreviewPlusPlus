import Foundation
import PreviewCore

/// A note as slides. `---` between blank lines starts the next one, as in Obsidian.
/// A note without any gets a slide for each heading of its top two levels.
public enum MarkdownSlides {
    public static func split(_ markdown: String) -> [String] {
        var lines = MarkdownExcerpt.readable(markdown)
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines.removeFirst(end + 1)
        }

        var rules: [[String]] = [[]], headings: [[String]] = [[]]
        var definitions: [(key: String, line: String)] = []
        // The footnote whose indented lines may still follow, and the blank lines since.
        var openFootnote: Int?, blanks = 0
        let titles = Set(WorkspaceLinkParser.parse(markdown: lines.joined(separator: "\n"), outlineOnly: true).headings
            .filter { $0.level <= 2 }.map { $0.lineNumber - 1 })
        var fence: (mark: Character, length: Int)?, isMath = false
        for (number, line) in lines.enumerated() {
            let text = line.trimmingCharacters(in: .whitespaces)
            let isIndented = line.hasPrefix("    ") || line.hasPrefix("\t")
            if let footnote = openFootnote, fence == nil, !isMath {
                if text.isEmpty {
                    blanks += 1
                } else if isIndented {
                    definitions[footnote].line += String(repeating: "\n", count: blanks + 1) + line
                    blanks = 0
                    continue
                } else {
                    openFootnote = nil
                }
            }
            let mark = text.first
            let length = mark == "`" || mark == "~" ? text.prefix { $0 == mark }.count : 0
            var isText = false
            if let open = fence {
                if mark == open.mark, length >= open.length, text.allSatisfy({ $0 == mark }) { fence = nil }
            } else if let mark, length >= 3, mark == "~" || !text.dropFirst(length).contains("`") {
                // A line such as ```` ```x``` ```` is code within the text, not the start of a block.
                fence = (mark, length)
            } else if text.hasPrefix("$$") {
                if text.count == 2 || !text.dropFirst(2).contains("$$") { isMath.toggle() }
            } else if isMath {
                if text.hasSuffix("$$") { isMath = false }
            } else {
                isText = !isIndented
            }

            if isText {
                // Without a blank line above, `---` makes a heading of that line.
                let isAlone = rules[rules.count - 1].last?.allSatisfy(\.isWhitespace) ?? true
                if isAlone, text.count >= 3, text.allSatisfy({ $0 == "-" }) {
                    rules.append([])
                    continue
                }
                // Footnotes and link addresses are often at the end of the note, away from the slide that uses them.
                if text.hasPrefix("["), let end = text.range(of: "]:"), text.distance(from: text.startIndex, to: end.lowerBound) > 1 {
                    definitions.append((String(text[..<end.lowerBound]) + "]", line))
                    (openFootnote, blanks) = (text.hasPrefix("[^") ? definitions.count - 1 : nil, 0)
                    continue
                }
                if titles.contains(number) { headings.append([]) }
            }
            rules[rules.count - 1].append(line)
            headings[headings.count - 1].append(line)
        }

        let parts = rules.count > 1 ? rules : headings
        let slides = parts.map { $0.joined(separator: "\n").trimmingCharacters(in: .newlines) }
            .filter { !$0.allSatisfy(\.isWhitespace) }
        return slides.map { slide in
            let used = definitions.filter { slide.range(of: $0.key, options: .caseInsensitive) != nil }.map(\.line)
            return used.isEmpty ? slide : slide + "\n\n" + used.joined(separator: "\n")
        }
    }
}

extension MarkdownHTMLRenderer {
    /// Every slide on one page, each as tall as the screen, so math and diagrams are drawn once and turning a slide is instant.
    func renderSlides(_ slides: [String], title: String) -> String {
        let body = slides.enumerated().map { index, slide in
            // Ids repeat from slide to slide and nothing links to them here.
            let html = renderBodyHTML(slide).replacingOccurrences(of: #" id="[^"]*""#, with: "", options: .regularExpression)
            return "<section class=\"slide\" aria-label=\"Slide \(index + 1) of \(slides.count)\"><div>\(html)</div></section>"
        }.joined(separator: "\n")
        let css = """
        <style>
        /* Only the page itself: a body that hides its overflow too would become what scrolls. */
        html { overflow: hidden; }
        body { overflow: visible; }
        body[data-content-width] { padding: 0; font-size: min(2.5vw, 4.2vh); }
        body[data-content-width] main { max-width: none; }
        .slide { height: 100vh; padding: 6vh 9vw; display: flex; align-items: safe center; overflow-x: hidden; overflow-y: auto; }
        .slide > div { width: 100%; min-width: 0; }
        .slide > div > :first-child { margin-top: 0; }
        .slide > div > :last-child { margin-bottom: 0; }
        .slide h1 { font-size: 2.1em; }
        .slide img { max-height: 66vh; width: auto; object-fit: contain; cursor: default; }
        .slide .mermaid svg { max-height: 60vh; }
        .slide [data-preview-pdf-embed] { height: 72vh !important; }
        </style>
        </head>
        """
        return renderDocument(bodyHTML: body, title: title).replacingOccurrences(of: "</head>", with: css)
    }
}
