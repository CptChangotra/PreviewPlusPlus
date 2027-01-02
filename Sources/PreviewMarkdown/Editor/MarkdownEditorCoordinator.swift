import AppKit
import NaturalLanguage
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

        struct LiveTableEntry {
            let table: MarkdownParsedTable
            let layout: MarkdownTableLayout
        }

        var parent: MarkdownEditorView
        var clickMonitor: DocumentClickMonitor?
        weak var textView: NSTextView?
        let liveRenderer = MarkdownLiveRenderer()
        var placements: [Placement] = []
        var folds: [Int: Bool] = [:]
        /// Every `<details>`, and every quote that is drawn. Each is one whole, so nothing inside gets a view of its own.
        var disclosures: [NSRange] = []
        let highlighter = MarkdownSyntaxHighlighter()
        let autocomplete = MarkdownAutocompleteEngine()
        private(set) lazy var math = MathAssist(self)
        private(set) lazy var completion = CompletionAssist(self)
        private var isUpdatingInternally = false
        private var previouslyHighlighted = false
        private var lastSource = ""
        private var cachedTokens: [MarkdownToken] = []
        private var mediaSource: String?
        private var parsedMedia: MarkdownDocumentParseResult?
        /// Pictures written as `<img>` outside the HTML that is drawn as a whole.
        private var htmlImages: [MarkdownParsedImage] = []
        private(set) var parsedTables: [MarkdownParsedTable] = []
        private var pendingEdit: (range: NSRange, replacement: String)?
        private var lastSelection: NSRange?
        private var lastStyle: MarkdownStyle?
        private var lastColumnWidth: CGFloat?
        private var tableLayouts: [String: MarkdownTableLayout] = [:]
        private var tableWidth: CGFloat = 0
        private var tableDark = false
        var onContentHeightChanged: (() -> Void)?
        var lastIsDarkAppearance: Bool?
        var pdfEmbeds: [MarkdownPDFEmbed] = []
        private var activePDFBlocks: [Int: EmbeddedPDFBlockView] = [:]
        private var pdfBlockViewports: [Int: EmbeddedPDFViewport] = [:]
        private(set) var fileEmbeds: [MarkdownFileEmbed] = []
        var mediaBlocks: [Int: EmbeddedMediaView] = [:]
        /// Where the headings start whose text is folded away.
        var foldedHeadings: Set<Int> = []
        var foldedRanges: [NSRange] = []
        private let pdfResolver = MarkdownPDFResolver()
        private let hoverPreview = FileHoverPreview()
        private var liveImages: [LiveImageEntry] = []
        private var activeCardViews: [Int: InlineMarkdownImageCardView] = [:]
        private(set) var liveTables: [LiveTableEntry] = []
        private(set) var activeTableViews: [Int: InlineMarkdownTableView] = [:]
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
            ) { [weak self, weak scrollView] _ in
                MainActor.assumeIsolated {
                    (scrollView?.documentView as? MarkdownSplitContentView)?.syncPreview()
                    self?.layoutVisibleImageCards()
                    self?.math.reposition()
                    self?.completion.reposition()
                }
            }
            layoutObservers.append(boundsToken)

            if let docView = scrollView.documentView as? NSTextView {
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
                        guard let self else { return }
                        // Unfocused AppKit editors may restore storage without sending
                        // textDidChange. Publish the final value before autosave runs.
                        if (name == .NSUndoManagerDidUndoChange || name == .NSUndoManagerDidRedoChange),
                           let view = self.textView, view.delegate === self,
                           !self.parent.text.utf16.elementsEqual(view.string.utf16) {
                            self.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
                        }
                        self.parent.controller?.onUndoStateChanged?()
                    }
                }
                undoObservers.append(token)
            }
        }

        /// Stops everything that only matters on screen; the styled text and its layout stay.
        func suspend() {
            stopObserving()
            closeSuggestions()
            for (key, block) in activePDFBlocks {
                pdfBlockViewports[key] = block.viewport()
                block.stopMonitoring()
                block.removeFromSuperview()
            }
            activePDFBlocks.removeAll()
            removeMediaBlocks()
            selectedSyntaxRange = nil
            liveRenderer.suspend()
            if let view = textView as? MarkdownNSTextView {
                view.delegate = nil
                view.onImageDrop = nil
                view.onAsyncImageInsert = nil
                view.onPasteImages = nil
                view.onImagePasteError = nil
                view.onBlockedImageDropOrPaste = nil
                view.onLinkClick = nil
                view.setInlineTitle(parent.inlineTitle, size: parent.style.size)
            }
            parent = parent.detached()
        }

        var headingTokens: [MarkdownToken] {
            cachedTokens.filter { [.heading1, .heading2, .heading3OrMore].contains($0.kind) }.sorted { $0.range.location < $1.range.location }
        }

        /// How much room the pictures and PDFs take below their paragraph.
        func heightOfPicturesAndPDFs(below paragraph: NSRange, in view: NSTextView) -> CGFloat {
            liveImages.filter { $0.paragraphRange.location == paragraph.location }.reduce(0) { $0 + $1.displaySize.height + 12 }
                + pdfEmbeds.filter { NSLocationInRange($0.range.location, paragraph) }.reduce(0) { $0 + CGFloat($1.height) + 10 }
        }

        /// Code and links, where a dollar sign is only a dollar sign.
        var rangesWithoutMath: [NSRange] {
            // Very long notes have no tokens.
            guard !cachedTokens.isEmpty else { return parsedMedia?.codeBlockRanges ?? [] }
            var ranges = cachedTokens.compactMap { [.fencedCodeBlock, .inlineCode, .link, .wikilink].contains($0.kind) ? $0.range : nil }
            if let yaml = MarkdownFrontMatter.range(in: lastSource) { ranges.append(yaml) }
            return ranges
        }

        /// The text can change behind a parked editor, for example when the file is reloaded.
        var isStyled: Bool {
            guard let textView, let storage = textView.textStorage else { return false }
            return storage.length > stylingLimit(textView) || lastSource.utf16.elementsEqual(storage.string.utf16)
        }

        private func stopObserving() {
            clickMonitor = nil
            hoverPreview.dismiss()
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
            undoObservers.removeAll()
            for token in layoutObservers {
                NotificationCenter.default.removeObserver(token)
            }
            layoutObservers.removeAll()
        }

        func tearDown(scrollView: NSScrollView) {
            stopObserving()
            closeSuggestions()
            for (_, block) in activePDFBlocks {
                block.stopMonitoring()
                block.removeFromSuperview()
            }
            activePDFBlocks.removeAll()
            removeMediaBlocks()
            clearAllTableViews()
            clearAllCardViews()
            if let view = scrollView.documentView as? NSTextView {
                view.delegate = nil
                parent.controller?.detachEditor(view)
            }
        }

        /// Each key press styles the note again, so a very long one is plain text while it is written. Reading styles it once.
        func stylingLimit(_ view: NSTextView) -> Int { view.isEditable ? 200_000 : 1_000_000 }

        func applyHighlighting(to view: NSTextView, cursor: Int) {
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                styleDocument(view, cursor: cursor)
            }
        }

        private func styleDocument(_ view: NSTextView, cursor: Int) {
            guard let storage = view.textStorage else { return }
            let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            lastIsDarkAppearance = isDark
            // Commit syntax fonts and attachment spacing in one layout pass.
            storage.beginEditing()
            if storage.length <= stylingLimit(view) {
                if !lastSource.utf16.elementsEqual(storage.string.utf16) {
                    moveFolds(from: lastSource, to: storage.string)
                    lastSource = storage.string
                    cachedTokens = highlighter.tokenize(lastSource)
                }
                let tokens = cachedTokens
                lastSelection = view.selectedRanges.count == 1 ? view.selectedRange() : nil
                highlighter.applyHighlighting(
                    to: storage,
                    baseFont: parent.highlightMode == .livePreview ? parent.style.font : .monospacedSystemFont(ofSize: 14, weight: .regular),
                    cursorLocation: view.isEditable ? cursor : -1,
                    selectedRange: view.isEditable ? view.selectedRange() : NSRange(location: NSNotFound, length: 0),
                    otherSelections: view.isEditable ? view.selectedRanges.dropFirst().map(\.rangeValue) : [],
                    isDarkAppearance: isDark,
                    roundedCodeBlocks: view is MarkdownNSTextView && parent.highlightMode == .livePreview,
                    mode: parent.highlightMode, parsedTokens: tokens
                )
                updateFolds(in: storage, selection: view.selectedRange())
                updateMedia(in: storage.string)
                prepareLiveElements(view, tokens: tokens, dark: isDark)
                math.markGaps(in: storage)
                previouslyHighlighted = true
            } else if previouslyHighlighted {
                lastSource = ""
                cachedTokens.removeAll()
                placements.removeAll()
                disclosures.removeAll()
                foldedHeadings.removeAll()
                foldedRanges.removeAll()
                lastSelection = nil
                storage.setAttributes([.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)],
                    range: NSRange(location: 0, length: storage.length))
                previouslyHighlighted = false
            }
            if lastStyle != parent.style {
                tableLayouts.removeAll()
                lastStyle = parent.style
            }
            applyLiveImageSpacingAndCards(in: view)
            if !view.isEditable, !parent.keepsBlankLines, parent.highlightMode == .livePreview, storage.length <= stylingLimit(view) {
                compactBlankLines(in: storage)
            }
            storage.endEditing()
            // Never let newly typed text inherit a collapsed 1 pt / clear delimiter style.
            let typingFont = view.typingAttributes[.font] as? NSFont
            let typingFG = view.typingAttributes[.foregroundColor] as? NSColor
            if (typingFont?.pointSize ?? 14) <= 2 || typingFG == .clear {
                let para = NSMutableParagraphStyle()
                para.lineHeightMultiple = 1.35
                view.typingAttributes = [
                    .font: parent.style.font,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: para
                ]
            }
            onContentHeightChanged?()
            if parent.style.spelling || view.isContinuousSpellCheckingEnabled, let layoutManager = view.layoutManager, storage.length > 0 {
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

        func relayoutLivePreviewHeightsAndCards() {
            guard let textView, !isUpdatingInternally, textView.bounds.width != lastColumnWidth else { return }
            if placements.contains(where: { $0.key.width != 0 }) {
                applyHighlighting(to: textView, cursor: textView.selectedRange().location)
            } else {
                applyLiveImageSpacingAndCards(in: textView)
            }
        }

        private func updateMedia(in text: String) {
            if mediaSource?.utf16.elementsEqual(text.utf16) != true {
                mediaSource = text
                let media = WorkspaceLinkParser.parse(markdown: text)
                parsedMedia = media
                htmlImages = MarkdownInlineHTML.images(in: text, tags: cachedTokens.filter { $0.kind == .htmlTag }.map(\.range))
                pdfEmbeds = MarkdownPDFEmbed.parse(text, ignoring: media.codeBlockRanges)
                fileEmbeds = MarkdownFileEmbed.parse(text, ignoring: media.codeBlockRanges)
                parsedTables = text.contains("|") ? MarkdownParsedTable.parse(markdown: text) : []
            }
        }

        private func applyLiveImageSpacingAndCards(in view: NSTextView) {
            guard let storage = view.textStorage else { return }
            lastColumnWidth = view.bounds.width
            let text = storage.string
            let ns = text as NSString
            if storage.length > stylingLimit(view) { updateMedia(in: text) }
            guard let parsed = parsedMedia else { return }
            pdfResolver.configure(base: parent.noteBaseDirectory, workspace: parent.noteWorkspaceRoot, revision: parent.assetRevision)

            let columnWidth = max(100, view.bounds.width - view.textContainerInset.width * 2)
            var nextEntries: [LiveImageEntry] = []
            var spacingByParagraph: [Int: (range: NSRange, height: CGFloat)] = [:]

            let showInlineMedia = parent.highlightMode == .livePreview
            let activeImages = (showInlineMedia && parent.livePreviewImages) ? (parsed.images.filter { !$0.rawSyntax.hasPrefix("<") } + (parent.renderHTML ? htmlImages : [])).filter {
                parent.isInsideWorkspace || (!$0.isWikilink && parent.onResolveImage != nil)
            } : []
            for img in activeImages {
                guard img.rangeLocation < ns.length, !isFolded(NSRange(location: img.rangeLocation, length: img.rangeLength)) else { continue }
                if view.isEditable && view.selectedRanges.contains(where: {
                    $0.rangeValue.location <= img.rangeLocation + img.rangeLength && $0.rangeValue.upperBound >= img.rangeLocation
                }) { continue }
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
            let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let availableTableWidth: CGFloat
            if let container = view.textContainer, container.size.width > 40 {
                availableTableWidth = max(160, container.size.width - container.lineFragmentPadding * 2)
            } else {
                availableTableWidth = max(160, columnWidth)
            }

            var nextTables: [LiveTableEntry] = []
            if showInlineMedia {
                if availableTableWidth != tableWidth || tableDark != isDark {
                    tableLayouts.removeAll()
                    tableWidth = availableTableWidth
                    tableDark = isDark
                }
                var current: [String: MarkdownTableLayout] = [:]
                for table in parsedTables where !isFolded(table.range) {
                    let key = ns.substring(with: table.range)
                    let known = (current[key] ?? tableLayouts[key]).flatMap { layout in
                        // Measure again once any of its formulas has arrived.
                        layout.pendingMath.allSatisfy { liveRenderer.value(for: $0) == nil } ? layout : nil
                    }
                    let layout = known ?? MarkdownTableLayout.measure(
                        table: table, availableWidth: availableTableWidth, isDark: isDark, style: parent.style, renderer: liveRenderer
                    )
                    current[key] = layout
                    nextTables.append(LiveTableEntry(table: table, layout: layout))
                }
                tableLayouts = current
            }
            liveTables = nextTables
            if !showInlineMedia {
                clearAllTableViews()
            } else {
                for entry in nextTables where isEditing(entry.table, in: view) {
                    if let existing = activeTableViews.removeValue(forKey: entry.table.range.location) {
                        existing.removeFromSuperview()
                    }
                }
            }

            storage.beginEditing()
            if showInlineMedia {
                for entry in liveImages {
                    let range = NSRange(location: entry.image.rangeLocation, length: entry.image.rangeLength)
                    storage.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
                    // A long tag would leave a gap in front of the text beside it.
                    let line = ns.substring(with: ns.lineRange(for: range)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if entry.image.rawSyntax.hasPrefix("<"), line != entry.image.rawSyntax {
                        storage.addAttribute(.markdownHidden, value: true, range: range)
                    }
                }
                for embed in pdfEmbeds where !isFolded(embed.range) && !isEditing(embed.range, in: view) {
                    let paragraph = ns.paragraphRange(for: embed.range)
                    let old = spacingByParagraph[paragraph.location]?.height ?? 0
                    spacingByParagraph[paragraph.location] = (paragraph, old + CGFloat(embed.height) + 10)
                    storage.addAttribute(.foregroundColor, value: NSColor.clear, range: embed.range)
                }

                for (embed, _) in shownMedia(in: view) {
                    let paragraph = ns.paragraphRange(for: embed.range)
                    let old = spacingByParagraph[paragraph.location]?.height ?? 0
                    spacingByParagraph[paragraph.location] = (paragraph, old + EmbeddedMediaView.height(of: embed.kind, width: columnWidth) + 10)
                    storage.addAttribute(.foregroundColor, value: NSColor.clear, range: embed.range)
                    storage.removeAttribute(.underlineStyle, range: embed.range)
                }

                // Entering any row exposes every cell, including inline delimiters
                // and math in other rows. No rendered overlay may obscure the source.
                for entry in nextTables where isEditing(entry.table, in: view) {
                    styleSource(entry.table.range, in: storage, inline: false)
                }
                let hiddenTableFont = NSFont.systemFont(ofSize: 1)
                let collapsedLineStyle = NSMutableParagraphStyle()
                collapsedLineStyle.minimumLineHeight = 0
                collapsedLineStyle.maximumLineHeight = 1
                collapsedLineStyle.lineHeightMultiple = 1.0
                collapsedLineStyle.lineSpacing = 0
                collapsedLineStyle.paragraphSpacing = 0
                collapsedLineStyle.paragraphSpacingBefore = 0

                for entry in nextTables where !isEditing(entry.table, in: view) {
                    let lineCount = entry.table.lineRanges.count
                    for (idx, lineRange) in entry.table.lineRanges.enumerated() {
                        guard lineRange.upperBound <= storage.length else { continue }
                        let style: NSMutableParagraphStyle
                        if idx == lineCount - 1 {
                            style = NSMutableParagraphStyle()
                            style.minimumLineHeight = 0
                            style.maximumLineHeight = 1
                            style.lineHeightMultiple = 1.0
                            style.lineSpacing = 0
                            style.paragraphSpacing = entry.layout.totalSize.height + 12
                            style.paragraphSpacingBefore = 0
                        } else {
                            style = collapsedLineStyle
                        }
                        storage.setAttributes([
                            .font: hiddenTableFont,
                            .foregroundColor: NSColor.clear,
                            .paragraphStyle: style
                        ], range: lineRange)
                    }
                }
            }
            for (_, item) in spacingByParagraph {
                guard item.range.location + item.range.length <= storage.length else { continue }
                let existingStyle = storage.attribute(.paragraphStyle, at: item.range.location, effectiveRange: nil) as? NSParagraphStyle
                let mutableStyle = (existingStyle?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                mutableStyle.lineHeightMultiple = 1.35
                mutableStyle.paragraphSpacing = item.height + 6
                storage.addAttribute(.paragraphStyle, value: mutableStyle, range: item.range)
            }
            hideFoldedText(in: storage)
            storage.endEditing()

            DispatchQueue.main.async { [weak self] in
                self?.layoutVisibleImageCards()
            }
        }

        func layoutVisibleImageCards() {
            guard parent.highlightMode == .livePreview else {
                clearAllCardViews()
                clearAllTableViews()
                for (_, block) in activePDFBlocks {
                    block.stopMonitoring()
                    block.removeFromSuperview()
                }
                activePDFBlocks.removeAll()
                removeMediaBlocks()
                return
            }
            if let textView { renderVisibleElements(in: textView) }
            layoutVisiblePDFBlocks()
            layoutMediaBlocks()
            layoutVisibleTables()
            guard let textView, parent.livePreviewImages, !liveImages.isEmpty,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                clearAllCardViews()
                return
            }

            let visibleBand = textView.visibleRect.insetBy(dx: 0, dy: -2 * textView.visibleRect.height)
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

        func isEditing(_ embed: NSRange, in view: NSTextView) -> Bool {
            guard view.isEditable else { return false }
            let text = view.string as NSString
            guard embed.upperBound <= text.length else { return false }
            let paragraph = text.lineRange(for: embed)
            let selection = view.selectedRange()
            return NSLocationInRange(selection.location, paragraph)
                || (selection.location == text.length && paragraph.upperBound == text.length && !view.string.hasSuffix("\n"))
                || NSIntersectionRange(selection, paragraph).length > 0
        }

        func hoverLink(at point: CGPoint, command: Bool) {
            if command, let view = textView, let (url, rect) = linkedFile(at: point) {
                hoverPreview.show(url, relativeTo: rect, in: view)
            } else {
                hoverPreview.dismissIfOutsideTrackingZone()
            }
        }

        /// The file the link under `point` leads to, and where that link is drawn.
        func linkedFile(at point: CGPoint) -> (url: URL, rect: CGRect)? {
            guard let view = textView else { return nil }
            if let pdf = pdfLink(at: point, in: view) { return pdf }
            guard let resolve = parent.resolveLinkMeta, let hit = (view as? MarkdownNSTextView)?.fileLink(at: point),
                  let url = resolve(hit.link.rawTarget, hit.link.isWikilink).url else { return nil }
            return (url, hit.rect)
        }

        private func pdfLink(at point: CGPoint, in view: NSTextView) -> (URL, CGRect)? {
            guard let embed = pdfEmbeds.first(where: { NSLocationInRange(view.characterIndexForInsertion(at: point), $0.range) && isEditing($0.range, in: view) }),
                  let url = pdfResolver.resolve(embed), let layout = view.layoutManager, let container = view.textContainer else { return nil }
            let glyphs = layout.glyphRange(forCharacterRange: embed.range, actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            return rect.contains(point) ? (url, rect) : nil
        }

        private func layoutVisiblePDFBlocks() {
            guard let view = textView, let layout = view.layoutManager, let container = view.textContainer else { return }
            let text = view.string as NSString
            let origin = view.textContainerOrigin
            let viewport = view.visibleRect
            let band = viewport.insetBy(dx: 0, dy: -200)
            var placements: [(Int, MarkdownPDFEmbed, CGRect)] = []
            var paragraphOffsets: [Int: CGFloat] = [:]
            for (index, embed) in pdfEmbeds.enumerated() where !isFolded(embed.range) && !isEditing(embed.range, in: view) {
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
                    guard let view, view.isEditable else { return }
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

        private func isEditing(_ table: MarkdownParsedTable, in view: NSTextView) -> Bool {
            view.isEditable && view.selectedRanges.contains {
                $0.rangeValue.location <= table.range.upperBound && $0.rangeValue.upperBound >= table.range.location
            }
        }

        private func layoutVisibleTables() {
            guard let textView, parent.highlightMode == .livePreview, !liveTables.isEmpty,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                clearAllTableViews()
                return
            }

            let visibleBand = textView.visibleRect.insetBy(dx: 0, dy: -2 * textView.visibleRect.height)
            let origin = textView.textContainerOrigin
            let isDark = textView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let nsLen = (textView.string as NSString).length
            let containerTableWidth = max(160, textContainer.size.width - textContainer.lineFragmentPadding * 2)
            var keptKeys = Set<Int>()

            for entry in liveTables where !isEditing(entry.table, in: textView) {
                guard let firstLineRange = entry.table.lineRanges.first,
                      firstLineRange.location < nsLen else { continue }
                let clamped = NSIntersectionRange(firstLineRange, NSRange(location: 0, length: nsLen))
                let glyphs = layoutManager.glyphRange(forCharacterRange: clamped, actualCharacterRange: nil)
                guard glyphs.length > 0 else { continue }
                let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
                let frame = CGRect(
                    x: origin.x + textContainer.lineFragmentPadding,
                    y: origin.y + lineRect.minY + 4,
                    width: containerTableWidth,
                    height: entry.layout.totalSize.height
                )
                guard frame.intersects(visibleBand) else { continue }

                let key = entry.table.range.location
                keptKeys.insert(key)

                let tableView: InlineMarkdownTableView
                if let existing = activeTableViews[key] {
                    tableView = existing
                } else {
                    tableView = InlineMarkdownTableView(frame: frame)
                    activeTableViews[key] = tableView
                    textView.addSubview(tableView)
                }
                if tableView.frame != frame {
                    tableView.frame = frame
                }
                tableView.setAccessibilityLabel((textView.string as NSString).substring(with: entry.table.range))
                tableView.configure(table: entry.table, layout: entry.layout, isDark: isDark)
                tableView.onEditSource = { [weak textView] table in
                    guard let textView else { return }
                    let currentLen = (textView.string as NSString).length
                    let target = min(max(0, table.headerContentLocation), currentLen)
                    if !textView.isEditable { textView.setSelectedRange(table.range); return }
                    textView.window?.makeFirstResponder(textView)
                    textView.setSelectedRange(NSRange(location: target, length: 0))
                    textView.scrollRangeToVisible(NSRange(location: target, length: 0))
                }
            }

            for key in Array(activeTableViews.keys) where !keptKeys.contains(key) {
                activeTableViews[key]?.removeFromSuperview()
                activeTableViews.removeValue(forKey: key)
            }
        }

        private func clearAllTableViews() {
            for (_, view) in activeTableViews {
                view.removeFromSuperview()
            }
            activeTableViews.removeAll()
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

        // An ordinary prose edit cannot alter a delimiter outside the paragraph.
        // Leave the rest of the text storage and its laid-out lines untouched.
        private func updatePlainParagraph(in view: NSTextView, text: String, selection: NSRange) -> Bool {
            guard let edit = pendingEdit, let storage = view.textStorage, storage.length <= 200_000,
                  !parent.style.spelling, parent.highlightMode == .livePreview,
                  placements.isEmpty, liveTables.isEmpty, liveImages.isEmpty, pdfEmbeds.isEmpty, fileEmbeds.isEmpty, foldedHeadings.isEmpty,
                  !lastSource.utf8.contains(60), !lastSource.hasPrefix("---"),
                  let lastSelection, lastSelection.length == 0, selection.length == 0,
                  edit.range.upperBound <= lastSource.utf16.count, edit.replacement.utf16.count < 128,
                  edit.range.length < 128 else { return false }
            let old = lastSource as NSString
            let line = old.lineRange(for: edit.range)
            guard NSLocationInRange(lastSelection.location, line) || lastSelection.location == line.upperBound,
                  line.length < 4096, line.length > 0 else { return false }
            let delta = edit.replacement.utf16.count - edit.range.length
            let current = NSRange(location: line.location, length: line.length + delta)
            guard current.upperBound <= storage.length, current.length > 0,
                  edit.range.location >= line.location, edit.range.upperBound <= line.upperBound,
                  old.length + delta == storage.length else { return false }
            let currentText = (text as NSString).substring(with: current)
            let previous = old.substring(with: line)
            let local = NSRange(location: edit.range.location - line.location, length: edit.range.length)
            guard (previous as NSString).replacingCharacters(in: local, with: edit.replacement)
                .utf16.elementsEqual(currentText.utf16) else { return false }
            let plain = CharacterSet.alphanumerics.union(.whitespacesAndNewlines).union(CharacterSet(charactersIn: ".,!?"))
            guard currentText.unicodeScalars.allSatisfy(plain.contains),
                  previous.unicodeScalars.allSatisfy(plain.contains),
                  !edit.replacement.contains(where: \.isNewline),
                  !old.substring(with: edit.range).contains(where: \.isNewline),
                  currentText.first?.isLetter == true, previous.first?.isLetter == true,
                  !cachedTokens.contains(where: { NSIntersectionRange($0.range, line).length > 0 }) else { return false }
            if delta != 0 {
                for i in cachedTokens.indices where cachedTokens[i].range.location >= line.upperBound {
                    let token = cachedTokens[i]
                    cachedTokens[i] = MarkdownToken(kind: token.kind, range: NSRange(location: token.range.location + delta, length: token.range.length))
                }
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = parent.style.size * 1.5
            storage.setAttributes([.font: parent.style.font, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.87),
                                   .paragraphStyle: paragraph], range: current)
            lastSource = text
            self.lastSelection = selection
            onContentHeightChanged?()
            return true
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
            if !updatePlainParagraph(in: textView, text: updated, selection: selected) {
                applyHighlighting(to: textView, cursor: selected.location)
            }
            pendingEdit = nil

            updateSuggestions(in: textView)
            parent.controller?.onUndoStateChanged?()
        }

        private func updateSuggestions(in textView: NSTextView) {
            completion.textChanged(isMath: math.textChanged())
        }

        func closeSuggestions() {
            math.close()
            completion.close()
        }

        func isInCode(_ caret: Int) -> Bool {
            cachedTokens.contains { [.fencedCodeBlock, .inlineCode].contains($0.kind) && $0.range.location < caret && caret < $0.range.upperBound }
        }

        /// A block that is still being written has no closing fence, and is not highlighted as code yet.
        func isInOpenCodeBlock(_ caret: Int) -> Bool {
            guard let text = textView?.string as NSString? else { return false }
            let before = NSRange(location: 0, length: caret)
            return ["```", "~~~"].contains { fence in
                var found = text.range(of: "\n" + fence, options: .backwards, range: before)
                if found.location != NSNotFound { found.location += 1 } else if text.hasPrefix(fence), caret >= 3 { found.location = 0 } else { return false }
                return !cachedTokens.contains { $0.kind == .fencedCodeBlock && $0.range.location <= found.location && found.location < $0.range.upperBound }
            }
        }

        /// In math, code and rules a star is only a star.
        private func pairsStars(at caret: Int) -> Bool {
            guard let textView else { return true }
            // The third star of `* * *` completes a rule.
            let source = textView.string as NSString, start = source.lineRange(for: NSRange(location: caret, length: 0)).location
            let line = source.substring(with: NSRange(location: start, length: caret - start))
            if line.range(of: #"^\s*\*[ \t]+\*[ \t]+$"#, options: .regularExpression) != nil { return false }
            return !isInCode(caret) && MathEquation(in: textView.string as NSString, caret: caret, excluding: rangesWithoutMath) == nil
        }

        public func textView(
            _ textView: NSTextView,
            willChangeSelectionFromCharacterRange old: NSRange,
            toCharacterRange proposed: NSRange
        ) -> NSRange {
            // TextKit skips .null glyphs. Keep its visual direction (including bidi),
            // but stop at the edge of a span so its source appears before we cross it.
            guard (textView as? MarkdownNSTextView)?.movingHorizontally == true,
                  textView.isEditable, !textView.hasMarkedText(), textView.selectedRanges.count == 1,
                  old.length == 0, proposed.length == 0, let storage = textView.textStorage,
                  old.location <= storage.length, proposed.location <= storage.length,
                  abs(proposed.location - old.location) > 1 else { return proposed }
            let forward = proposed.location > old.location
            let source = storage.string as NSString
            let step = source.rangeOfComposedCharacterSequence(at: forward ? old.location : old.location - 1)
            let edge = forward ? step.upperBound : step.location
            let marker = forward ? edge : edge - 1
            guard marker >= 0, marker < storage.length,
                  storage.attribute(.markdownHidden, at: marker, effectiveRange: nil) != nil,
                  storage.attribute(.markdownBullet, at: marker, effectiveRange: nil) == nil,
                  cachedTokens.contains(where: { forward ? $0.range.location == edge : $0.range.upperBound == edge })
            else { return proposed }
            return NSRange(location: edge, length: 0)
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdatingInternally, let textView, !textView.hasMarkedText() else { return }
            isUpdatingInternally = true
            defer { isUpdatingInternally = false }
            if pendingEdit == nil {
                math.selectionChanged()
                completion.selectionChanged()
            }
            let selected = textView.selectedRange()
            // Text that is found, jumped to or clicked into is no longer folded.
            if foldedRanges.contains(where: { Self.hides($0, selected, in: textView) }) {
                applyHighlighting(to: textView, cursor: selected.location)
                return
            }
            guard textView.isEditable else { return }
            if pendingEdit != nil && !lastSource.utf16.elementsEqual(textView.string.utf16) { return }
            if let previous = lastSelection, textView.selectedRanges.count == 1,
               lastSource.utf16.elementsEqual(textView.string.utf16), placements.isEmpty, pdfEmbeds.isEmpty, fileEmbeds.allSatisfy({ $0.kind == .note }), !math.hasGaps,
               MarkdownFrontMatter.range(in: lastSource) == nil {
                func changed(_ range: NSRange) -> Bool {
                    func touches(_ selection: NSRange) -> Bool {
                        selection.location <= range.upperBound && selection.upperBound >= range.location
                    }
                    return touches(previous) != touches(selected)
                }
                if !cachedTokens.contains(where: { changed($0.range) || $0.kind == .callout }),
                   !liveTables.contains(where: { changed($0.table.range) }) {
                    lastSelection = selected
                    return
                }
            }
            let anchor = textView.scrollPosition
            applyHighlighting(to: textView, cursor: selected.location)
            if let anchor { textView.scroll(to: anchor) }
        }

        public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard textView.isEditable else { return false }
            if math.handle(commandSelector) || completion.handle(commandSelector) { return true }
            if let editor = textView as? MarkdownNSTextView, editor.handleListCommand(commandSelector) { return true }
            if !textView.hasMarkedText(), commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let selection = textView.selectedRange()
                if let continuation = autocomplete.continuationForNewline(
                    in: textView.string, cursorUTF16Offset: selection.location, selectionLength: selection.length,
                    inCode: isInCode(selection.location) || isInOpenCodeBlock(selection.location)
                ) {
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
            let ignored = (textView as? MarkdownNSTextView)?.ignoredSpellCheckRanges ?? highlighter.ignoredSpellCheckRanges(in: textView.string)
            let source = textView.string as NSString
            var languages: [Int: String] = [:]
            return results.filter { result in
                guard result.resultType == .spelling
                        || result.resultType == .grammar
                        || result.resultType == .correction else {
                    return true
                }
                guard result.range.upperBound <= source.length,
                      !ignored.contains(where: { NSIntersectionRange($0, result.range).length > 0 }) else { return false }
                guard result.resultType == .spelling else { return true }
                let paragraph = source.paragraphRange(for: result.range)
                if languages[paragraph.location] == nil {
                    let detected = NLLanguageRecognizer.dominantLanguage(for: source.substring(with: paragraph))?.rawValue
                    languages[paragraph.location] = detected ?? NSSpellChecker.shared.language()
                }
                let word = source.substring(with: result.range)
                return NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: languages[paragraph.location],
                    wrap: false, inSpellDocumentWithTag: textView.spellCheckerDocumentTag, wordCount: nil).location != NSNotFound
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
            // Pasting and Vim's `p` put in exactly what was copied.
            let isTyped = (textView as? MarkdownNSTextView)?.isInsertingText ?? true
            if isTyped, let replacementString, !math.shouldInsert(replacementString, at: affectedCharRange) { return false }
            let source = textView.string as NSString, caret = affectedCharRange.location
            if isTyped, affectedCharRange.length == 0, let replacementString {
                if MarkdownPairs.isClosing(replacementString, in: source, at: caret) {
                    textView.setSelectedRange(NSRange(location: caret + 1, length: 0))
                    // The text stays the same, but what is suggested for it can be over: `[[Note]]`.
                    updateSuggestions(in: textView)
                    return false
                }
                if replacementString == " ", let unused = MarkdownPairs.unusedStars(in: source, at: caret), pairsStars(at: caret) {
                    textView.insertText(" ", replacementRange: unused)
                    return false
                }
            }
            pendingEdit = replacementString.map { (affectedCharRange, $0) }
            guard let replacement = replacementString, isTyped,
                  affectedCharRange.length == 0,
                  replacement.count == 1,
                  // `\$` and `\*` are only characters.
                  !["$", "*"].contains(replacement) || !MathQuery.isEscaped(source, caret),
                  replacement != "*" || pairsStars(at: caret),
                  let closing = autocomplete.autoPairClosing(for: replacement) else {
                return true
            }
            // Insert both delimiters and place the caret between them.
            textView.insertText("\(replacement)\(closing)", replacementRange: affectedCharRange)
            textView.setSelectedRange(NSRange(location: affectedCharRange.location + 1, length: 0))
            updateSuggestions(in: textView)
            return false
        }
    }
}
