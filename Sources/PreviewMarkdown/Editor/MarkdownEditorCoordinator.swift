import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

extension MarkdownEditorView {
    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        struct LiveImageEntry {
            let image: MarkdownParsedImage
            let resolvedURL: URL?
            let displaySize: CGSize
            let paragraphRange: NSRange
        }

        var parent: MarkdownEditorView
        var clickMonitor: DocumentClickMonitor?
        weak var textView: NSTextView?
        let highlighter = MarkdownSyntaxHighlighter()
        let autocomplete = MarkdownAutocompleteEngine()
        private var isUpdatingInternally = false
        private var previouslyHighlighted = false
        private var lastColumnWidth: CGFloat?
        var onContentHeightChanged: (() -> Void)?
        var lastIsDarkAppearance: Bool?
        var pdfEmbeds: [MarkdownPDFEmbed] = []
        private var activePDFBlocks: [Int: EmbeddedPDFBlockView] = [:]
        private var pdfBlockViewports: [Int: EmbeddedPDFViewport] = [:]
        private let pdfResolver = MarkdownPDFResolver()
        private let pdfHoverPreview = FileHoverPreview()
        private var liveImages: [LiveImageEntry] = []
        private var activeCardViews: [Int: InlineMarkdownImageCardView] = [:]
        private var selectedSyntaxRange: NSRange?
        nonisolated(unsafe) private var undoObservers: [NSObjectProtocol] = []
        nonisolated(unsafe) private var layoutObservers: [NSObjectProtocol] = []

        init(parent: MarkdownEditorView) {
            self.parent = parent
        }

        deinit {
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
            for token in layoutObservers {
                NotificationCenter.default.removeObserver(token)
            }
        }

