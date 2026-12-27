import AppKit
import PreviewCore
import PreviewMarkdown

/// Translations of notes, text files, and rich text files.
extension WorkspaceSessionController {
    /// What kind of file a translation reads.
    func originalKind(of translation: TabState) -> DocumentKind {
        translation.translatedPath.map { DocumentKind.detect(for: URL(fileURLWithPath: $0)) } ?? .unsupported
    }

    func documentTranslation(for tab: TabState) -> DocumentTranslation {
        if let translation = documentTranslations[tab.id] { return translation }
        let translation = DocumentTranslation(passage: tab.pdfPageIndex, gatekeeper: coordinator.aiGatekeeper, store: coordinator.store)
        documentTranslations[tab.id] = translation
        return translation
    }

    /// The original as a tab, open or not. Links and pictures in the translation are found from where it is.
    func originalStandIn(for translation: TabState) -> TabState {
        originalTab(for: translation) ?? TabState(
            id: translation.id, workspaceID: workspace.id, filePath: translation.translatedPath ?? "", kind: originalKind(of: translation)
        )
    }

    /// Reads the open tab, edits included. The file itself is read only when it has no tab here.
    func refreshDocumentTranslation(_ tab: TabState, path: String) {
        let open = originalTab(for: tab)?.id, url = URL(fileURLWithPath: path)
        let content: DocumentTranslation.Content? = switch originalKind(of: tab) {
        case .markdown: (open.flatMap { markdownTexts[$0] } ?? (try? coordinator.fileSystem.readMarkdown(at: url))).map { .markdown($0) }
        case .text: (open.flatMap { markdownTexts[$0] } ?? (try? coordinator.fileSystem.readMarkdown(at: url))).map { .text($0) }
        case .rtf: (open.flatMap { rtfDocuments[$0] } ?? (try? RTFDocument(contentsOf: url)))
            .map { .rich(NSAttributedString(attributedString: $0.storage)) }
        default: nil
        }
        let translation = documentTranslation(for: tab)
        // Someone typing in the original must not have it moved under their hands.
        if translation.content != nil, translation.content != content { translation.links.lead(with: .original) }
        translation.update(path: path, content: content, target: coordinator.translationTarget)
    }

    /// Links to a heading name it in the original's words, so it is looked up there.
    func openLink(_ click: MarkdownRenderedLinkClick, inTranslation tab: TabState) {
        let target = click.target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard target.hasPrefix("#") else { return openMarkdownLink(click, from: originalStandIn(for: tab)) }
        let translation = documentTranslation(for: tab), slug = WorkspaceLinkParser.headingSlug(String(target.dropFirst()))
        let headings = WorkspaceLinkParser.parse(markdown: translation.content?.string ?? "", outlineOnly: true).headings
        if let heading = headings.first(where: { $0.slug == slug }) { translation.scrollTarget = heading.characterLocation }
    }

    // MARK: - Scrolling

    /// The original's text while both tabs are on screen.
    func visibleOriginalText(for translation: TabState) -> NSTextView? {
        guard isBesideOriginal(translation), let original = originalTab(for: translation) else { return nil }
        return markdownControllers[original.id]?.textView.flatMap { $0.window == nil ? nil : $0 }
    }

    /// `nil` when the document is not shown as text.
    func characterAtTop(ofTab tabID: UUID) -> Int? {
        guard let view = markdownControllers[tabID]?.textView, let scroll = view.enclosingScrollView,
              let layout = view.layoutManager, let container = view.textContainer, layout.numberOfGlyphs > 0 else { return nil }
        guard scroll.contentView.bounds.minY > scroll.topOrigin.y + 1 else { return 0 }
        let y = scroll.contentView.bounds.minY + scroll.contentInsets.top - view.textContainerOrigin.y
        return layout.characterIndexForGlyph(at: layout.glyphIndex(for: CGPoint(x: 0, y: max(0, y)), in: container))
    }

    /// Both texts, once the views show what the passages were found in.
    private func texts(of translation: DocumentTranslation, in tab: TabState) -> (original: PassageText?, translation: PassageText)? {
        guard let view = translation.controller.vimTextView, view.window != nil,
              view.string.utf16.count == translation.shownLength else { return nil }
        let places = translation.places
        let original = visibleOriginalText(for: tab).flatMap { original in
            original.string.utf16.count == translation.originalLength
                ? PassageText(view: original, count: places.count) { places[$0].original.location } : nil
        }
        return (original, PassageText(view: view, count: places.count) { places[$0].shown.location })
    }

