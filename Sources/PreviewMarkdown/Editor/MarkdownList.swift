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
            if rest.count >= 5, rest.dropFirst(2).first == "[", rest.dropFirst(4).first == "]",
               let state = rest.dropFirst(3).first, " xX".contains(state) {
                check = indent.utf16.count + 3
                marker = String(rest.prefix(rest.dropFirst(5).first == " " ? 6 : 5))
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
        p.paragraphSpacing = font.pointSize * 0.25
        let step = font.pointSize * 1.5
        let ordered = marker.first?.isNumber == true
        p.firstLineHeadIndent = CGFloat(depth) * step + (ordered ? 0 : step)
        p.headIndent = CGFloat(depth) * step + (ordered ? (marker as NSString).size(withAttributes: [.font: font]).width : step)
        storage.addAttribute(.paragraphStyle, value: p, range: line)
        let prefix = NSRange(location: line.location, length: length)
        storage.addAttribute(.foregroundColor, value: color, range: prefix)
        let hidden = NSRange(location: line.location, length: ordered ? indent.utf16.count : length)
        if hidden.length > 0 { storage.addAttribute(.markdownHidden, value: true, range: hidden) }
        guard !ordered else { return }
        let symbol = check == nil ? ["•", "◦", "▪"][depth % 3] : (marker.contains("[ ]") ? "☐" : "☑")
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

    func toggleTask(at point: NSPoint) -> Bool {
        guard isEditable, let layout = layoutManager else { return false }
        let ns = string as NSString
        let index = characterIndexForInsertion(at: point)
        let line = ns.lineRange(for: NSRange(location: min(index, ns.length), length: 0))
        guard let item = MarkdownList(ns.substring(with: line)), let check = item.check,
              textStorage?.attribute(.markdownBullet, at: line.location, effectiveRange: nil) != nil else { return false }
        let rect = layout.lineFragmentUsedRect(forGlyphAt: layout.glyphIndexForCharacter(at: min(line.location + item.length, ns.length - 1)), effectiveRange: nil)
        let end = rect.minX + textContainerOrigin.x
        guard point.x >= end - 26, point.x < end, point.y >= rect.minY + textContainerOrigin.y,
              point.y <= rect.maxY + textContainerOrigin.y else { return false }
        let saved = selectedRanges
        let range = NSRange(location: line.location + check, length: 1)
        insertText(ns.substring(with: range) == " " ? "x" : " ", replacementRange: range)
        selectedRanges = saved
        return true
    }
}
