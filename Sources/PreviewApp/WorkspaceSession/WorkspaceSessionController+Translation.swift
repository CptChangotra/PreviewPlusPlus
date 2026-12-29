import AppKit
import PDFKit
import PreviewCore
import PreviewPDF
import UniformTypeIdentifiers

extension AppCoordinator {
    var translationTarget: Locale.Language {
        Locale.Language(identifier: appSettings.translationLanguageID ?? Locale.preferredLanguages.first ?? "en")
    }

    func setTranslationTarget(_ language: Locale.Language) {
        updateAppSettings { $0.translationLanguageID = language.minimalIdentifier }
    }

    /// Stops or restarts every open translation, on screen or not, when the AI switch or the language changes.
    func refreshTranslations() {
        for session in sessions.values {
            for tabID in Array(session.translations.keys) + session.documentTranslations.keys { session.refreshTranslation(tabID) }
        }
    }

    func clearSavedTranslations() {
        saveOrWarn("Could not clear the saved translations.") { try store.clearSavedTranslations() }
    }
}

extension WorkspaceSessionController {
    var canTranslate: Bool {
        guard let tab = activeTab, !tab.isUntitled, coordinator.appSettings.isAIEnabled else { return false }
        return [.pdf, .markdown, .text, .rtf].contains(tab.kind)
    }

    /// Opens the document's translation at the place being read, or goes back to the one already open.
    func translateActiveDocument() {
        guard let tab = activeTab, canTranslate else { return }
        let path = TranslationTab.path(for: tab.filePath)
        let character = tab.kind == .pdf ? nil : characterAtTop(ofTab: tab.id)
        if let existing = tabs.first(where: { $0.filePath == path }) {
            if tab.kind == .pdf {
                translation(for: existing).scrollTarget = tab.pdfPageIndex
            } else {
                documentTranslation(for: existing).scrollTarget = character
            }
            selectTab(existing.id)
            return
        }
        let translation = TabState(
            workspaceID: workspace.id, filePath: path, title: TranslationTab.title(for: tab.filePath),
            kind: .translation, pdfPageIndex: tab.pdfPageIndex, orderIndex: tabs.count
        )
        tabs.append(translation)
        if let character { documentTranslation(for: translation).scrollTarget = character }
        activateTab(translation.id)
        persistTabsAndUI()
    }

    func translation(for tab: TabState) -> PDFTranslation {
        if let translation = translations[tab.id] { return translation }
        let translation = PDFTranslation(page: tab.pdfPageIndex, gatekeeper: coordinator.aiGatekeeper, store: coordinator.store)
        translations[tab.id] = translation
        return translation
    }

    /// The tab holding the document that a translation reads, when it is open in this window.
    func originalTab(for translation: TabState) -> TabState? {
        guard let path = translation.translatedPath else { return nil }
        return tabs.first { $0.kind.isFile && $0.filePath == path }
    }

    func openTranslation(for tab: TabState) -> any OpenTranslation {
        originalKind(of: tab) == .pdf ? translation(for: tab) : documentTranslation(for: tab)
    }

    /// Changes when the original opens, closes, is unlocked, edited, or renamed, or a setting changes.
    func translationSource(for tab: TabState) -> [AnyHashable] {
        let pdf = originalTab(for: tab)
        if originalKind(of: tab) != .pdf {
            let rich = pdf.flatMap { rtfDocuments[$0.id] }
            return [
                tab.filePath, pdf?.id, pdf.flatMap { markdownTexts[$0.id] }, rich.map(ObjectIdentifier.init), rich?.edits,
                coordinator.appSettings.isAIEnabled, coordinator.appSettings.translationLanguageID
            ]
        }
        return [
            tab.filePath, pdf.flatMap { pdfDocuments[$0.id] }.map(ObjectIdentifier.init),
            pdf.map { pdfRevisions[$0.id, default: 0] },
            coordinator.appSettings.isAIEnabled, coordinator.appSettings.translationLanguageID
        ]
    }

