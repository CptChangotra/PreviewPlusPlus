import AppKit

/// Numbers beside the lines of the source, as in a code editor.
public enum MarkdownLineNumbers: String, CaseIterable, Sendable {
    case off, absolute
    /// The caret's line has its own number, the others count from it. Made for motions such as `5j`.
    case hybrid

    public static let key = "markdown.lineNumbers"
    public var title: String { rawValue.capitalized }

    init(defaults: UserDefaults) { self = defaults.string(forKey: Self.key).flatMap(Self.init) ?? .off }

    func label(for line: Int, current: Int) -> String {
        self == .hybrid && line != current ? String(abs(line - current)) : String(line)
    }
}

/// Where each line starts, kept until the text changes.
@MainActor
final class LineIndex {
    private var starts: [Int]?

    nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    /// Follows every change of the characters, including those the app makes itself.
    @MainActor func follow(_ storage: NSTextStorage?) {
        guard observer == nil, let storage else { return }
        observer = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil) { [weak self] note in
            let changed = (note.object as? NSTextStorage)?.editedMask.contains(.editedCharacters) == true
            if changed { MainActor.assumeIsolated { self?.starts = nil } }
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func starts(in text: NSString) -> [Int] {
        if let starts { return starts }
        var found = [0], location = 0
        while location < text.length {
            var next = 0, end = 0
            text.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: location, length: 0))
            if next > end { found.append(next) }
            location = next
        }
        starts = found
        return found
    }

    /// The line a character is on, counted from 0.
    nonisolated static func line(of location: Int, in starts: [Int]) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= location { low = middle } else { high = middle - 1 }
        }
        return low
    }
}

extension MarkdownNSTextView {
    static let gutterInset: CGFloat = 44
    static let gutterLineInset: CGFloat = 5

    var lineNumberSize: CGFloat { (bodySize * 0.72).rounded() }

    /// `NSRulerView` would sit at the window's edge, far from a centred column, so the numbers are drawn in the column's own margin.
    func drawLineNumbers(in rect: NSRect) {
        guard lineNumbers != .off, isEditable, let layout = layoutManager, let container = textContainer, let storage = textStorage else { return }
        let text = storage.string as NSString, origin = textContainerOrigin
        guard rect.minX < origin.x else { return }
        let starts = lineIndex.starts(in: text)
        let current = LineIndex.line(of: vim?.blockCursor ?? selectedRange().location, in: starts)
        let size = lineNumberSize
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let usual = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)

        func draw(_ line: Int, baseline: CGFloat) {
            let isCurrent = line == current
            let label = lineNumbers.label(for: line + 1, current: current + 1) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: usual, .foregroundColor: NSColor.labelColor.withAlphaComponent(isCurrent ? 0.85 : (contrast ? 0.6 : 0.32))
            ]
            let width = label.size(withAttributes: attributes).width
            label.draw(at: NSPoint(x: origin.x - 14 - width, y: baseline - usual.ascender), withAttributes: attributes)
        }

        let visible = NSRect(x: 0, y: rect.minY - origin.y, width: container.size.width, height: rect.height)
        let characters = layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRect: visible, in: container), actualGlyphRange: nil)
        drawGutterLine(in: rect, layout: layout, container: container)
        var line = LineIndex.line(of: characters.location, in: starts)
        var last: CGFloat?, folded: Int?
        while line < starts.count, starts[line] <= characters.upperBound {
            defer { line += 1 }
            let start = starts[line]
            if start >= text.length {
                // The empty line after the last line break.
                let extra = layout.extraLineFragmentRect
                if extra.height > 0 { draw(line, baseline: origin.y + extra.maxY - size * 0.35) }
                break
            }
            let next = line + 1 < starts.count ? starts[line + 1] : text.length
            // Hidden marks such as `- ` have no glyph of their own.
            var shown = start
            while shown < next - 1, storage.attribute(.markdownHidden, at: shown, effectiveRange: nil) != nil { shown += 1 }
            let glyph = layout.glyphIndexForCharacter(at: shown)
            guard glyph < layout.numberOfGlyphs else { continue }
            let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            // Lines folded into a table, a formula or a code fence have no room for a number.
            guard fragment.height > 6 else { folded = folded ?? line; continue }
            let image = storage.attribute(.markdownRendered, at: start, effectiveRange: nil) as? NSImage
            let isPicture = image != nil && storage.attribute(.kern, at: start, effectiveRange: nil) == nil
            let isFolded = ((storage.attribute(.font, at: shown, effectiveRange: nil) as? NSFont)?.pointSize ?? 16) < 3
            let baseline = origin.y + fragment.minY
                + (isPicture || isFolded ? min(size * 3, fragment.height / 2 + size * 0.35) : layout.location(forGlyphAt: glyph).y)
            // The rows of a drawn table share one place.
            if let last, baseline - last < size { if isFolded { folded = folded ?? line }; continue }
            draw(isFolded ? folded ?? line : line, baseline: baseline)
            last = baseline
            folded = nil
        }
    }

    /// A hairline between the numbers and the text, as tall as the text.
    private func drawGutterLine(in rect: NSRect, layout: NSLayoutManager, container: NSTextContainer) {
        let origin = textContainerOrigin
        let bottom = origin.y + max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
        let line = NSRect(x: origin.x - Self.gutterLineInset, y: origin.y, width: 1, height: bottom - origin.y)
        NSColor.separatorColor.setFill()
        backingAlignedRect(line, options: .alignAllEdgesNearest).intersection(rect).fill(using: .sourceOver)
    }

    func applyEditorOptions(_ style: MarkdownStyle) {
        if style.lineNumbers != .off { lineIndex.follow(textStorage) }
        lineNumbers = style.lineNumbers
        bodySize = style.size
        let inset = style.lineNumbers == .off ? 24 : Self.gutterInset
        if textContainerInset.width != inset { textContainerInset.width = inset }
        setVim(style.vim)
    }
}