    /// One of the two texts moved, whoever moved it.
    func textDidMove(_ clip: NSClipView, besideTranslation tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }), let translation = documentTranslations[tabID],
              translation.settledRevision == translation.revision, let texts = texts(of: translation, in: tab) else { return }
        let side: LinkedTexts.Side
        if clip === texts.translation.view.enclosingScrollView?.contentView {
            side = .translation
        } else if clip === texts.original?.view.enclosingScrollView?.contentView {
            side = .original
        } else {
            return
        }
        let moved = texts.original.flatMap { side == .original ? $0 : nil } ?? texts.translation
        let distance = translation.links.distanceScrolled(side, moved)
        if let original = texts.original, translation.isLinked {
            translation.links.follow(original: original, translation: texts.translation, scrolled: distance.map { (side, $0) })
        } else if distance != nil {
            translation.links.lead(with: side)
        }
        if distance != nil { translation.reading = readingPlace(in: texts.translation) }
        didShow(texts.translation, in: translation, tabID: tabID)
    }

    private func readingPlace(in text: PassageText) -> (passage: Int, offset: CGFloat) {
        guard text.y > text.limits.lowerBound + 1 else { return (0, 0) }
        let line = text.y + text.inset, passage = max(0, text.passage(at: line))
        return (passage, line - text.top(of: passage))
    }

    /// Puts the translation back at the reader's place after its text or its neighbor changed.
    func settleTranslation(_ tabID: UUID) {
        guard let translation = documentTranslations[tabID] else { return }
        translation.settledRevision = nil
        translation.settling?.cancel()
        translation.settling = Task { [weak self, weak translation] in
            // The views take the new text a moment later.
            for attempt in 0..<100 {
                guard !Task.isCancelled, let self, let translation else { return }
                if settle(translation, tabID: tabID, isLastWait: attempt > 50) { return }
                try? await Task.sleep(for: .milliseconds(attempt < 10 ? 2 : 20))
            }
        }
    }

    private func settle(_ translation: DocumentTranslation, tabID: UUID, isLastWait: Bool) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }), translation.revision > 0,
              let texts = texts(of: translation, in: tab), texts.translation.height > 0, !texts.translation.isGrowing else { return false }
        // The original may still be on its way to the screen, or be ahead with an edit.
        if isBesideOriginal(tab), texts.original == nil, !isLastWait { return false }
        let text = texts.translation, links = translation.links
        if let target = translation.scrollTarget {
            translation.scrollTarget = nil
            translation.reading = (translation.passage(atOriginal: target), 0)
            links.lead(with: .translation)
        }
        let reading = translation.reading
        links.move(.translation, text) {
            let isAtTop = reading.passage <= 0 && reading.offset <= 0
            text.scroll(to: isAtTop ? text.limits.lowerBound : text.top(of: reading.passage) + reading.offset - text.inset)
        }
        translation.settledRevision = translation.revision
        if let original = texts.original, translation.isLinked {
            links.forget(.original)
            _ = links.distanceScrolled(.original, original)
            links.follow(original: original, translation: text)
            if links.leader == .original { translation.reading = readingPlace(in: text) }
        }
        didShow(text, in: translation, tabID: tabID)
        return true
    }

    private func didShow(_ text: PassageText, in translation: DocumentTranslation, tabID: UUID) {
        translation.didShow(text.visiblePassages)
        guard let tab = tabs.first(where: { $0.id == tabID }), tab.pdfPageIndex != translation.reading.passage else { return }
        translation.keepingPlace?.cancel()
        translation.keepingPlace = Task { [weak self, weak translation] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self, let translation, let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
            tabs[index].pdfPageIndex = translation.reading.passage
            try? coordinator.store.updateTabPosition(
                tabID: tabID, pdfPageIndex: translation.reading.passage, scrollOffsetY: 0,
                zoomScale: tabs[index].zoomScale, zoomMode: tabs[index].zoomMode
            )
        }
    }

    // MARK: - Saving

    /// The copy is the same kind of file as the original.
    func saveDocumentTranslation(_ tab: TabState) {
        guard let path = tab.translatedPath else { return }
        let original = URL(fileURLWithPath: path), translation = documentTranslation(for: tab)
        guard let destination = translationDestination(for: tab, original: original, fileExtension: original.pathExtension) else { return }
        let rich = originalTab(for: tab).flatMap { rtfDocuments[$0.id] }
        translation.save { [weak self] result in
            guard let self else { return }
            guard case .success(let content) = result else {
                return showStatus("Not saved. Part of the document could not be translated.", duration: 6)
            }
            do {
                let failed = translation.failedCount
                var note = failed == 0 ? "" : " \(failed) \(failed == 1 ? "passage is" : "passages are") still in the original language."
                switch content {
                case .markdown(let text), .text(let text):
                    try Data(text.utf8).write(to: destination, options: .atomic)
                case .rich(let text):
                    let source = try rich ?? RTFDocument(contentsOf: original)
                    try source.copy(with: text).write(to: destination, options: .atomic)
                    if source.isMissingObjects { note += " The original's pictures are not in it." }
                }
                refreshFileTree()
                showStatus("Saved \(destination.lastPathComponent).\(note)", duration: note.isEmpty ? 2.5 : 6)
            } catch {
                showStatus("Could not save the translation. \(error.localizedDescription)", duration: 6)
            }
        }
    }
}
