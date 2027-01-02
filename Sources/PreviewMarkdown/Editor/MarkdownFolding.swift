import AppKit

/// Folding the text below a heading. TextKit has no folding of its own, so folded lines keep their characters
/// and lose their height. Find, copy, undo and saving see the whole note.
extension MarkdownEditorView.Coordinator {
    private func level(ofHeadingAt location: Int, in text: NSString) -> Int {
        var level = 0
        while location + level < text.length, text.character(at: location + level) == 35 { level += 1 }
        return level
    }

    /// From the line below the heading to the next heading that is as important, or nil when there is no text.
    func foldableRange(ofHeadingAt location: Int, in text: NSString) -> NSRange? {
        let headings = headingTokens.map(\.range.location)
        guard headings.contains(location), location < text.length else { return nil }
        let own = level(ofHeadingAt: location, in: text)
        let start = text.lineRange(for: NSRange(location: location, length: 0)).upperBound
        let end = headings.first { $0 > location && level(ofHeadingAt: $0, in: text) <= own } ?? text.length
        guard end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    func isFolded(_ range: NSRange) -> Bool {
        foldedRanges.contains { NSLocationInRange(range.location, $0) }
            || disclosures.contains { range.location > $0.location && range.location < $0.upperBound }
    }

    /// Whether what is selected can't be seen because of a fold.
    static func hides(_ fold: NSRange, _ selection: NSRange, in view: NSTextView) -> Bool {
        let end = (view.string as NSString).length
        return selection.location >= fold.location
            && (selection.upperBound < fold.upperBound || (selection.length > 0 && selection.upperBound == fold.upperBound)
                || (fold.upperBound == end && selection.upperBound == end))
    }

    /// A fold belongs to its heading, also after text was added or removed above it.
    func moveFolds(from old: String, to new: String) {
        guard !foldedHeadings.isEmpty || !folds.isEmpty else { return }
        let before = Array(old.utf16), after = Array(new.utf16)
        let limit = min(before.count, after.count)
        var prefix = 0
        while prefix < limit, before[prefix] == after[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix, before[before.count - 1 - suffix] == after[after.count - 1 - suffix] { suffix += 1 }
        func moved(_ location: Int) -> Int? {
            location < prefix || (prefix == before.count && location == prefix) ? location
                : location >= before.count - suffix ? location + after.count - before.count : nil
        }
        foldedHeadings = Set(foldedHeadings.compactMap(moved))
        folds = Dictionary(folds.compactMap { fold in moved(fold.key).map { ($0, fold.value) } }, uniquingKeysWith: { $1 })
    }

    /// Opens the folds around the selection and forgets those whose heading is gone.
    func updateFolds(in storage: NSTextStorage, selection: NSRange) {
        guard !foldedHeadings.isEmpty, let view = textView else { return foldedRanges.removeAll() }
        let text = storage.string as NSString
        foldedHeadings = foldedHeadings.filter { heading in
            foldableRange(ofHeadingAt: heading, in: text).map { !Self.hides($0, selection, in: view) } ?? false
        }
        foldedRanges = foldedHeadings.compactMap { foldableRange(ofHeadingAt: $0, in: text) }
    }

    func hideFoldedText(in storage: NSTextStorage) {
        hide(foldedRanges, in: storage)
    }

    func hide(_ ranges: [NSRange], in storage: NSTextStorage) {
        guard !ranges.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.maximumLineHeight = 0.01
        for range in ranges where range.upperBound <= storage.length {
            storage.setAttributes([
                .font: NSFont.systemFont(ofSize: 0.01), .foregroundColor: NSColor.clear, .paragraphStyle: style
            ], range: range)
            var line = range.location
            let text = storage.string as NSString
            while line < range.upperBound {
                var next = 0, end = 0
                text.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: line, length: 0))
                if end > line { storage.addAttribute(.markdownHidden, value: true, range: NSRange(location: line, length: end - line)) }
                line = next
            }
        }
    }

    func toggleFold(ofHeadingAt location: Int) {
        guard let view = textView else { return }
        if foldedHeadings.remove(location) == nil { fold([location], in: view) }
        restyleKeepingPlace(view)
    }

    /// The heading above the caret, which may be the line the caret is on.
    func toggleFoldAtCaret() {
        guard let view = textView else { return }
        let caret = view.selectedRange().location
        guard let heading = headingTokens.last(where: { $0.range.location <= caret }) else { return }
        toggleFold(ofHeadingAt: heading.range.location)
    }

    func setAllFolded(_ folded: Bool) {
        guard let view = textView else { return }
        foldedHeadings.removeAll()
        if folded { fold(headingTokens.map(\.range.location), in: view) }
        restyleKeepingPlace(view)
    }

