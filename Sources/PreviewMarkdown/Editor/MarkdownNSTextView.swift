import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

final class MarkdownNSTextView: NSTextView {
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
    var isolatedUndoManager = UndoManager()
    override var undoManager: UndoManager? { isolatedUndoManager }

    var onPDFLinkHover: ((CGPoint, Bool) -> Void)?
    private var inlineTitleLabel: NSTextField?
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

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let pdfModifierMonitor { NSEvent.removeMonitor(pdfModifierMonitor) }
        pdfModifierMonitor = nil
        guard window != nil else { return }
        pdfModifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if let self, let window, event.window === window {
                let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                onPDFLinkHover?(point, visibleRect.contains(point) && event.modifierFlags.contains(.command))
            }
            return event
        }
    }

    override func mouseMoved(with event: NSEvent) {
        onPDFLinkHover?(convert(event.locationInWindow, from: nil), event.modifierFlags.contains(.command))
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        onPDFLinkHover?(.zero, false)
        super.mouseExited(with: event)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let maxLineWidth: CGFloat = 680
        let targetInsetX = max(28, floor((newSize.width - maxLineWidth) / 2))
        if abs(textContainerInset.width - targetInsetX) > 1 {
            textContainerInset.width = targetInsetX
        }
    }

    func setInlineTitle(_ title: String?) {
        guard inlineTitleLabel?.stringValue != title else { return }
        if let title {
            let label = inlineTitleLabel ?? NSTextField(labelWithString: "")
            if inlineTitleLabel == nil {
                label.font = .systemFont(ofSize: 28, weight: .semibold)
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
        textContainerInset.height = inlineTitleLabel == nil ? 24 : 68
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
        guard let storage = textStorage, storage.length > 0,
              let layout = layoutManager, let container = textContainer else { return }

        let origin = textContainerOrigin
        let radius: CGFloat = 14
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
        func drawBlocks(_ key: NSAttributedString.Key, fill: NSColor) {
            fill.setFill()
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
                let block = CGRect(x: origin.x, y: origin.y + first.minY,
                                   width: container.size.width, height: last.maxY - first.minY)
                    .insetBy(dx: -3, dy: 1)
                NSBezierPath(roundedRect: block, xRadius: radius, yRadius: radius).fill()
            }
        }
        drawBlocks(.markdownCodeBlock, fill: CodeSyntaxHighlighter.codeBlockBackgroundNSColor(isDarkAppearance: isDark))
        drawBlocks(.markdownMathBlock, fill: MarkdownSyntaxHighlighter.mathBackground(isDarkAppearance: isDark))

        let quoteFill = MarkdownSyntaxHighlighter.blockquoteBackground(isDarkAppearance: isDark)
        let quoteBar = MarkdownSyntaxHighlighter.blockquoteAccentBar(isDarkAppearance: isDark)
        var lastQuoteEnd = -1
        storage.enumerateAttribute(.markdownBlockquote, in: characters) { value, range, _ in
            guard value != nil, range.location >= lastQuoteEnd else { return }
            var fullRange = NSRange(location: 0, length: 0)
            _ = storage.attribute(.markdownBlockquote, at: range.location, longestEffectiveRange: &fullRange, in: entireDocument)
            guard fullRange.length > 0 else { return }
            lastQuoteEnd = fullRange.upperBound
            let blockGlyphs = layout.glyphRange(forCharacterRange: fullRange, actualCharacterRange: nil)
            guard blockGlyphs.length > 0 else { return }
            let first = layout.lineFragmentRect(forGlyphAt: blockGlyphs.location, effectiveRange: nil)
            let last = layout.lineFragmentRect(forGlyphAt: blockGlyphs.upperBound - 1, effectiveRange: nil)
            let block = CGRect(x: origin.x, y: origin.y + first.minY,
                               width: container.size.width, height: last.maxY - first.minY)
                .insetBy(dx: -3, dy: 1)
            quoteFill.setFill()
            NSBezierPath(roundedRect: block, xRadius: 8, yRadius: 8).fill()
            quoteBar.setFill()
            let bar = CGRect(x: block.minX, y: block.minY, width: 3.5, height: block.height)
            NSBezierPath(roundedRect: bar, xRadius: 1.75, yRadius: 1.75).fill()
        }

        storage.enumerateAttribute(.markdownInlineBackground, in: characters) { value, range, _ in
            guard let fill = value as? NSColor else { return }
            let run = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            fill.setFill()
            layout.enumerateEnclosingRects(forGlyphRange: run,
                                           withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                           in: container) { line, _ in
                guard line.width > 0, line.height > 2 else { return }
                // The editor's extra line spacing sits above the baseline.
                let box = line.offsetBy(dx: origin.x, dy: origin.y + 2).insetBy(dx: -2.5, dy: 1.5)
                let corner = min(7, box.height / 2, box.width / 2)
                NSBezierPath(roundedRect: box, xRadius: corner, yRadius: corner).fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), let onLinkClick {
            let point = convert(event.locationInWindow, from: nil)
            let charIdx = characterIndexForInsertion(at: point)
            let parsed = WorkspaceLinkParser.parse(markdown: string)
            if let hit = parsed.links.first(where: {
                charIdx >= $0.rangeLocation && charIdx < ($0.rangeLocation + $0.rangeLength)
            }) {
                onLinkClick(MarkdownRenderedLinkClick(
                    target: hit.rawTarget,
                    isWikilink: hit.isWikilink,
                    openInNewTab: true
                ))
                return
            }
        }
        onClearImageSelection?()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49, onQuickLookSelectedImage?() == true {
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

    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        let route = ImagePasteboardReader.route(for: board, focus: .markdownEditor)
        guard route == .markdownImagePaste else {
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
        let files = imageFiles(on: board)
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
        acceptsImageDrop(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptsImageDrop(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        acceptsImageDrop(sender.draggingPasteboard) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        guard acceptsImageDrop(board) else { return super.performDragOperation(sender) }
        let files = imageFiles(on: board)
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

    private func acceptsImageDrop(_ board: NSPasteboard) -> Bool {
        (onAsyncImageInsert != nil || onImageDrop != nil || !isInsideWorkspace) && (
            !imageFiles(on: board).isEmpty ||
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

    private func imageFiles(on board: NSPasteboard) -> [URL] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return files.filter {
            let ext = $0.pathExtension.lowercased()
            return WorkspaceLinkParser.isImageExtension(ext)
                || (UTType(filenameExtension: ext)?.conforms(to: .image) == true)
        }
    }
}