        func observeScrollView(_ scrollView: NSScrollView) {
            for token in layoutObservers {
                NotificationCenter.default.removeObserver(token)
            }
            layoutObservers.removeAll()
            scrollView.contentView.postsBoundsChangedNotifications = true
            let boundsToken = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.layoutVisibleImageCards()
                }
            }
            layoutObservers.append(boundsToken)

            if let docView = scrollView.documentView {
                docView.postsFrameChangedNotifications = true
                let frameToken = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: docView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.relayoutLivePreviewHeightsAndCards()
                    }
                }
                layoutObservers.append(frameToken)
            }
        }

        func clearSelectedImage() {
            guard selectedSyntaxRange != nil else { return }
            selectedSyntaxRange = nil
            layoutVisibleImageCards()
        }

        func quickLookSelectedImage() -> Bool {
            guard let selectedSyntaxRange else { return false }
            guard let entry = liveImages.first(where: {
                NSEqualRanges(NSRange(location: $0.image.rangeLocation, length: $0.image.rangeLength), selectedSyntaxRange)
            }), let url = entry.resolvedURL else {
                return false
            }
            InlineImageQuickLookController.shared.preview(url)
            return true
        }

        func observeUndoManager(_ manager: UndoManager) {
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
            undoObservers.removeAll()
            let names: [Notification.Name] = [
                .NSUndoManagerDidOpenUndoGroup,
                .NSUndoManagerDidCloseUndoGroup,
                .NSUndoManagerDidUndoChange,
                .NSUndoManagerDidRedoChange
            ]
            for name in names {
                let token = NotificationCenter.default.addObserver(
                    forName: name,
                    object: manager,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.parent.controller?.onUndoStateChanged?()
                    }
                }
                undoObservers.append(token)
            }
        }

        func tearDown(scrollView: NSScrollView) {
            clickMonitor = nil
            pdfHoverPreview.dismiss()
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
            undoObservers.removeAll()
            for token in layoutObservers {
                NotificationCenter.default.removeObserver(token)
            }
            layoutObservers.removeAll()
            for (_, block) in activePDFBlocks {
                block.stopMonitoring()
                block.removeFromSuperview()
            }
            activePDFBlocks.removeAll()
            clearAllCardViews()
            if let view = scrollView.documentView as? NSTextView {
                view.delegate = nil
                parent.controller?.detachEditor(view)
            }
        }

        func applyHighlighting(to view: NSTextView, cursor: Int) {
            guard let storage = view.textStorage else { return }
            let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            lastIsDarkAppearance = isDark
            // Commit syntax fonts and attachment spacing in one layout pass.
            storage.beginEditing()
            if storage.length <= 200_000 {
                highlighter.applyHighlighting(to: storage, cursorLocation: cursor, isDarkAppearance: isDark,
                                              roundedCodeBlocks: view is MarkdownNSTextView)
                previouslyHighlighted = true
            } else if previouslyHighlighted {
                storage.setAttributes([.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)],
                    range: NSRange(location: 0, length: storage.length))
                previouslyHighlighted = false
            }
            applyLiveImageSpacingAndCards(in: view)
            storage.endEditing()
            onContentHeightChanged?()
            if let layoutManager = view.layoutManager, storage.length > 0 {
                let ignored = highlighter.ignoredSpellCheckRanges(in: storage.string)
                (view as? MarkdownNSTextView)?.ignoredSpellCheckRanges = ignored
                for range in ignored {
                    let clamped = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
                    if clamped.length > 0 {
                        layoutManager.removeTemporaryAttribute(.spellingState, forCharacterRange: clamped)
                    }
                }
            } else {
                (view as? MarkdownNSTextView)?.ignoredSpellCheckRanges = []
            }
        }

        private func relayoutLivePreviewHeightsAndCards() {
            guard let textView, !isUpdatingInternally, textView.bounds.width != lastColumnWidth else { return }
            applyLiveImageSpacingAndCards(in: textView)
        }

        private func applyLiveImageSpacingAndCards(in view: NSTextView) {
            guard let storage = view.textStorage else { return }
            lastColumnWidth = view.bounds.width
            let text = storage.string
            let ns = text as NSString
            let parsed = WorkspaceLinkParser.parse(markdown: text)
            pdfEmbeds = MarkdownPDFEmbed.parse(text, ignoring: parsed.codeBlockRanges)
            pdfResolver.configure(base: parent.noteBaseDirectory, workspace: parent.noteWorkspaceRoot, revision: parent.assetRevision)

            let columnWidth = max(240, min(680, view.bounds.width - view.textContainerInset.width * 2 - 12))
            var nextEntries: [LiveImageEntry] = []
            var spacingByParagraph: [Int: (range: NSRange, height: CGFloat)] = [:]

            let activeImages = parent.livePreviewImages ? parsed.images.filter {
                parent.isInsideWorkspace || (!$0.isWikilink && parent.onResolveImage != nil)
            } : []
            for img in activeImages {
                guard img.rangeLocation < ns.length else { continue }
                let paraRange = ns.paragraphRange(for: NSRange(location: img.rangeLocation, length: 0))
                let resolvedURL: URL?
                let displaySize: CGSize
                if img.isRemote {
                    resolvedURL = nil
                    displaySize = CGSize(width: min(360, columnWidth), height: 42)
                } else if let candidate = parent.onResolveImage?(img.destination, img.isWikilink),
                          let meta = MarkdownImageCache.shared.metadata(at: candidate) {
                    resolvedURL = candidate
                    let req = img.requestedWidthPt.map { CGFloat($0) }
                    displaySize = meta.fittedSize(maxColumnWidth: columnWidth, requestedWidth: req)
                } else {
                    resolvedURL = nil
                    displaySize = CGSize(width: min(340, columnWidth), height: 42)
                }

                nextEntries.append(LiveImageEntry(
                    image: img,
                    resolvedURL: resolvedURL,
                    displaySize: displaySize,
                    paragraphRange: paraRange
                ))
                let existing = spacingByParagraph[paraRange.location]
                spacingByParagraph[paraRange.location] = (paraRange, (existing?.height ?? 0) + displaySize.height + 12)
            }

            liveImages = nextEntries
            storage.beginEditing()
            for embed in pdfEmbeds where !isEditing(embed, in: view) {
                let paragraph = ns.paragraphRange(for: embed.range)
                let old = spacingByParagraph[paragraph.location]?.height ?? 0
                spacingByParagraph[paragraph.location] = (paragraph, old + CGFloat(embed.height) + 10)
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: embed.range)
            }
            for (_, item) in spacingByParagraph {
                guard item.range.location + item.range.length <= storage.length else { continue }
                let existingStyle = storage.attribute(.paragraphStyle, at: item.range.location, effectiveRange: nil) as? NSParagraphStyle
                let mutableStyle = (existingStyle?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                mutableStyle.lineHeightMultiple = 1.35
                mutableStyle.paragraphSpacing = item.height + 6
                storage.addAttribute(.paragraphStyle, value: mutableStyle, range: item.range)
            }
            storage.endEditing()

            DispatchQueue.main.async { [weak self] in
                self?.layoutVisibleImageCards()
            }
        }

        func layoutVisibleImageCards() {
            layoutVisiblePDFBlocks()
            guard let textView, parent.isInsideWorkspace, parent.livePreviewImages, !liveImages.isEmpty,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                clearAllCardViews()
                return
            }

            layoutManager.ensureLayout(for: textContainer)
            let visibleBand = textView.visibleRect.insetBy(dx: 0, dy: -420)
            let origin = textView.textContainerOrigin
            let backingScale = textView.window?.backingScaleFactor ?? 2.0
            let nsLen = (textView.string as NSString).length

            var keptKeys = Set<Int>()
            var paragraphExtraY: [Int: CGFloat] = [:]

            for entry in liveImages {
                let syntaxRange = NSRange(location: entry.image.rangeLocation, length: entry.image.rangeLength)
                guard syntaxRange.location < nsLen else { continue }
                let lineEndChar = max(syntaxRange.location, min(nsLen - 1, entry.paragraphRange.upperBound - 1))
                let glyphRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: syntaxRange.location, length: max(1, lineEndChar - syntaxRange.location + 1)), actualCharacterRange: nil)
                guard glyphRange.length > 0 else { continue }
                var lineRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                lineRect.origin.x += origin.x
                lineRect.origin.y += origin.y

                let yOffset = paragraphExtraY[entry.paragraphRange.location, default: 6]
                let cardFrame = CGRect(
                    x: origin.x + textContainer.lineFragmentPadding,
                    y: lineRect.maxY + yOffset,
                    width: entry.displaySize.width,
                    height: entry.displaySize.height
                )
                paragraphExtraY[entry.paragraphRange.location] = yOffset + entry.displaySize.height + 10

                guard cardFrame.intersects(visibleBand) else { continue }
                let cardKey = entry.image.rangeLocation
                keptKeys.insert(cardKey)

                let cardView: InlineMarkdownImageCardView
                if let existing = activeCardViews[cardKey] {
                    cardView = existing
                } else {
                    cardView = InlineMarkdownImageCardView(frame: cardFrame)
                    activeCardViews[cardKey] = cardView
                    textView.addSubview(cardView)
                }
                cardView.frame = cardFrame
                cardView.onSelectCard = { [weak self, weak textView] _, range in
                    self?.selectedSyntaxRange = range
                    if let textView {
                        textView.window?.makeFirstResponder(textView)
                    }
                    self?.layoutVisibleImageCards()
                }
                cardView.onContextAction = { [weak self, weak textView] action in
                    switch action {
                    case .openInNewTab(let url):
                        self?.parent.onImageAction?(.openInNewTab(url))
                    case .revealInFinder(let url):
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    case .copyPath(let url):
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.path, forType: .string)
                    case .selectSourceRange(let range):
                        if let textView {
                            let safe = NSIntersectionRange(range, NSRange(location: 0, length: (textView.string as NSString).length))
                            textView.window?.makeFirstResponder(textView)
                            textView.setSelectedRange(safe)
                            textView.scrollRangeToVisible(safe)
                        }
                    }
                }
                let isSelected = selectedSyntaxRange.map { NSEqualRanges($0, syntaxRange) } ?? false
                let missingName = URL(fileURLWithPath: entry.image.destination).lastPathComponent
                cardView.configure(
                    resolvedURL: entry.resolvedURL,
                    missingLabel: missingName,
                    isBlockedRemote: entry.image.isRemote && !parent.loadRemoteImages,
                    syntaxRange: syntaxRange,
                    displaySize: entry.displaySize,
                    isSelected: isSelected,
                    backingScale: backingScale
                )
            }

            for key in Array(activeCardViews.keys) where !keptKeys.contains(key) {
                activeCardViews[key]?.prepareForReuse()
                activeCardViews[key]?.removeFromSuperview()
                activeCardViews.removeValue(forKey: key)
            }
        }

        private func isEditing(_ embed: MarkdownPDFEmbed, in view: NSTextView) -> Bool {
            let text = view.string as NSString
            guard embed.range.upperBound <= text.length else { return false }
            let paragraph = text.lineRange(for: embed.range)
            let selection = view.selectedRange()
            return NSLocationInRange(selection.location, paragraph)
                || (selection.location == text.length && paragraph.upperBound == text.length && !view.string.hasSuffix("\n"))
                || NSIntersectionRange(selection, paragraph).length > 0
        }

        func hoverPDFLink(at point: CGPoint, command: Bool) {
            guard command, let view = textView,
                  let embed = pdfEmbeds.first(where: { NSLocationInRange(view.characterIndexForInsertion(at: point), $0.range) && isEditing($0, in: view) }),
                  let url = pdfResolver.resolve(embed), let layout = view.layoutManager, let container = view.textContainer else {
                pdfHoverPreview.dismissIfOutsideTrackingZone()
                return
            }
            let glyphs = layout.glyphRange(forCharacterRange: embed.range, actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            if rect.contains(point) { pdfHoverPreview.show(url, relativeTo: rect, in: view) }
            else { pdfHoverPreview.dismissIfOutsideTrackingZone() }
        }

        private func layoutVisiblePDFBlocks() {
            guard let view = textView, let layout = view.layoutManager, let container = view.textContainer else { return }
            let text = view.string as NSString
            let origin = view.textContainerOrigin
            let viewport = view.visibleRect
            let band = viewport.insetBy(dx: 0, dy: -200)
            var placements: [(Int, MarkdownPDFEmbed, CGRect)] = []
            var paragraphOffsets: [Int: CGFloat] = [:]
            layout.ensureLayout(for: container)
            for (index, embed) in pdfEmbeds.enumerated() where !isEditing(embed, in: view) {
                guard embed.range.upperBound <= text.length else { continue }
                let paragraph = text.paragraphRange(for: embed.range)
                let glyphs = layout.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
                guard glyphs.length > 0 else { continue }
                let lastLine = layout.lineFragmentUsedRect(forGlyphAt: glyphs.upperBound - 1, effectiveRange: nil)
                let imageHeight = liveImages.filter { $0.paragraphRange.location == paragraph.location }
                    .reduce(CGFloat.zero) { $0 + $1.displaySize.height + 12 }
                let offset = paragraphOffsets[paragraph.location] ?? (imageHeight + 4)
                let frame = CGRect(x: origin.x, y: origin.y + lastLine.maxY + offset,
                                   width: container.size.width, height: CGFloat(embed.height))
                paragraphOffsets[paragraph.location] = offset + CGFloat(embed.height) + 10
                if frame.intersects(band) { placements.append((index, embed, frame)) }
            }

            let nearest = placements.sorted { abs($0.2.midY - viewport.midY) < abs($1.2.midY - viewport.midY) }.prefix(5)
            let keys = Set(nearest.map { $0.0 })
            for key in Array(activePDFBlocks.keys) where !keys.contains(key) {
                if let block = activePDFBlocks.removeValue(forKey: key) {
                    pdfBlockViewports[key] = block.viewport()
                    block.removeFromSuperview()
                }
            }
            for (key, embed, frame) in nearest {
                let block: EmbeddedPDFBlockView
                if let existing = activePDFBlocks[key] {
                    block = existing
                } else {
                    block = EmbeddedPDFBlockView(frame: frame)
                    activePDFBlocks[key] = block
                    view.addSubview(block)
                }
                if block.frame != frame { block.frame = frame }
                block.configure(embed, url: pdfResolver.resolve(embed))
                if let viewport = pdfBlockViewports.removeValue(forKey: key) { block.restore(viewport) }
                block.onOpen = { [weak self] url in self?.parent.onImageAction?(.openInNewTab(url)) }
                block.onEditSource = { [weak view] embed in
                    guard let view else { return }
                    let length = (view.string as NSString).length
                    guard embed.range.location != NSNotFound,
                          embed.range.location >= 0,
                          embed.range.upperBound <= length else { return }
                    view.window?.makeFirstResponder(view)
                    view.setSelectedRange(embed.range)
                    view.scrollRangeToVisible(embed.range)
                }
                block.onResize = { [weak view] embed, height in
                    guard let view else { return }
                    let currentLength = (view.string as NSString).length
                    guard embed.range.location != NSNotFound,
                          embed.range.location >= 0,
                          embed.range.upperBound <= currentLength,
                          (view.string as NSString).substring(with: embed.range) == embed.source else { return }
                    view.insertText(embed.resizing(to: height), replacementRange: embed.range)
                    let text = view.string as NSString
                    let safeLoc = min(max(0, embed.range.location), text.length)
                    let line = text.lineRange(for: NSRange(location: safeLoc, length: 0))
                    if line.upperBound < text.length {
                        view.setSelectedRange(NSRange(location: line.upperBound, length: 0))
                    } else if line.location > 0 {
                        view.setSelectedRange(NSRange(location: line.location - 1, length: 0))
                    }
                }
            }
        }

        private func clearAllCardViews() {
            for (_, view) in activeCardViews {
                view.prepareForReuse()
                view.removeFromSuperview()
            }
            activeCardViews.removeAll()
        }

        public func textDidEndEditing(_ notification: Notification) {
            parent.controller?.onEditingEnded?()
        }

        public func textDidChange(_ notification: Notification) {
            guard !isUpdatingInternally, let textView else { return }
            // Never clobber marked text attributes or reset selection mid-IME / dead-key composition
            // (e.g. backtick dead key on German and other international keyboards).
            if textView.hasMarkedText() {
                return
            }
            isUpdatingInternally = true
            defer { isUpdatingInternally = false }

            let updated = textView.string
            if !parent.text.utf16.elementsEqual(updated.utf16) {
                parent.text = updated
            }
            let selected = textView.selectedRange()
            applyHighlighting(to: textView, cursor: selected.location)
            textView.setSelectedRange(selected)

            let match = autocomplete.completions(
                in: updated,
                cursorUTF16Offset: selected.location,
                workspaceFileNames: parent.workspaceFileNames
            )
            parent.onCompletionMatchChanged?(match)
            parent.controller?.onUndoStateChanged?()
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdatingInternally, let textView, !textView.hasMarkedText() else { return }
            isUpdatingInternally = true
            defer { isUpdatingInternally = false }
            let selected = textView.selectedRange()
            applyHighlighting(to: textView, cursor: selected.location)
            textView.setSelectedRange(selected)
        }

        public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if !textView.hasMarkedText(), commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let cursor = textView.selectedRange().location
                if let continuation = autocomplete.continuationForNewline(in: textView.string, cursorUTF16Offset: cursor) {
                    textView.insertText(continuation.insertText, replacementRange: continuation.replaceRange)
                    return true
                }
            }
            return false
        }

        public func textView(
            _ textView: NSTextView,
            didCheckTextIn range: NSRange,
            types checkingTypes: NSTextCheckingTypes,
            options: [NSSpellChecker.OptionKey: Any] = [:],
            results: [NSTextCheckingResult],
            orthography: NSOrthography,
            wordCount: Int
        ) -> [NSTextCheckingResult] {
            guard !results.isEmpty else { return results }
            let ignored = highlighter.ignoredSpellCheckRanges(in: textView.string)
            guard !ignored.isEmpty else { return results }
            return results.filter { result in
                guard result.resultType == .spelling
                        || result.resultType == .grammar
                        || result.resultType == .correction else {
                    return true
                }
                return !ignored.contains { NSIntersectionRange($0, result.range).length > 0 }
            }
        }

        public func textView(
            _ textView: NSTextView,
            shouldChangeTextIn affectedCharRange: NSRange,
            replacementString: String?
        ) -> Bool {
            guard textView.undoManager?.isUndoing != true, textView.undoManager?.isRedoing != true,
                  !textView.hasMarkedText() else { return true }
            if replacementString == " " || replacementString == "\n" {
                textView.breakUndoCoalescing()
            }
            guard let replacement = replacementString,
                  affectedCharRange.length == 0,
                  replacement.count == 1,
                  let closing = autocomplete.autoPairClosing(for: replacement) else {
                return true
            }
            // Insert both delimiters and place the caret between them.
            textView.insertText("\(replacement)\(closing)", replacementRange: affectedCharRange)
            textView.setSelectedRange(NSRange(location: affectedCharRange.location + 1, length: 0))
            return false
        }
    }
}
