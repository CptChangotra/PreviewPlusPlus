import AppKit

extension NSAttributedString.Key {
    static let markdownHidden = Self("PreviewPlusPlus.Hidden")
    static let markdownBullet = Self("PreviewPlusPlus.Bullet")
    /// A hidden mark that begins a line, such as a heading's `#`, which keeps a glyph of no width.
    static let markdownLineStart = Self("PreviewPlusPlus.LineStart")
}

/// TextKit's foreground colour alone leaves the advance of each delimiter in the line.
extension MarkdownEditorView.Coordinator: @preconcurrency NSLayoutManagerDelegate {
    public func layoutManager(
        _ layoutManager: NSLayoutManager, shouldUseTemporaryAttributes attributes: [NSAttributedString.Key: Any] = [:],
        forDrawingToScreen toScreen: Bool, atCharacterIndex index: Int, effectiveRange: NSRangePointer?
    ) -> [NSAttributedString.Key: Any]? {
        (textView as? VimTextView)?.blockCursorAttributes(attributes, at: index, effectiveRange: effectiveRange) ?? attributes
    }

    public nonisolated func layoutManager(
        _ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes indexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange
    ) -> Int {
        guard let storage = layoutManager.textStorage, range.length > 0 else { return 0 }
        var modified: [NSLayoutManager.GlyphProperty]?
        var run = NSRange()
        var hidden = false
        for i in 0..<range.length {
            let index = indexes[i]
            guard index < storage.length else { continue }
            if !NSLocationInRange(index, run) {
                hidden = storage.attribute(.markdownHidden, at: index, effectiveRange: &run) != nil
            }
            if hidden {
                if modified == nil { modified = Array(UnsafeBufferPointer(start: props, count: range.length)) }
                // TextKit lays out null glyphs that begin a line at the end of the line above. The line then seems
                // to start a word later, and loses the space before it. A control glyph of no width stays put.
                let startsLine = storage.attribute(.markdownLineStart, at: index, effectiveRange: nil) != nil
                modified?[i].insert(startsLine ? .controlCharacter : .null)
            }
        }
        guard let modified else { return 0 }
        layoutManager.setGlyphs(glyphs, properties: modified, characterIndexes: indexes, font: font, forGlyphRange: range)
        return range.length
    }

    public nonisolated func layoutManager(
        _ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt index: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard let storage = layoutManager.textStorage, index < storage.length,
              storage.attribute(.markdownLineStart, at: index, effectiveRange: nil) != nil else { return action }
        return .zeroAdvancement
    }
}

struct MarkdownList {
    let indent: String
    let marker: String
    let check: Int?
    var length: Int { indent.utf16.count + marker.utf16.count }
    var depth: Int { indent.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2 }

    init?(_ line: String) {
        indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let rest = line.dropFirst(indent.count)
        guard let first = rest.first else { return nil }
        if "-+*".contains(first), rest.dropFirst().first == " " {
            let box = rest.dropFirst(2)
            // Many type `- []` for an empty box, so it is one here once a space follows. Until then `- [` with
            // its closing bracket is still being typed.
            let empty = box.hasPrefix("[] ")
            if empty || ["[ ]", "[x]", "[X]"].contains(where: box.hasPrefix) {
                let length = empty ? 4 : 5
                check = indent.utf16.count + 3
                marker = String(rest.prefix(rest.dropFirst(length).first == " " ? length + 1 : length))
            } else {
                marker = String(rest.prefix(2))
                check = nil
            }
        } else {
            let digits = rest.prefix(while: \.isNumber)
            guard !digits.isEmpty, rest.dropFirst(digits.count).hasPrefix(". ") else { return nil }
            marker = String(digits) + ". "
            check = nil
        }
    }

