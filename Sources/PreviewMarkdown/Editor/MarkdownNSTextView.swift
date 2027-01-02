import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

final class MarkdownNSTextView: VimTextView {
    var onMouseUpWithSelection: (() -> Void)?
    var onEscapePressed: (() -> Void)?
    var onImageDrop: (([URL], Data?) -> String?)?
    var onAsyncImageInsert: (([URL], Data?, NSRange, NSTextView) -> Void)?
    var onPasteImages: (([ImagePastePayload], NSRange, NSTextView) -> Void)?
    var onImagePasteError: ((String) -> Void)?
    var onBlockedImageDropOrPaste: (() -> Void)?
    var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
    var onClearImageSelection: (() -> Void)?
    var onQuickLookSelectedImage: (() -> Bool)?
    var isInsideWorkspace = true
    var ignoredSpellCheckRanges: [NSRange] = []
    var onLinkHover: ((CGPoint, Bool) -> Void)?
    override var editorController: MarkdownEditorController? { (delegate as? MarkdownEditorView.Coordinator)?.parent.controller }
    let lineIndex = LineIndex()
    var lineNumbers = MarkdownLineNumbers.off { didSet { if oldValue != lineNumbers { needsDisplay = true } } }
    /// The size of plain body text. `font` is no substitute: it reports the first character's, often a large heading's.
    var bodySize = CGFloat(MarkdownStyle.defaultSize) { didSet { if oldValue != bodySize { needsDisplay = true } } }
    private var inlineTitleLabel: MarkdownTitleField?
    private var copyRange: NSRange?
    private lazy var copyButton: NSButton = {
        let button = NSButton(image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy code")!,
                              target: self, action: #selector(copyCode))
        button.isBordered = false
        button.toolTip = "Copy code"
        // The button can sit over the end of a long first line.
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        return button
    }()

    @objc private func copyCode() {
        guard let range = copyRange, let storage = textStorage, range.upperBound <= storage.length else { return }
        let source = storage.string as NSString
        let first = source.lineRange(for: NSRange(location: range.location, length: 0))
        let last = source.lineRange(for: NSRange(location: range.upperBound - 1, length: 0))
        guard first.upperBound < last.location else { return }
        var body = source.substring(with: NSRange(location: first.upperBound, length: last.location - first.upperBound))
        if body.last?.isNewline == true { body.removeLast() }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(body, forType: .string) else { return }
        (delegate as? MarkdownEditorView.Coordinator)?.parent.controller?.onCodeCopied?()
    }

    /// The first line of code in a block whose opening fence is hidden, in text container coordinates.
    private func firstCodeLine(of block: NSRange) -> (line: NSRect, used: NSRect)? {
        guard let layout = layoutManager, let storage = textStorage else { return nil }
        let fence = (storage.string as NSString).lineRange(for: NSRange(location: block.location, length: 0))
        guard fence.upperBound < block.upperBound else { return nil }
        let glyph = layout.glyphIndexForCharacter(at: fence.upperBound)
        guard glyph < layout.numberOfGlyphs else { return nil }
        return (layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil),
                layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil))
    }

    private func showCopyButton(at point: NSPoint) {
        if copyButton.superview != nil && copyButton.frame.contains(point) { return }
        copyButton.removeFromSuperview()
        copyRange = nil
        guard let storage = textStorage, let container = textContainer else { return }
        let index = characterIndexForInsertion(at: point)
        var range = NSRange()
        guard index < storage.length,
              storage.attribute(.markdownCodeBlock, at: index, longestEffectiveRange: &range,
                                in: NSRange(location: 0, length: storage.length)) != nil,
              storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor == .clear,
              let line = firstCodeLine(of: range)?.line else { return }
        copyRange = range
        copyButton.frame = NSRect(x: textContainerOrigin.x + container.size.width - 32,
                                  y: textContainerOrigin.y + line.midY - 9, width: 22, height: 22)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill = CodeSyntaxHighlighter.codeBlockBackgroundNSColor(
                isDarkAppearance: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            copyButton.layer?.backgroundColor = MarkdownStyle.background
                .blended(withFraction: fill.alphaComponent, of: fill.withAlphaComponent(1))?.cgColor
        }
        addSubview(copyButton)
    }

    override func didChangeText() {
        if lineNumbers != .off { needsDisplay = true }
        copyButton.removeFromSuperview()
        copyRange = nil
        super.didChangeText()
    }

    /// The heading the pointer is beside, which shows the mark that folds it.
    var hoveredHeading: Int? {
        didSet { if hoveredHeading != oldValue { needsDisplay = true } }
    }

    private var pdfTrackingArea: NSTrackingArea?
    nonisolated(unsafe) private var pdfModifierMonitor: Any?

    deinit {
        if let pdfModifierMonitor {
            NSEvent.removeMonitor(pdfModifierMonitor)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pdfTrackingArea { removeTrackingArea(pdfTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self
        )
        addTrackingArea(area)
        pdfTrackingArea = area
    }

    override func resignFirstResponder() -> Bool {
        (delegate as? MarkdownEditorView.Coordinator)?.closeSuggestions()
        return super.resignFirstResponder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { (delegate as? MarkdownEditorView.Coordinator)?.closeSuggestions() }
        if let pdfModifierMonitor { NSEvent.removeMonitor(pdfModifierMonitor) }
        pdfModifierMonitor = nil
        guard window != nil else { return }
        pdfModifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if let self, let window, event.window === window {
                let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                onLinkHover?(point, visibleRect.contains(point) && event.modifierFlags.contains(.command))
            }
            return event
        }
    }

    override func mouseMoved(with event: NSEvent) {
        showCopyButton(at: convert(event.locationInWindow, from: nil))
        let point = convert(event.locationInWindow, from: nil)
        onLinkHover?(point, event.modifierFlags.contains(.command))
        hoveredHeading = heading(at: point)
        if isClickable(at: point) { NSCursor.pointingHand.set() } else { super.mouseMoved(with: event) }
    }

    /// NSTextView shows its text pointer here as well as on movement. Unless both agree, the hand flickers.
    override func cursorUpdate(with event: NSEvent) {
        if isClickable(at: convert(event.locationInWindow, from: nil)) {
            NSCursor.pointingHand.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    private func isClickable(at point: NSPoint) -> Bool {
        renderedLink(at: point) != nil || renderedTag(at: point) != nil || taskState(at: point) != nil
            || foldMark(at: point) != nil || isOverRenderedNote(point)
    }

    override func mouseExited(with event: NSEvent) {
        copyButton.removeFromSuperview()
        hoveredHeading = nil
        onLinkHover?(.zero, false)
        super.mouseExited(with: event)
    }

    func setInlineTitle(_ title: String?, size: CGFloat = 16, rename: ((String) -> String?)? = nil) {
        guard inlineTitleLabel?.currentEditor() == nil, title != nil || inlineTitleLabel != nil else { return }
        inlineTitleLabel?.rename = rename
        guard inlineTitleLabel?.stringValue != title || inlineTitleLabel?.font?.pointSize != size * 2 else { return }
        if let title {
            let label = inlineTitleLabel ?? MarkdownTitleField()
            label.rename = rename
            label.font = .systemFont(ofSize: size * 2, weight: .bold)
            if inlineTitleLabel == nil {
                label.usesSingleLineMode = true
                label.lineBreakMode = .byTruncatingTail
                addSubview(label)
                inlineTitleLabel = label
            }
            label.stringValue = title
            label.toolTip = title
        } else {
            inlineTitleLabel?.removeFromSuperview()
            inlineTitleLabel = nil
        }
        // The text container reserves room for the label so it scrolls with the editor without entering text storage.
        textContainerInset.height = inlineTitleLabel == nil ? 24 : 42 + size * 2.5
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let label = inlineTitleLabel, let textContainer else { return }
        let x = textContainerOrigin.x + textContainer.lineFragmentPadding
        label.frame = NSRect(
            x: x,
            y: 24,
            width: max(0, bounds.width - 2 * x),
            height: label.intrinsicContentSize.height
        )
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawLineNumbers(in: rect)
        drawFoldMarks(in: rect)
        defer { drawBlockCursor() }
        guard let storage = textStorage, storage.length > 0,
              let layout = layoutManager, let container = textContainer else { return }

        let origin = textContainerOrigin
        let radius: CGFloat = 8
        // Include neighboring lines so a partial repaint doesn't create corners mid-block.
        let rows = CGRect(x: 0, y: rect.minY - origin.y, width: container.size.width, height: rect.height)
            .insetBy(dx: 0, dy: -(radius + 2))
        let glyphs = layout.glyphRange(forBoundingRect: rows, in: container)
        guard glyphs.length > 0 else { return }
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: rect).addClip()
        // TextKit's backgroundColor draws square corners. Resolve each block's full
        // attribute run so partial repaints never clip corners or drop background fills mid-block.
        let entireDocument = NSRange(location: 0, length: storage.length)
        func drawBlocks(_ key: NSAttributedString.Key, fill: NSColor, margin: CGFloat = 0, drawLanguage: Bool = false) {
            var lastBlockEnd = -1
            storage.enumerateAttribute(key, in: characters) { value, range, _ in
                guard value != nil, range.location >= lastBlockEnd else { return }
                var fullRange = NSRange(location: 0, length: 0)
                _ = storage.attribute(key, at: range.location, longestEffectiveRange: &fullRange, in: entireDocument)
                guard fullRange.length > 0 else { return }
                lastBlockEnd = fullRange.upperBound
                let blockGlyphs = layout.glyphRange(forCharacterRange: fullRange, actualCharacterRange: nil)
                guard blockGlyphs.length > 0 else { return }
                let first = layout.lineFragmentRect(forGlyphAt: blockGlyphs.location, effectiveRange: nil)
                let last = layout.lineFragmentRect(forGlyphAt: blockGlyphs.upperBound - 1, effectiveRange: nil)
                var top = first.minY + margin
                var bottom = last.maxY - margin
                // TextKit drops paragraph spacing at either end of the document.
                if margin > 0, storage.attribute(.foregroundColor, at: fullRange.location, effectiveRange: nil) as? NSColor != .clear {
                    top = min(top, layout.lineFragmentUsedRect(forGlyphAt: blockGlyphs.location, effectiveRange: nil).minY - margin)
                    bottom = max(bottom, layout.lineFragmentUsedRect(forGlyphAt: blockGlyphs.upperBound - 1, effectiveRange: nil).maxY + margin)
                }
                let block = CGRect(x: origin.x, y: origin.y + top, width: container.size.width, height: bottom - top)
                fill.setFill()
                NSBezierPath(roundedRect: block, xRadius: radius, yRadius: radius).fill()
                if drawLanguage,
                   let language = storage.attribute(.markdownCodeLanguage, at: fullRange.location, effectiveRange: nil) as? String,
                   !language.isEmpty {
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                        .foregroundColor: NSColor.secondaryLabelColor
                    ]
                    let size = (language as NSString).size(withAttributes: attrs)
                    // It shares the first line of code, so it gives way when the code needs the room.
                    let x = block.maxX - size.width - 40
                    if let (line, used) = firstCodeLine(of: fullRange), origin.x + used.maxX + 12 <= x {
                        let labelOrigin = NSPoint(x: x, y: origin.y + line.midY + 2 - size.height / 2) // Line spacing sits above the text.
                        (language as NSString).draw(at: labelOrigin, withAttributes: attrs)
                    }
                }
            }
        }
        drawBlocks(.markdownCodeBlock, fill: CodeSyntaxHighlighter.codeBlockBackgroundNSColor(isDarkAppearance: isDark),
                   margin: MarkdownBlockMetrics.margin, drawLanguage: true)
        drawBlocks(.markdownMathBlock, fill: MarkdownSyntaxHighlighter.mathBackground(isDarkAppearance: isDark))

        drawMathGaps(in: characters, storage: storage, layout: layout, container: container)
        storage.enumerateAttribute(.markdownRendered, in: characters) { value, range, _ in
            guard let image = value as? NSImage else { return }
            let frame = renderedRect(image, at: range.location, layout: layout)
            image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        storage.enumerateAttribute(.markdownBullet, in: characters) { value, range, _ in
            guard let symbol = value as? String else { return }
            var content = range.upperBound
            while content < storage.length && storage.attribute(.markdownHidden, at: content, effectiveRange: nil) != nil { content += 1 }
            content = min(content, storage.length - 1)
            let glyph = layout.glyphIndexForCharacter(at: content)
            guard glyph < layout.numberOfGlyphs else { return }
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let textStart = origin.x + layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).minX
            let size = (storage.attribute(.font, at: content, effectiveRange: nil) as? NSFont)?.pointSize ?? 16
            // Center on the text itself. Extra line height sits above the baseline.
            let center = origin.y + line.minY + layout.location(forGlyphAt: glyph).y - size * 0.35
            let color = storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor ?? .secondaryLabelColor
            if symbol == "☐" || symbol == "☑" {
                let done = symbol == "☑"
                let name = done ? "checkmark.square.fill" : "square"
                let configuration = NSImage.SymbolConfiguration(pointSize: size * 0.95, weight: .regular)
                    .applying(.init(paletteColors: done ? [MarkdownStyle.background, MarkdownPalette.link] : [color]))
                guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
                image.draw(in: NSRect(x: textStart - image.size.width - 7, y: center - image.size.height / 2,
                                      width: image.size.width, height: image.size.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                return
            }
            let side = max(4, size * 0.32)
            let dot = NSRect(x: textStart - size * 0.95, y: center - side / 2, width: side, height: side)
            if symbol == "◦" {
                color.setStroke()
                NSBezierPath(ovalIn: dot.insetBy(dx: 0.5, dy: 0.5)).stroke()
            } else {
                color.setFill()
                (symbol == "▪" ? NSBezierPath(rect: dot.insetBy(dx: 0.4, dy: 0.4)) : NSBezierPath(ovalIn: dot)).fill()
            }
        }
        storage.enumerateAttribute(.markdownHorizontalRule, in: characters) { value, range, _ in
            guard value != nil, range.length > 0 else { return }
            let hrGlyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard hrGlyphs.length > 0 else { return }
            let lineRect = layout.lineFragmentRect(forGlyphAt: hrGlyphs.location, effectiveRange: nil)
            let y = floor(origin.y + lineRect.midY) + 0.5
            NSColor.separatorColor.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1
            path.move(to: NSPoint(x: origin.x + container.lineFragmentPadding, y: y))
            path.line(to: NSPoint(x: origin.x + container.size.width - container.lineFragmentPadding, y: y))
            path.stroke()
        }

        var lastQuoteEnd = -1
        storage.enumerateAttribute(.markdownBlockquote, in: characters) { value, range, _ in
            guard value != nil, range.location >= lastQuoteEnd else { return }
            var fullRange = NSRange(location: 0, length: 0)
            _ = storage.attribute(.markdownBlockquote, at: range.location, longestEffectiveRange: &fullRange, in: entireDocument)
            guard fullRange.length > 0 else { return }
            lastQuoteEnd = fullRange.upperBound
            // A hidden marker's glyph reports the line above it.
            while fullRange.length > 1, storage.attribute(.markdownHidden, at: fullRange.location, effectiveRange: nil) != nil {
                fullRange.location += 1
                fullRange.length -= 1
            }
            let blockGlyphs = layout.glyphRange(forCharacterRange: fullRange, actualCharacterRange: nil)
            guard blockGlyphs.length > 0 else { return }
            let first = layout.lineFragmentRect(forGlyphAt: blockGlyphs.location, effectiveRange: nil)
            let last = layout.lineFragmentRect(forGlyphAt: blockGlyphs.upperBound - 1, effectiveRange: nil)
            MarkdownPalette.quoteBar.setFill()
            let paragraph = storage.attribute(.paragraphStyle, at: fullRange.location, effectiveRange: nil) as? NSParagraphStyle
            let inset = max(0, (paragraph?.headIndent ?? 0) - MarkdownBlockMetrics.quoteIndent)
            let bar = CGRect(x: origin.x + inset, y: origin.y + first.minY + 1, width: 3, height: last.maxY - first.minY - 2)
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        }

        storage.enumerateAttribute(.markdownInlineBackground, in: characters) { value, range, _ in
            guard let fill = value as? NSColor else { return }
            var start = range.location, end = range.upperBound
            while start < end && storage.attribute(.markdownHidden, at: start, effectiveRange: nil) != nil { start += 1 }
            while start < end && storage.attribute(.markdownHidden, at: end - 1, effectiveRange: nil) != nil { end -= 1 }
            guard start < end else { return }
            let run = layout.glyphRange(forCharacterRange: NSRange(location: start, length: end - start), actualCharacterRange: nil)
            fill.setFill()
            layout.enumerateLineFragments(forGlyphRange: run) { _, used, _, fragment, _ in
                let visible = NSIntersectionRange(run, fragment)
                guard visible.length > 0 else { return }
                let line = layout.boundingRect(forGlyphRange: visible, in: container).intersection(used)
                guard line.width > 0, line.height > 2 else { return }
                // Hug the text. The editor's extra line spacing sits above the baseline.
                let font = storage.attribute(.font, at: start, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 16)
                let baseline = origin.y + layout.lineFragmentRect(forGlyphAt: visible.location, effectiveRange: nil).minY
                    + layout.location(forGlyphAt: visible.location).y
                let pad = MarkdownBlockMetrics.chipPadding
                let trailing = NSMaxRange(visible) == NSMaxRange(run) && storage.attribute(.kern, at: end - 1, effectiveRange: nil) != nil
                    ? pad - MarkdownBlockMetrics.chipGap : pad
                let box = NSRect(x: origin.x + line.minX - pad, y: baseline - font.ascender - 1.5,
                                 width: line.width + pad + trailing, height: font.ascender - font.descender + 3)
                let corner = min(4, box.height / 2, box.width / 2)
                NSBezierPath(roundedRect: box, xRadius: corner, yRadius: corner).fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if (delegate as? MarkdownEditorView.Coordinator)?.clickRendered(
            at: convert(event.locationInWindow, from: nil), command: event.modifierFlags.contains(.command)
        ) == true { return }
        if let heading = foldMark(at: convert(event.locationInWindow, from: nil)) {
            (delegate as? MarkdownEditorView.Coordinator)?.toggleFold(ofHeadingAt: heading)
            return
        }
        if toggleTask(at: convert(event.locationInWindow, from: nil)) { return }
        let point = convert(event.locationInWindow, from: nil)
        let command = event.modifierFlags.contains(.command)
        if let run = renderedLink(at: point), event.clickCount == 1,
           event.modifierFlags.isDisjoint(with: [.shift, .option, .control]),
           let action = linkAction(at: characterIndexForInsertion(at: point), near: run, openInNewTab: command) {
            if released(after: event) { action() } else { super.mouseDown(with: event) }
            return
        }
        if event.clickCount == 1, event.modifierFlags.isDisjoint(with: [.shift, .option, .control]),
           let hit = renderedTag(at: point), let controller = (delegate as? MarkdownEditorView.Coordinator)?.parent.controller,
           let onTagClick = controller.onTagClick {
            if released(after: event) { onTagClick(hit.name, self, hit.rect) } else { super.mouseDown(with: event) }
            return
        }
        // While its markup shows, a link is being edited: a plain click places the caret and ⌘ follows it.
        if !isEditable || command,
           let action = linkAction(at: characterIndexForInsertion(at: point), near: nil, openInNewTab: command) {
            action()
            return
        }
        onClearImageSelection?()
        super.mouseDown(with: event)
    }

    /// The styled run under `point` when it is a link with its markup hidden, as it looks when not being edited.
    func renderedLink(at point: NSPoint) -> NSRange? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0, layout.numberOfGlyphs > 0 else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layout.glyphIndex(for: local, in: container)
        guard glyph < layout.numberOfGlyphs,
              layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(local) else { return nil }
        let index = layout.characterIndexForGlyph(at: glyph)
        guard index < storage.length, storage.attribute(.underlineStyle, at: index, effectiveRange: nil) != nil else { return nil }
        var run = NSRange()
        let source = storage.string as NSString
        // The text of a link may go on in the next line.
        let line = source.lineRange(for: NSRange(location: index, length: 0))
        let nearby = NSRange(location: max(0, line.location - 500), length: min(source.length, line.upperBound + 500) - max(0, line.location - 500))
        _ = storage.attribute(.underlineStyle, at: index, longestEffectiveRange: &run, in: nearby)
        var address = NSRange()
        if storage.attribute(.markdownAddress, at: index, longestEffectiveRange: &address, in: nearby) != nil {
            run = address
            // It looks the same while it is being edited.
            let caret = selectedRange()
            let isEdited = isEditable && window?.firstResponder === self && caret.location <= run.upperBound && caret.upperBound >= run.location
            return isEdited ? nil : run
        }
        return storage.attribute(.markdownHidden, at: run.location, effectiveRange: nil) == nil ? nil : run
    }

    private static let tagRegex = try! NSRegularExpression(pattern: WorkspaceLinkParser.tagPattern)

    /// The tag drawn under `point`, unless the caret is in it because it is being typed.
    func renderedTag(at point: NSPoint) -> (name: String, rect: NSRect)? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0, layout.numberOfGlyphs > 0 else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layout.glyphIndex(for: local, in: container)
        guard glyph < layout.numberOfGlyphs else { return nil }
        let index = layout.characterIndexForGlyph(at: glyph)
        let source = storage.string as NSString
        // Code has its own background key, so `#include` in a listing is left alone.
        guard index < source.length, storage.attribute(.markdownInlineBackground, at: index, effectiveRange: nil) != nil,
              storage.attribute(.markdownCodeBlock, at: index, effectiveRange: nil) == nil else { return nil }
        let line = source.lineRange(for: NSRange(location: index, length: 0))
        guard let match = Self.tagRegex.firstMatch(in: storage.string, range: line, containing: index) else { return nil }
        let caret = selectedRange()
        if isEditable, window?.firstResponder === self, caret.length == 0,
           caret.location > match.range.location, caret.location <= match.range.upperBound { return nil }
        var rect = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: match.range, actualCharacterRange: nil), in: container)
        guard rect.contains(local) else { return nil }
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        return (source.substring(with: match.range(at: 1)), rect)
    }

    /// The link to another file drawn under `point`, with the part of it on that line.
    func fileLink(at point: NSPoint) -> (link: MarkdownParsedLink, rect: NSRect)? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0, layout.numberOfGlyphs > 0 else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = layout.characterIndexForGlyph(at: layout.glyphIndex(for: local, in: container))
        guard index < storage.length, storage.attribute(.markdownCodeBlock, at: index, effectiveRange: nil) == nil else { return nil }
        // Only this line is read, because it happens on every move of the pointer.
        let source = storage.string as NSString
        let line = source.lineRange(for: NSRange(location: index, length: 0))
        guard let link = WorkspaceLinkParser.parse(markdown: source.substring(with: line)).links.first(where: {
            NSLocationInRange(index - line.location, NSRange(location: $0.rangeLocation, length: $0.rangeLength))
        }) else { return nil }
        let glyphs = layout.glyphRange(
            forCharacterRange: NSRange(location: line.location + link.rangeLocation, length: link.rangeLength),
            actualCharacterRange: nil
        )
        // A link can wrap. The preview belongs beside the part the pointer is on.
        var found: NSRect?
        layout.enumerateEnclosingRects(
            forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container
        ) { rect, stop in
            guard rect.contains(local) else { return }
            found = rect
            stop.pointee = true
        }
        return found.map { (link, $0.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)) }
    }

    private static let directLink = try! NSRegularExpression(
        pattern: #"\[(?:!\[[^\]\n]*\]\#(MarkdownInlinePattern.destination)|[^\[\]\n]|\#(MarkdownInlinePattern.softBreak)|\[[^\[\]\n]*\])*\]\(\s*(?:<([^<>\n]+)>|((?:[^\s()]|\([^\s()]*\))+))[^)\n]*\)"#, options: .caseInsensitive)

    private func linkAction(at index: Int, near run: NSRange?, openInNewTab: Bool) -> (() -> Void)? {
        guard let onLinkClick else { return nil }
        // The caret position right after the last letter still belongs to the link that was clicked.
        func contains(_ range: NSRange) -> Bool {
            NSLocationInRange(index, range) || (run != nil && index == range.upperBound)
        }
        if let hit = WorkspaceLinkParser.parse(markdown: string).links.first(where: {
            contains(NSRange(location: $0.rangeLocation, length: $0.rangeLength))
        }) {
            return {
                onLinkClick(MarkdownRenderedLinkClick(target: hit.rawTarget, isWikilink: hit.isWikilink, openInNewTab: openInNewTab))
            }
        }
        // The workspace index leaves out web links and same-page anchors.
        let source = string as NSString
        let written = source.length == 0 ? nil : textStorage?.attribute(.markdownAddress, at: min(index, source.length - 1), effectiveRange: nil) as? String
        let linked = run.flatMap { textStorage?.attribute(.markdownAddress, at: $0.location, effectiveRange: nil) as? String }
        let direct = Self.directLink.matches(in: string, range: NSRange(location: 0, length: source.length)).first { contains($0.range) }.map {
            source.substring(with: $0.range(at: 1).location == NSNotFound ? $0.range(at: 2) : $0.range(at: 1))
        }
        guard let target = written ?? linked ?? direct ?? MarkdownReferences(string).links.first(where: { contains($0.range) })?.target else { return nil }
        // An address without a scheme is a note or a place in this one.
        if target.range(of: "^(?:https?://|mailto:)", options: [.regularExpression, .caseInsensitive]) == nil {
            guard URL(string: target)?.scheme == nil else { return nil }
            return { onLinkClick(MarkdownRenderedLinkClick(target: target, isWikilink: false, openInNewTab: openInNewTab)) }
        }
        return URL(string: target).map { url in { NSWorkspace.shared.open(url) } }
    }

    /// Waits for the mouse to come up. False when it is dragged instead, so text in a link can still be selected.
    private func released(after event: NSEvent) -> Bool {
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp { return true }
            if hypot(next.locationInWindow.x - event.locationInWindow.x, next.locationInWindow.y - event.locationInWindow.y) > 3 {
                window?.postEvent(next, atStart: true)
                return false
            }
        }
        return false
    }

    private(set) var movingHorizontally = false

    override func moveRight(_ sender: Any?) {
        movingHorizontally = true
        defer { movingHorizontally = false }
        super.moveRight(sender)
        leaveListMarks()
    }

    override func moveLeft(_ sender: Any?) {
        movingHorizontally = true
        defer { movingHorizontally = false }
        let old = selectedRange().location
        super.moveLeft(sender)
        leaveListMarks(backward: selectedRange().location < old)
    }

    override func moveUp(_ sender: Any?) {
        super.moveUp(sender)
        leaveListMarks()
    }

    override func moveDown(_ sender: Any?) {
        super.moveDown(sender)
        leaveListMarks()
    }

    override func moveToBeginningOfParagraph(_ sender: Any?) {
        super.moveToBeginningOfParagraph(sender)
        leaveListMarks()
    }

    /// The caret can land among a list item's hidden marks, such as `- [ ]`, where typing would break the item.
    /// It goes on to the item's text, or from there back to the line above, so the marks are a single step.
    private func leaveListMarks(backward: Bool = false) {
        let caret = selectedRange(), text = string as NSString
        guard caret.length == 0, let storage = textStorage, caret.location < storage.length,
              storage.attribute(.markdownHidden, at: caret.location, effectiveRange: nil) != nil else { return }
        let line = text.lineRange(for: caret)
        guard let item = MarkdownList(text.substring(with: line)), caret.location < line.location + item.length else { return }
        var location = caret.location
        if backward, line.location > 0 {
            location = VimText(string).line(at: line.location - 1).end
        } else {
            while location < line.location + item.length,
                  storage.attribute(.markdownHidden, at: location, effectiveRange: nil) != nil { location += 1 }
        }
        setSelectedRange(NSRange(location: location, length: 0))
    }

    private func isBehindHiddenLineStart(_ location: Int) -> Bool {
        guard let storage = textStorage, location > 0, location <= storage.length else { return false }
        let text = storage.string as NSString
        var index = location
        while index > 0, storage.attribute(.markdownHidden, at: index - 1, effectiveRange: nil) != nil { index -= 1 }
        return index < location && (index == 0 || text.character(at: index - 1) == 10)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        // Behind hidden marks such as `- `, the glyph before the caret is on the line above. Upstream affinity
        // would draw the caret there.
        var affinity = affinity
        if ranges.count == 1, let caret = ranges.first?.rangeValue, caret.length == 0, isBehindHiddenLineStart(caret.location) {
            affinity = .downstream
        }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        // The numbers lie outside what TextKit redraws for a selection.
        if lineNumbers != .off { setNeedsDisplay(NSRect(x: 0, y: visibleRect.minY, width: textContainerOrigin.x, height: visibleRect.height)) }
    }

    override func keyDown(with event: NSEvent) {
        // In Vim's normal mode the space bar moves the cursor.
        let isCommand = hasVimCommands && vim?.mode != .insert
        if event.keyCode == 49, !isCommand, onQuickLookSelectedImage?() == true {
            return
        }
        super.keyDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if selectedRange().length > 0 {
            onMouseUpWithSelection?()
        }
    }

    override func setSpellingState(_ value: Int, range charRange: NSRange) {
        // AppKit's async background spell checker writes .spellingState here directly,
        // so filter ignored math/code ranges before red underlines are ever drawn.
        if value != 0 && ignoredSpellCheckRanges.contains(where: { NSIntersectionRange($0, charRange).length > 0 }) {
            super.setSpellingState(0, range: charRange)
            return
        }
        super.setSpellingState(value, range: charRange)
    }

    override func vimModeChanged() {
        super.vimModeChanged()
        if let vim, vim.mode != .insert { (delegate as? MarkdownEditorView.Coordinator)?.closeSuggestions() }
    }

    override func endOfInsertion(from start: Int, to end: Int) -> Int {
        (delegate as? MarkdownEditorView.Coordinator)?.math.equation()?.closing(from: start, to: end) ?? end
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)) {
            if ImagePasteboardReader.route(for: .general, focus: .markdownEditor) == .markdownImagePaste {
                return isEditable
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    /// Set while something is typed, as opposed to pasted or changed by a Vim command.
    private(set) var isInsertingText = false

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let wasInserting = isInsertingText
        isInsertingText = true
        defer { isInsertingText = wasInserting }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        let board = NSPasteboard.general
        let route = ImagePasteboardReader.route(for: board, focus: .markdownEditor)
        if isEditable, selectedRange().length > 0, let url = board.string(forType: .string),
           let parsed = URL(string: url), ["https", "http"].contains(parsed.scheme?.lowercased() ?? ""),
           parsed.host != nil, !url.contains(where: { $0.isWhitespace }) {
            let label = (string as NSString).substring(with: selectedRange())
            insertText("[\(label)](<\(parsed.absoluteString)>)", replacementRange: selectedRange())
            return
        }
        guard route == .markdownImagePaste else {
            let files = isEditable && isInsideWorkspace ? attachmentFiles(on: board) : []
            if !files.isEmpty, handleImagePayload(files: files, imageData: nil, insertAt: selectedRange()) { return }
            super.paste(sender)
            return
        }
        if let onPasteImages {
            switch ImagePasteboardReader.read(from: board) {
            case .images(let payloads):
                onPasteImages(payloads, selectedRange(), self)
                return
            case .error(let error):
                onImagePasteError?(error.localizedDescription)
                return
            case .fallthroughToDefault:
                super.paste(sender)
                return
            }
        }
        let files = attachmentFiles(on: board)
        if !files.isEmpty {
            handleImagePayload(files: files, imageData: nil, insertAt: selectedRange())
            return
        }
        if let rawData = pastedImageData(from: board) {
            handleImagePayload(files: [], imageData: rawData, insertAt: selectedRange())
            return
        }
        super.paste(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptsAttachmentDrop(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptsAttachmentDrop(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        acceptsAttachmentDrop(sender.draggingPasteboard) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard isEditable else { return false }
        let board = sender.draggingPasteboard
        guard acceptsAttachmentDrop(board) else { return super.performDragOperation(sender) }
        let files = attachmentFiles(on: board)
        let imageData = files.isEmpty ? pastedImageData(from: board) : nil
        let point = convert(sender.draggingLocation, from: nil)
        let index = min(characterIndexForInsertion(at: point), (string as NSString).length)
        return handleImagePayload(files: files, imageData: imageData, insertAt: NSRange(location: index, length: 0))
    }

    @discardableResult
    private func handleImagePayload(files: [URL], imageData: Data?, insertAt range: NSRange) -> Bool {
        guard isInsideWorkspace else {
            onBlockedImageDropOrPaste?()
            return false
        }
        if let onAsyncImageInsert {
            onAsyncImageInsert(files, imageData, range, self)
            return true
        }
        guard let onImageDrop, let markdown = onImageDrop(files, imageData) else { return false }
        breakUndoCoalescing()
        insertText(markdown, replacementRange: range)
        return true
    }

    private func acceptsAttachmentDrop(_ board: NSPasteboard) -> Bool {
        (onAsyncImageInsert != nil || onImageDrop != nil || !isInsideWorkspace) && (
            !attachmentFiles(on: board).isEmpty ||
            (board.availableType(from: [.fileURL]) == nil && board.availableType(from: [.png, .tiff, .init("public.jpeg")]) != nil)
        )
    }

    private func pastedImageData(from board: NSPasteboard) -> Data? {
        if let png = board.data(forType: .png) { return png }
        if let tiff = board.data(forType: .tiff) ?? NSImage(pasteboard: board)?.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff) {
            return rep.representation(using: .png, properties: [:])
        }
        return nil
    }

    private func attachmentFiles(on board: NSPasteboard) -> [URL] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return files.filter {
            // A folder can't be copied into a note. A package such as a Pages document can.
            let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isApplicationKey])
            return values?.isDirectory != true || (values?.isPackage == true && values?.isApplication != true)
        }
    }
}