    /// Starts over only if something changed since the last time.
    func refreshTranslation(_ tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }), let path = tab.translatedPath else { return }
        if originalKind(of: tab) != .pdf { return refreshDocumentTranslation(tab, path: path) }
        let pdf = originalTab(for: tab)
        translation(for: tab).update(
            path: path, open: pdf.flatMap { pdfDocuments[$0.id] }, revision: pdf.map { pdfRevisions[$0.id, default: 0] } ?? 0,
            target: coordinator.translationTarget
        )
    }

    // MARK: - Scrolling

    /// The list settled on another place, whoever scrolled it.
    func translationDidShow(top: Int, pages: Set<Int>, in tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }), let translation = translations[tabID] else { return }
        translation.didShow(top: top, pages: pages)
        guard tabs[index].pdfPageIndex != top else { return }
        tabs[index].pdfPageIndex = top
        try? coordinator.store.updateTabPosition(
            tabID: tabID, pdfPageIndex: top, scrollOffsetY: 0, zoomScale: tabs[index].zoomScale, zoomMode: tabs[index].zoomMode
        )
    }

    /// Lines up the side that follows. `scrolled` is the side the reader is moving right now, or `nil` when the
    /// list changed in another way, such as a page's translation arriving.
    func scrollTogether(_ tabID: UUID, places: TranslationPlaces, scrolled: PDFTranslation.Side? = nil) {
        guard let tab = tabs.first(where: { $0.id == tabID }), let translation = translations[tabID] else { return }
        if visiblePDFView(for: tab) == nil { translation.measure(nil, ofPage: 0) }
        guard translation.isLinked, !translation.isMovingPDF, let leader = scrolled ?? translation.leader else { return }
        let pdfClip = visiblePDFView(for: tab)?.documentView?.enclosingScrollView?.contentView
        if scrolled == .pdf {
            if let place = translation.movedPDFTo, let now = pdfClip?.bounds.minY, abs(now - place) < 0.5 { return }
            translation.movedPDFTo = nil
        }
        let isNewLeader = translation.leader != leader
        // A PDF that opens beside a translation being read comes to its place, not the other way around.
        if scrolled == .pdf, translation.leader == .translation, translation.gap == nil { return }
        translation.leader = leader
        guard let pdf = originalTab(for: tab), let view = visiblePDFView(for: tab) else {
            translation.gap = nil
            return
        }
        guard let document = view.document, document === translation.document,
              let index = leader == .pdf ? view.pageIndexAtTop : places.pageAtTop, let page = document.page(at: index) else { return }
        translation.measure(view.span(ofPage: index), ofPage: index, ends: view.endSpaces)
        translation.isMovingPDF = leader == .translation
        defer {
            if leader == .translation { translation.movedPDFTo = pdfClip?.bounds.minY }
            translation.isMovingPDF = false
        }
        if leader == .translation { view.bringIntoLayout(page) }

        guard let distance = distanceToFollow(leader, of: translation, places: places, in: view) else {
            // Too far away to be drawn. Once it is, the list reports back and lines up exactly.
            translation.lag = 0
            if leader == .pdf { translation.scrollTarget = index }
            return
        }
        if isNewLeader {
            let lag = translation.gap ?? distance
            translation.lag = abs(lag) > view.bounds.height ? 0 : lag
        } else if scrolled != nil {
            translation.lag *= 0.9
        }
        let follower = leader == .pdf ? places.scrollView : view.documentView?.enclosingScrollView
        if abs(distance - translation.lag) >= 0.5 { follower?.scrollDown(by: distance - translation.lag) }
        translation.gap = distanceToFollow(leader == .pdf ? .translation : .pdf, of: translation, places: places, in: view)
        // The pane goes back to the page its tab names, so the tab has to know at once.
        if leader == .translation, let page = view.currentPage {
            updateTabPDFPosition(tabID: pdf.id, pageIndex: document.index(for: page), zoomScale: pdf.zoomScale)
        }
    }

    /// How far the other side has to scroll to show what `leader` has at its top line.
    private func distanceToFollow(
        _ leader: PDFTranslation.Side, of translation: PDFTranslation, places: TranslationPlaces, in view: InteractivePDFView
    ) -> CGFloat? {
        guard let index = leader == .pdf ? view.pageIndexAtTop : places.pageAtTop else { return nil }
        let span = view.span(ofPage: index)
        let starts = span.height == nil ? [] : translation.paragraphStarts(onPage: index)
        guard let list = places.distances(ofPage: index, paragraphs: starts.map(\.paragraph)) else { return nil }
        let paragraphs = list.count == 2 ? [] : starts.map { span.top + $0.start * (span.height ?? 0) }
        let places = PDFTranslation.placesToMatch(pdf: [span.top] + paragraphs + [span.end], list: list)
        return leader == .pdf
            ? PDFTranslation.distance(for: places.list, toMatch: places.pdf)
            : PDFTranslation.distance(for: places.pdf, toMatch: places.list)
    }

    /// How far down a document rests at least, so it starts level with the translation beside it.
    func leastTopInset(for tab: TabState) -> CGFloat {
        guard tab.kind.isFile,
              let translated = tabs.first(where: { $0.kind == .translation && $0.translatedPath == tab.filePath }),
              isBesideOriginal(translated) else { return 0 }
        return tab.kind == .pdf ? translation(for: translated).topLine : documentTranslation(for: translated).topLine
    }

    func isBesideOriginal(_ translation: TabState) -> Bool {
        let visible = Set(panes.compactMap(\.tabID))
        guard let original = originalTab(for: translation) else { return false }
        return visible.contains(translation.id) && visible.contains(original.id)
    }

    /// The PDF's view while both tabs are on screen.
    func visiblePDFView(for translation: TabState) -> InteractivePDFView? {
        isBesideOriginal(translation) ? originalTab(for: translation).flatMap { registeredPDFView(for: $0.id) } : nil
    }

    // MARK: - Saving

    /// Nothing is written unless the reader asks, and then only once every page is translated.
    func saveTranslation(_ tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }), let path = tab.translatedPath, openTranslation(for: tab).canSave else { return }
        guard let translation = translations[tabID] else { return saveDocumentTranslation(tab) }
        let pdf = URL(fileURLWithPath: path)
        guard let destination = translationDestination(for: tab, original: pdf, fileExtension: "md") else { return }
        translation.save(title: pdf.deletingPathExtension().lastPathComponent) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let markdown):
                do {
                    try Data(markdown.utf8).write(to: destination, options: .atomic)
                    refreshFileTree()
                    showStatus("Saved \(destination.lastPathComponent)")
                } catch {
                    showStatus("Could not save the translation. \(error.localizedDescription)", duration: 6)
                }
            case .failure(let error):
                showStatus("Not saved. Page \(error.page) could not be translated.", duration: 6)
            }
        }
    }
    func translationDestination(for tab: TabState, original: URL, fileExtension: String) -> URL? {
        if let onRequestSaveAsURL { return onRequestSaveAsURL(tab) }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: fileExtension) ?? .plainText]
        let language = PDFTranslation.name(of: openTranslation(for: tab).target)
        panel.nameFieldStringValue = "\(original.deletingPathExtension().lastPathComponent) (\(language)).\(fileExtension)"
        panel.directoryURL = original.deletingLastPathComponent()
        return panel.runModal() == .OK ? panel.url : nil
    }
}