    @MainActor
    func style(in storage: NSTextStorage, line: NSRange, font: NSFont, color: NSColor) {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = font.pointSize * 1.5
        // Items sit close together. There is a small gap after the last one.
        let text = storage.string as NSString
        let next = line.upperBound < text.length
            ? MarkdownList(text.substring(with: text.lineRange(for: NSRange(location: line.upperBound, length: 0)))) : nil
        let joins = next.map { $0.marker.first?.isNumber != true || !$0.indent.isEmpty } ?? false
        p.paragraphSpacing = joins ? 0 : font.pointSize * 0.25
        let step = font.pointSize * 1.5
        let ordered = marker.first?.isNumber == true
        p.firstLineHeadIndent = CGFloat(depth) * step + (ordered ? 0 : step)
        p.headIndent = CGFloat(depth) * step + (ordered ? (marker as NSString).size(withAttributes: [.font: font]).width : step)
        storage.addAttribute(.paragraphStyle, value: p, range: line)
        let prefix = NSRange(location: line.location, length: length)
        storage.addAttribute(.foregroundColor, value: color, range: prefix)
        let hidden = NSRange(location: line.location, length: ordered ? indent.utf16.count : length)
        if hidden.length > 0 {
            storage.addAttribute(.markdownHidden, value: true, range: hidden)
            // Without this TextKit lays `- [ ]` out at the end of the line above, and a cursor among it shows there.
            if !ordered { storage.addAttribute(.markdownLineStart, value: true, range: NSRange(location: hidden.location, length: 1)) }
        }
        guard !ordered else { return }
        let symbol = check == nil ? ["•", "◦", "▪"][depth % 3] : (marker.lowercased().contains("[x]") ? "☑" : "☐")
        storage.addAttribute(.markdownBullet, value: symbol, range: prefix)
    }
}

extension MarkdownNSTextView {
    func handleListCommand(_ selector: Selector) -> Bool {
        guard isEditable, !hasMarkedText(), selectedRange().length == 0 else { return false }
        let ns = string as NSString
        let line = ns.lineRange(for: selectedRange())
        guard let item = MarkdownList(ns.substring(with: line)),
              textStorage?.attribute(.markdownCodeBlock, at: line.location, effectiveRange: nil) == nil else { return false }
        var replacement = NSRange(location: line.location, length: 0)
        var insert = ""
        let cursor = selectedRange().location
        if selector == #selector(NSResponder.insertTab(_:)) {
            insert = "  "
        } else if selector == #selector(NSResponder.insertBacktab(_:)) ||
                    (selector == #selector(NSResponder.deleteBackward(_:)) && cursor == line.location + item.length) {
            if item.indent.isEmpty {
                guard selector == #selector(NSResponder.deleteBackward(_:)) else { return true }
                replacement.length = item.length
            } else {
                replacement.length = item.indent.hasPrefix("  ") ? 2 : 1
            }
        } else { return false }
        insertText(insert, replacementRange: replacement)
        setSelectedRange(NSRange(location: max(line.location, cursor + insert.utf16.count - replacement.length), length: 0))
        return true
    }

    /// What is between the brackets of the checkbox drawn under `point`. It is empty in `- []`.
    func taskState(at point: NSPoint) -> NSRange? {
        guard isEditable, let layout = layoutManager else { return nil }
        let ns = string as NSString
        let index = characterIndexForInsertion(at: point)
        let line = ns.lineRange(for: NSRange(location: min(index, ns.length), length: 0))
        guard let item = MarkdownList(ns.substring(with: line)), let check = item.check,
              textStorage?.attribute(.markdownBullet, at: line.location, effectiveRange: nil) != nil else { return nil }
        let rect = layout.lineFragmentUsedRect(forGlyphAt: layout.glyphIndexForCharacter(at: min(line.location + item.length, ns.length - 1)), effectiveRange: nil)
        let end = rect.minX + textContainerOrigin.x
        // The box grows with the text, and fills the indent in front of it.
        guard point.x >= end - max(26, bodySize * 1.5), point.x < end, point.y >= rect.minY + textContainerOrigin.y,
              point.y <= rect.maxY + textContainerOrigin.y else { return nil }
        let start = line.location + check
        return NSRange(location: start, length: ns.substring(with: NSRange(location: start, length: 1)) == "]" ? 0 : 1)
    }

    func toggleTask(at point: NSPoint) -> Bool {
        guard let state = taskState(at: point) else { return false }
        let new = ["x", "X"].contains((string as NSString).substring(with: state)) ? " " : "x"
        // Filling `[]` adds a character, which moves whatever is selected after it.
        let added = 1 - state.length
        let saved = selectedRanges.map(\.rangeValue).map {
            NSRange(location: $0.location > state.location ? $0.location + added : $0.location, length: $0.length)
        }
        insertText(new, replacementRange: state)
        selectedRanges = saved.map(NSValue.init(range:))
        return true
    }
}