private extension NSRegularExpression {
    func firstMatch(in string: String, range: NSRange, containing index: Int) -> NSTextCheckingResult? {
        matches(in: string, range: range).first { NSLocationInRange(index, $0.range) }
    }
}

/// The line at the top of a text view and how far it is scrolled past, so another layout of the same
/// text can show the same place.
public struct EditorScrollPosition: Equatable, Sendable {
    let character: Int
    let offset: CGFloat
}

extension NSTextView {
    public var scrollPosition: EditorScrollPosition? {
        guard let layout = layoutManager, let container = textContainer, layout.numberOfGlyphs > 0 else { return nil }
        let y = visibleRect.minY - textContainerOrigin.y
        let glyph = min(layout.numberOfGlyphs - 1, layout.glyphIndex(for: CGPoint(x: 0, y: max(0, y)), in: container))
        return EditorScrollPosition(
            character: layout.characterIndexForGlyph(at: glyph),
            offset: y - layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
        )
    }

    public func scroll(to position: EditorScrollPosition) {
        guard let layout = layoutManager, let scroll = enclosingScrollView, position.character < (string as NSString).length else { return }
        let glyph = layout.glyphIndexForCharacter(at: position.character)
        guard glyph < layout.numberOfGlyphs else { return }
        let y = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textContainerOrigin.y + position.offset
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y > 0 ? y : scroll.topOrigin.y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

extension NSTextView {
    /// Takes in a change made outside the editor, such as a file another Mac saved through iCloud, without
    /// moving what is being read: the line at the top stays there and the cursor stays in its line.
    /// `insertText` would otherwise scroll to the end of what it inserted, which is the end of the document.
    func keepingPlace(_ replace: () -> Void, restyle: (_ cursor: Int) -> Void = { _ in }) {
        let old = string
        let selection = selectedRange().location
        let scroll = enclosingScrollView
        let top = scroll?.contentView.bounds.minY ?? 0
        let wasAtTop = scroll.map { top <= $0.topOrigin.y + 0.5 } ?? true
        let anchor = scrollPosition.map { (character: $0.character, y: lineTop(at: $0.character)) }
        replace()
        let cursor = Self.location(selection, movedFrom: old, to: string)
        restyle(cursor)
        setSelectedRange(NSRange(location: cursor, length: 0))
        guard let scroll else { return }
        var target = top
        if wasAtTop {
            // Lines added above the first one should show up, not slide in out of sight.
            target = scroll.topOrigin.y
        } else if let anchor {
            target += lineTop(at: Self.location(anchor.character, movedFrom: old, to: string)) - anchor.y
        }
        let clip = scroll.contentView
        let bounds = NSRect(origin: NSPoint(x: clip.bounds.minX, y: target), size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scroll.reflectScrolledClipView(clip)
    }

    private func lineTop(at character: Int) -> CGFloat {
        guard let layout = layoutManager, layout.numberOfGlyphs > 0 else { return 0 }
        let index = min(character, (string as NSString).length)
        let glyph = min(layout.numberOfGlyphs - 1, layout.glyphIndexForCharacter(at: index))
        return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }

    /// Where the place at UTF-16 offset `location` of `old` is in `new`: the same column of the same line,
    /// counting the lines added and removed above it.
    static func location(_ location: Int, movedFrom old: String, to new: String) -> Int {
        let before = old.components(separatedBy: "\n"), after = new.components(separatedBy: "\n")
        var line = 0, column = max(0, location)
        while line < before.count - 1, column > before[line].utf16.count {
            column -= before[line].utf16.count + 1
            line += 1
        }
        // Comparing two long, unrelated texts would stall the window, so those keep the line number.
        if before.count + after.count < 20_000 {
            let changes = after.difference(from: before)
            let removed = Set(changes.removals.map(\.offset)), inserted = Set(changes.insertions.map(\.offset))
            // The nearest line at or above this one that is in both texts tells how far it moved.
            var kept = line
            while kept >= 0, removed.contains(kept) { kept -= 1 }
            var moved = -1
            if kept >= 0 {
                let rank = kept - removed.filter { $0 < kept }.count
                moved = after.indices.lazy.filter { !inserted.contains($0) }.dropFirst(rank).first ?? kept
            }
            line = moved + line - kept
        }
        line = min(max(0, line), after.count - 1)
        let start = after[..<line].reduce(0) { $0 + $1.utf16.count + 1 }
        return start + min(column, after[line].utf16.count)
    }
}

private extension CollectionDifference.Change {
    var offset: Int {
        switch self {
        case .insert(let offset, _, _), .remove(let offset, _, _): offset
        }
    }
}
