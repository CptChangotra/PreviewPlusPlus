import AppKit

extension MarkdownEditorView.Coordinator {
    typealias Element = MarkdownLiveRenderer.Element
    struct Placement {
        let key: Element
        let range: NSRange
        let target: Int
        var embed: MarkdownFileEmbed?
    }

    func prepareLiveElements(_ view: NSTextView, tokens: [MarkdownToken], dark: Bool) {
        placements.removeAll(keepingCapacity: true)
        disclosures.removeAll(keepingCapacity: true)
        guard parent.highlightMode == .livePreview, let storage = view.textStorage, storage.length > 0 else { return }
        let ns = storage.string as NSString
        let width = Int(max(100, view.textContainer?.size.width ?? 0))
        let html = parent.renderHTML && storage.string.contains("<") ? MarkdownStructure.parse(storage.string).htmlElements : []
        disclosures = html.filter { $0.isOpen != nil }.map(\.range)
        var blocks = parsedTables.map(\.range).filter { table in !disclosures.contains { NSLocationInRange(table.location, $0) } }
        func add(_ range: NSRange, _ kind: Element.Kind, target: Int, fold: Bool? = nil, note: (MarkdownFileEmbed, EmbeddedNote)? = nil) {
            guard range.length > 0, range.upperBound <= ns.length else { return }
            if kind != .math { blocks.append(range) }
            let source = ns.substring(with: range)
            let isMath = kind == .math || kind == .display
            // An answer inside a quote, a callout or a `<div>` opens with a click on that.
            let holdsAnswer = (kind == .html || kind == .callout) && fold == nil
                && source.range(of: #"<details[\s>]|\n[ \t>]*\[![^\[\]\n]+\]-"#, options: [.regularExpression, .caseInsensitive]) != nil
            let fold = holdsAnswer ? false : fold
            if isMath && source.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "$"))).isEmpty { return }
            let key = Element(source: source, kind: kind, width: isMath ? 0 : width,
                              size: kind == .math ? textSize(at: range.location, in: ns) : parent.style.size, dark: dark, expanded: fold.map { folds[range.location] ?? $0 }, note: note?.1)
            let touched = view.isEditable && view.selectedRanges.contains {
                $0.rangeValue.location <= range.upperBound && $0.rangeValue.upperBound >= range.location
            }
            let oversized = isMath && source.count > 5000
            let invalid = kind == .properties && MarkdownFrontMatter.rows(source) == nil
            let result = liveRenderer.value(for: key)
            // What is drawn as a whole shows its own pictures.
            if kind == .callout && !touched { disclosures.append(range) }
            if !touched && !invalid && !oversized {
                placements.append(Placement(key: key, range: range, target: target, embed: note?.0))
                if case .image(let image) = result {
                    apply(image, to: range, key: key, storage: storage, width: CGFloat(width))
                    return
                }
            }
            if kind == .callout {
                // Plain quoted text while editing; also the placeholder until the box has rendered.
                if touched { revealQuoteMarkers(in: range, storage: storage) }
                return
            }
            // The source of an embedded note reads as the link it is.
            if kind == .embed { return }
            styleSource(range, in: storage, inline: key.inline)
            var error: String?
            if invalid { error = "Invalid or unsupported properties" }
            if oversized { error = "Too large to render" }
            if case .invalid(let message) = result { error = message }
            if let error {
                storage.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                       .underlineColor: NSColor.systemRed, .toolTip: error], range: range)
            }
        }
        if let yaml = MarkdownFrontMatter.range(in: storage.string) {
            let length = ns.substring(with: yaml).trimmingCharacters(in: .newlines).utf16.count
            add(NSRange(location: 0, length: length), .properties, target: min(4, length), fold: false)
        }
        for element in html where !blocks.contains(where: { NSIntersectionRange($0, element.range).length > 0 }) {
            if element.isOpen == nil, MarkdownStructure.isInvisible(ns.substring(with: element.range)) {
                // While reading, it takes no space. While writing, it reads as the source it is.
                if view.isEditable { styleSource(element.range, in: storage, inline: false) } else { hide([element.range], in: storage) }
                blocks.append(element.range)
                continue
            }
            add(element.range, .html, target: element.range.location, fold: element.isOpen)
        }
        // A quote with a list, a heading or another quote in it is drawn as a whole, like a callout.
        let rich = storage.string.contains(">") ? Set(MarkdownStructure.parse(storage.string).richQuotes) : []
        for token in tokens where (token.kind == .callout || token.kind == .blockquote && rich.contains(token.range.location)) && !blocks.contains(where: { NSLocationInRange(token.range.location, $0) }) {
            var end = ns.lineRange(for: token.range).upperBound
            let target = end
            while end < ns.length {
                var mark = end
                while mark < ns.length, [9, 32].contains(ns.character(at: mark)) { mark += 1 }
                guard mark < ns.length, ns.character(at: mark) == 62 else { break }
                end = ns.lineRange(for: NSRange(location: end, length: 0)).upperBound
            }
            while end > token.range.location && [10, 13].contains(ns.character(at: end - 1)) { end -= 1 }
            let suffix = token.kind != .callout ? nil : ns.substring(with: token.range).split(separator: "]", maxSplits: 1).dropFirst().first?.first
            add(NSRange(location: token.range.location, length: end - token.range.location), .callout,
                target: target < end ? min(target + 2, end) : token.range.location,
                fold: suffix == "-" ? false : suffix == "+" ? true : nil)
        }
        for token in tokens where token.kind == .fencedCodeBlock && !blocks.contains(where: { NSIntersectionRange($0, token.range).length > 0 }) {
            var source = ns.substring(with: token.range)
            while source.last?.isNewline == true { source.removeLast() }
            let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard lines.count > 2, let opening = lines.first, let mark = opening.first, mark == "`" || mark == "~",
                  opening.drop(while: { $0 == mark }).split(whereSeparator: \.isWhitespace).first?.lowercased() == "mermaid",
                  lines.last?.hasPrefix(String(opening.prefix { $0 == mark })) == true else { continue }
            add(NSRange(location: token.range.location, length: source.utf16.count), .diagram,
                target: token.range.location + (source as NSString).lineRange(for: NSRange(location: 0, length: 0)).length)
        }
        if parent.isInsideWorkspace, let resolve = parent.resolveLinkMeta {
            for embed in fileEmbeds where embed.kind == .note && !blocks.contains(where: { NSIntersectionRange($0, embed.range).length > 0 }) {
                // Inside a sentence it stays a link.
                guard ns.substring(with: ns.lineRange(for: embed.range)).trimmingCharacters(in: .whitespacesAndNewlines) == embed.source,
                      var note = EmbeddedNote.load(embed.target, isWikilink: embed.isWikilink, resolve: resolve) else { continue }
                note = note.shortened(to: 20_000)
                add(embed.range, .embed, target: embed.range.location + min(3, embed.range.length), note: (embed, note))
            }
        }
        for token in tokens where token.kind == .math && !blocks.contains(where: { NSIntersectionRange($0, token.range).length > 0 }) {
            let display = ns.substring(with: token.range).hasPrefix("$$")
            let start = token.range.location + (display ? 2 : 1)
            add(token.range, display ? .display : .math, target: start < ns.length && ns.character(at: start) == 10 ? start + 1 : start)
        }
    }

    /// While reading, any number of blank lines is one small gap, as in rendered Markdown.
    /// Pasted text often has several between all its paragraphs. The note itself does not change.
    func compactBlankLines(in storage: NSTextStorage) {
        let ns = storage.string as NSString
        let gap = NSMutableParagraphStyle()
        gap.minimumLineHeight = (parent.style.size * 0.75).rounded()
        gap.maximumLineHeight = gap.minimumLineHeight
        let collapsed = NSMutableParagraphStyle()
        collapsed.maximumLineHeight = 0.01
        let gapFont = NSFont.systemFont(ofSize: parent.style.size * 0.5), smallest = NSFont.systemFont(ofSize: 0.01)
        func isList(_ line: NSRange) -> Bool { line.length > 0 && MarkdownList(ns.substring(with: line)) != nil }

        var location = 0, previous: NSRange?, blanks: [NSRange] = []
        while location < ns.length {
            let line = ns.lineRange(for: NSRange(location: location, length: 0))
            location = line.upperBound
            // Code, rendered blocks and tables keep every line they have.
            let isBlank = ns.substring(with: line).allSatisfy(\.isWhitespace)
                && storage.attribute(.markdownCodeBlock, at: line.location, effectiveRange: nil) == nil
                && storage.attribute(.markdownHidden, at: line.location, effectiveRange: nil) == nil
                && storage.attribute(.foregroundColor, at: line.location, effectiveRange: nil) as? NSColor != .clear
            if isBlank { blanks.append(line); continue }
            if !blanks.isEmpty {
                // Items of one list stay together, and nothing precedes the first line.
                let together = previous.map { isList($0) && isList(line) } ?? true
                for (index, blank) in blanks.enumerated() {
                    let keeps = index == 0 && !together
                    storage.addAttributes([.paragraphStyle: keeps ? gap : collapsed, .font: keeps ? gapFont : smallest], range: blank)
                }
                blanks.removeAll()
            }
            previous = line
        }
    }

    /// The element a formula becomes in the note, so that both share one picture.
    func mathElement(source: String, isDisplay: Bool, at location: Int) -> Element? {
        guard let view = textView else { return nil }
        return Element(source: source, kind: isDisplay ? .display : .math, width: 0,
                       size: isDisplay ? parent.style.size : textSize(at: location, in: view.string as NSString),
                       dark: view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, expanded: nil)
    }

    /// Formulas in a heading are as large as the heading.
    private func textSize(at location: Int, in text: NSString) -> CGFloat {
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        var level = 0
        while level < 7, line.location + level < line.upperBound, text.character(at: line.location + level) == 35 { level += 1 }
        guard (1...6).contains(level), line.location + level < line.upperBound,
              [9, 32].contains(text.character(at: line.location + level)) else { return parent.style.size }
        return (parent.style.size * MarkdownStyle.headingScale[level - 1]).rounded()
    }

    /// One neutral treatment for every element whose Markdown source is showing.
    func styleSource(_ range: NSRange, in storage: NSTextStorage, inline: Bool) {
        let font = NSFont.monospacedSystemFont(ofSize: parent.style.size * 0.9, weight: .regular)
        storage.setAttributes([.font: font, .foregroundColor: NSColor.labelColor], range: range)
        if inline {
            storage.addAttribute(.markdownInlineBackground, value: MarkdownPalette.surface, range: range)
            let line = (storage.string as NSString).lineRange(for: range)
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = parent.style.size * 1.5
            if line.location == range.location { storage.addAttribute(.paragraphStyle, value: paragraph, range: range) }
        } else {
            storage.addAttribute(.markdownCodeBlock, value: range.location, range: range)
            MarkdownBlockMetrics.pad(storage, range: range, lineHeight: font.pointSize * 1.5, collapsedFences: false)
        }
    }

    private func revealQuoteMarkers(in range: NSRange, storage: NSTextStorage) {
        let ns = storage.string as NSString
        let shown: [NSAttributedString.Key: Any] = [
            .font: parent.style.font, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.5)
        ]
        var line = ns.lineRange(for: NSRange(location: range.location, length: 0))
        while true {
            let text = ns.substring(with: line)
            let indent = text.prefix { $0 == " " || $0 == "\t" }.utf16.count
            let quote = text.dropFirst(indent)
            let length = quote.hasPrefix("> ") ? 2 : quote.hasPrefix(">") ? 1 : 0
            if length > 0 {
                let marker = NSRange(location: line.location + indent, length: length)
                storage.removeAttribute(.markdownHidden, range: marker)
                storage.addAttributes(shown, range: marker)
                let paragraph = NSMutableParagraphStyle()
                paragraph.minimumLineHeight = parent.style.size * 1.5
                paragraph.headIndent = MarkdownBlockMetrics.quoteIndent + MarkdownBlockMetrics.quoteInset(String(text.prefix(indent)), size: parent.style.size)
                let width = ("> " as NSString).size(withAttributes: [.font: parent.style.font]).width
                paragraph.firstLineHeadIndent = max(0, paragraph.headIndent - width)
                storage.addAttribute(.paragraphStyle, value: paragraph, range: line)
            }
            guard line.upperBound < range.upperBound else { break }
            line = ns.lineRange(for: NSRange(location: line.upperBound, length: 0))
        }
        // The type tag, such as [!TIP], stays readable in full.
        let title = ns.lineRange(for: NSRange(location: range.location, length: 0))
        let tag = ns.range(of: MarkdownInlinePattern.calloutType + "[+-]?", options: .regularExpression, range: title)
        if tag.location != NSNotFound {
            storage.removeAttribute(.markdownHidden, range: tag)
            storage.addAttributes(shown, range: tag)
        }
        storage.removeAttribute(.markdownBlockquote, range: range)
    }

    private func apply(_ image: NSImage, to range: NSRange, key: Element, storage: NSTextStorage, width: CGFloat) {
        let inline = key.inline
        let style = NSMutableParagraphStyle()
        let ratio = min(1, width / max(1, image.size.width))
        let height = image.size.height * ratio
        let first = NSRange(location: range.location, length: 1)
        let font = NSFont.systemFont(ofSize: 1)
        if !inline {
            style.maximumLineHeight = 1
            style.paragraphSpacing = 0
        }
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.clear]
        if !inline { attrs[.paragraphStyle] = style }
        storage.setAttributes(attrs, range: range)
        if range.length > 1 {
            storage.addAttribute(.markdownHidden, value: true, range: NSRange(location: range.location + 1, length: range.length - 1))
        }
        if inline {
            // The first character stays text-sized, so the line keeps the baseline and bullet of a text line.
            let textFont = NSFont.systemFont(ofSize: key.size)
            let advance = (storage.string as NSString).substring(with: first).size(withAttributes: [.font: textFont]).width
            storage.addAttributes([.font: textFont, .kern: image.size.width * ratio - advance], range: first)
            let line = (storage.string as NSString).lineRange(for: first)
            let paragraph = (storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            paragraph.minimumLineHeight = max(paragraph.minimumLineHeight, parent.style.size * 1.5, height + 2)
            storage.addAttribute(.paragraphStyle, value: paragraph, range: line)
        } else {
            let head = NSMutableParagraphStyle()
            head.minimumLineHeight = height + 12
            head.maximumLineHeight = height + 12
            let ns = storage.string as NSString
            let opening = ns.lineRange(for: first)
            storage.addAttribute(.paragraphStyle, value: head, range: opening)
            var cursor = range.location
            while cursor < range.upperBound {
                let line = ns.lineRange(for: NSRange(location: cursor, length: 0))
                let last = line.upperBound - 1
                if last < range.upperBound, ns.character(at: last) == 10 {
                    storage.removeAttribute(.markdownHidden, range: NSRange(location: last, length: 1))
                }
                cursor = line.upperBound
            }
        }
        storage.addAttribute(.markdownRendered, value: image, range: first)
    }

    func renderVisibleElements(in view: NSTextView) {
        guard view.window != nil else { return }
        var keys: [Element] = []
        if !placements.isEmpty || liveTables.contains(where: { !$0.layout.pendingMath.isEmpty }), let layout = view.layoutManager,
           let container = view.textContainer, view.visibleRect.height > 0 {
            let band = view.visibleRect.insetBy(dx: 0, dy: -view.visibleRect.height * 2)
            let visible = layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRect: band, in: container), actualGlyphRange: nil)
            keys = placements.compactMap { NSIntersectionRange(visible, $0.range).length > 0 ? $0.key : nil }
            for entry in liveTables where NSIntersectionRange(visible, entry.table.range).length > 0 {
                keys += entry.layout.pendingMath
            }
        }
        // Also those out of sight: one may be on its way from before the last scroll.
        let missing = (placements.map(\.key) + liveTables.flatMap(\.layout.pendingMath)).filter { liveRenderer.value(for: $0) == nil }
        // The renderer keeps one list of requests, so the equation being written joins those of the note.
        if let wanted = math.wanted { keys.insert(wanted, at: 0) }
        guard !keys.isEmpty else { return }
        liveRenderer.didRender = { [weak self, weak view] in
            guard let self else { return }
            self.math.showEquation()
            // The equation being written shows its source, so its picture changes nothing in the note.
            guard let view, !view.hasMarkedText(), missing.contains(where: { self.liveRenderer.value(for: $0) != nil }) else { return }
            let anchor = view.scrollPosition
            self.applyHighlighting(to: view, cursor: view.selectedRange().location)
            if let anchor { view.scroll(to: anchor) }
        }
        liveRenderer.embedContext = MarkdownHTMLRenderContext(
            baseDirectoryURL: parent.noteBaseDirectory, workspaceRootURL: parent.noteWorkspaceRoot,
            isInsideWorkspace: parent.isInsideWorkspace, renderHTML: parent.renderHTML,
            resolveImageURL: parent.embeddedImageResolver, resolveLinkMeta: parent.resolveLinkMeta
        )
        liveRenderer.request(keys)
    }

    /// The rendered note under `point`, and whether the pointer is on its title.
    func renderedNote(at point: NSPoint) -> (embed: MarkdownFileEmbed, isTitle: Bool)? {
        guard let view = textView, let layout = view.layoutManager else { return nil }
        for item in placements {
            guard let embed = item.embed, case .image(let image) = liveRenderer.value(for: item.key),
                  item.range.upperBound <= (view.string as NSString).length, !isFolded(item.range) else { continue }
            let rect = view.renderedRect(image, at: item.range.location, layout: layout)
            if rect.contains(point) { return (embed, point.y - rect.minY < 28) }
        }
        return nil
    }

    /// The block that opens or closes when its title, at `point`, is clicked.
    func foldTitle(at point: NSPoint) -> (location: Int, expanded: Bool)? {
        guard let view = textView, let layout = view.layoutManager else { return nil }
        for item in placements {
            guard let expanded = item.key.expanded, case .image(let image) = liveRenderer.value(for: item.key),
                  item.range.upperBound <= (view.string as NSString).length, !isFolded(item.range) else { continue }
            let rect = view.renderedRect(image, at: item.range.location, layout: layout)
            if rect.contains(point) { return point.y - rect.minY < liveRenderer.titleHeight(of: item.key) ? (item.range.location, expanded) : nil }
        }
        return nil
    }

    func clickRendered(at point: NSPoint, command: Bool = false) -> Bool {
        guard let view = textView, let layout = view.layoutManager else { return false }
        if let note = renderedNote(at: point), note.isTitle || command || !view.isEditable {
            parent.onLinkClick?(MarkdownRenderedLinkClick(target: note.embed.target, isWikilink: note.embed.isWikilink, openInNewTab: command))
            return true
        }
        for item in placements where !isFolded(item.range) {
            guard case .image(let image) = liveRenderer.value(for: item.key), item.range.upperBound <= (view.string as NSString).length else { continue }
            let rect = view.renderedRect(image, at: item.range.location, layout: layout)
            guard rect.contains(point) else { continue }
            if let fold = foldTitle(at: point) {
                folds[fold.location] = !fold.expanded
                applyHighlighting(to: view, cursor: view.selectedRange().location)
            } else {
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(view.isEditable ? NSRange(location: item.target, length: 0) : item.range)
            }
            return true
        }
        return false
    }
}

extension NSTextView {
    func renderedRect(_ image: NSImage, at index: Int, layout: NSLayoutManager) -> NSRect {
        let glyph = layout.glyphIndexForCharacter(at: index)
        guard glyph < layout.numberOfGlyphs else { return .zero }
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let ratio = min(1, line.width / max(1, image.size.width))
        let size = NSSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let inline = textStorage?.attribute(.kern, at: index, effectiveRange: nil) != nil
        let x = inline ? line.minX + layout.location(forGlyphAt: glyph).x : line.midX - size.width / 2
        // Inline formulas share the baseline of their line. The image knows how far it reaches below its own.
        let y = inline ? line.minY + layout.location(forGlyphAt: glyph).y + image.alignmentRect.minY * ratio - size.height : line.minY + 4
        return NSRect(origin: NSPoint(x: x + textContainerOrigin.x, y: y + textContainerOrigin.y), size: size)
    }
}