    private func fold(_ headings: [Int], in view: NSTextView) {
        let text = view.string as NSString
        let foldable = headings.filter { foldableRange(ofHeadingAt: $0, in: text) != nil }
        foldedHeadings.formUnion(foldable)
        // The caret would open the fold again, so it goes to the end of the outermost heading around it.
        let selection = view.selectedRange()
        let hiding = foldable.filter { foldableRange(ofHeadingAt: $0, in: text).map { Self.hides($0, selection, in: view) } ?? false }.min()
        guard let hiding, let line = headingTokens.first(where: { $0.range.location == hiding })?.range else { return }
        // Set first, so that the change of selection doesn't look like a jump into the fold.
        foldedRanges.removeAll()
        view.setSelectedRange(NSRange(location: line.upperBound, length: 0))
    }

    private func restyleKeepingPlace(_ view: NSTextView) {
        let anchor = view.scrollPosition
        applyHighlighting(to: view, cursor: view.selectedRange().location)
        if let anchor, !isFolded(NSRange(location: anchor.character, length: 0)) { view.scroll(to: anchor) }
        view.needsDisplay = true
    }
}

extension MarkdownEditorController {
    private var coordinator: MarkdownEditorView.Coordinator? { textView?.delegate as? MarkdownEditorView.Coordinator }
    public func toggleFold() { coordinator?.toggleFoldAtCaret() }
    public func foldAll() { coordinator?.setAllFolded(true) }
    public func unfoldAll() { coordinator?.setAllFolded(false) }
}

extension MarkdownNSTextView {
    private var coordinator: MarkdownEditorView.Coordinator? { delegate as? MarkdownEditorView.Coordinator }

    /// The foldable heading whose line is at the height of `point`.
    func heading(at point: NSPoint) -> Int? {
        guard let layout = layoutManager, let container = textContainer, layout.numberOfGlyphs > 0, let coordinator else { return nil }
        let y = point.y - textContainerOrigin.y
        let glyph = layout.glyphIndex(for: NSPoint(x: 0, y: y), in: container)
        guard glyph < layout.numberOfGlyphs else { return nil }
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard y >= line.minY, y <= line.maxY else { return nil }
        let text = string as NSString
        let start = text.lineRange(for: NSRange(location: layout.characterIndexForGlyph(at: glyph), length: 0)).location
        guard start < text.length, text.character(at: start) == 35 else { return nil }
        return coordinator.foldableRange(ofHeadingAt: start, in: text) == nil ? nil : start
    }

    /// The heading whose fold mark, left of the text, is under `point`.
    func foldMark(at point: NSPoint) -> Int? {
        guard point.x < textContainerOrigin.x, point.x > textContainerOrigin.x - 24 else { return nil }
        return heading(at: point)
    }

    func isOverRenderedNote(_ point: NSPoint) -> Bool {
        if coordinator?.foldTitle(at: point) != nil { return true }
        guard let note = coordinator?.renderedNote(at: point) else { return false }
        return note.isTitle || !isEditable
    }

    func drawFoldMarks(in rect: NSRect) {
        guard let coordinator, let layout = layoutManager, let storage = textStorage else { return }
        let folded = coordinator.foldedHeadings
        guard !folded.isEmpty || hoveredHeading != nil else { return }
        let length = storage.length
        for heading in folded.union(hoveredHeading.map { [$0] } ?? []) where heading < length && !coordinator.isFolded(NSRange(location: heading, length: 0)) {
            let line = (storage.string as NSString).lineRange(for: NSRange(location: heading, length: 0))
            var shown = heading
            while shown < line.upperBound - 1, storage.attribute(.markdownHidden, at: shown, effectiveRange: nil) != nil { shown += 1 }
            let glyph = layout.glyphIndexForCharacter(at: shown)
            guard glyph < layout.numberOfGlyphs else { continue }
            let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let size = (storage.attribute(.font, at: shown, effectiveRange: nil) as? NSFont)?.pointSize ?? 16
            let center = textContainerOrigin.y + fragment.minY + layout.location(forGlyphAt: glyph).y - size * 0.35
            let isFolded = folded.contains(heading)
            let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                .applying(.init(paletteColors: [.secondaryLabelColor]))
            guard let mark = NSImage(systemSymbolName: isFolded ? "chevron.right" : "chevron.down",
                                     accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { continue }
            mark.draw(in: NSRect(x: textContainerOrigin.x - 7 - mark.size.width / 2 - 1, y: center - mark.size.height / 2,
                                 width: mark.size.width, height: mark.size.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            guard isFolded else { continue }
            let used = layout.lineFragmentUsedRect(forGlyphAt: layout.glyphIndexForCharacter(at: max(heading, line.upperBound - 1)), effectiveRange: nil)
            ("…" as NSString).draw(at: NSPoint(x: textContainerOrigin.x + used.maxX + 6, y: center - 11),
                                   withAttributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.secondaryLabelColor])
        }
    }
}
