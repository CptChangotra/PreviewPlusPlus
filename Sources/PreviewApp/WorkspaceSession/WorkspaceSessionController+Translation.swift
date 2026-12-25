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
            for tabID in session.translations.keys { session.refreshTranslation(tabID) }
        }
    }

    func clearSavedTranslations() {
        saveOrWarn("Could not clear the saved translations.") { try store.clearSavedTranslations() }
    }
}

extension WorkspaceSessionController {
    var canTranslatePDF: Bool { activeTab?.kind == .pdf && coordinator.appSettings.isAIEnabled }

    /// Opens the PDF's translation at the page being read, or goes back to the one already open.
    func translateActivePDF() {
        guard let tab = activeTab, canTranslatePDF else { return }
        let path = TranslationTab.path(forPDF: tab.filePath)
        if let existing = tabs.first(where: { $0.filePath == path }) {
            translation(for: existing).scrollTarget = .init(page: tab.pdfPageIndex)
            selectTab(existing.id)
            return
        }
        let translation = TabState(
            workspaceID: workspace.id, filePath: path, title: TranslationTab.title(forPDF: tab.filePath),
            kind: .translation, pdfPageIndex: tab.pdfPageIndex, orderIndex: tabs.count
        )
        tabs.append(translation)
        activateTab(translation.id)
        persistTabsAndUI()
    }

    func translation(for tab: TabState) -> PDFTranslation {
        if let translation = translations[tab.id] { return translation }
        let translation = PDFTranslation(page: tab.pdfPageIndex, gatekeeper: coordinator.aiGatekeeper, store: coordinator.store)
        translations[tab.id] = translation
        return translation
    }

    /// The tab holding the PDF that a translation reads, when it is open in this window.
    func pdfTab(for translation: TabState) -> TabState? {
        guard let path = translation.translatedPDFPath else { return nil }
        return tabs.first { $0.kind == .pdf && $0.filePath == path }
    }

    /// Changes when the PDF opens, closes, is unlocked, edited, or renamed, or a setting changes.
    func translationSource(for tab: TabState) -> [AnyHashable] {
        let pdf = pdfTab(for: tab)
        return [
            tab.filePath, pdf.flatMap { pdfDocuments[$0.id] }.map(ObjectIdentifier.init),
            pdf.map { pdfRevisions[$0.id, default: 0] },
            coordinator.appSettings.isAIEnabled, coordinator.appSettings.translationLanguageID
        ]
    }

    /// Starts over only if something changed since the last time.
    func refreshTranslation(_ tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }), let path = tab.translatedPDFPath else { return }
        let pdf = pdfTab(for: tab)
        translation(for: tab).update(
            path: path, open: pdf.flatMap { pdfDocuments[$0.id] }, revision: pdf.map { pdfRevisions[$0.id, default: 0] } ?? 0,
            target: coordinator.translationTarget
        )
    }

    // MARK: - Scrolling

    /// The list settled on another place, whoever scrolled it.
    func translationDidShow(top: PDFTranslation.Row, pages: Set<Int>, in tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }), let translation = translations[tabID] else { return }
        let moved = translation.topRow != top
        translation.didShow(top: top, pages: pages)
        if tabs[index].pdfPageIndex != top.page {
            tabs[index].pdfPageIndex = top.page
            try? coordinator.store.updateTabPosition(
                tabID: tabID, pdfPageIndex: top.page, scrollOffsetY: 0,
                zoomScale: tabs[index].zoomScale, zoomMode: tabs[index].zoomMode
            )
        }
        guard moved, translation.isLinked, translation.leader == .translation,
              let pdf = pdfTab(for: tabs[index]), let view = visiblePDFView(for: tabs[index]),
              let place = translation.place(of: top), place.page.document === view.document else { return }
        view.go(to: PDFDestination(page: place.page, at: place.point))
        // The pane goes back to the page its tab names, so the tab has to know at once.
        if let page = view.currentPage, let current = view.document?.index(for: page) {
            updateTabPDFPosition(tabID: pdf.id, pageIndex: current, zoomScale: pdf.zoomScale)
        }
    }

    /// The reader scrolled the PDF beside a translation.
    func translationShouldFollowPDF(_ tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }), let translation = translations[tabID],
              let view = visiblePDFView(for: tab), let top = view.topVisiblePlace, top.page.document === translation.document,
              let index = translation.document?.index(for: top.page) else { return }
        translation.follow(translation.row(at: top.point, onPage: index))
    }

    /// Page arrows and links move the PDF without scrolling it by hand.
    func translationsShouldFollow(page: Int, of tabID: UUID) {
        guard let pdf = tabs.first(where: { $0.id == tabID && $0.kind == .pdf }) else { return }
        for tab in tabs where tab.translatedPDFPath == pdf.filePath && visiblePDFView(for: tab) != nil {
            translations[tab.id]?.follow(.init(page: page))
        }
    }

    func isBesidePDF(_ translation: TabState) -> Bool {
        let visible = Set(panes.compactMap(\.tabID))
        guard let pdf = pdfTab(for: translation) else { return false }
        return visible.contains(translation.id) && visible.contains(pdf.id)
    }

    /// The PDF's view while both tabs are on screen.
    func visiblePDFView(for translation: TabState) -> InteractivePDFView? {
        isBesidePDF(translation) ? pdfTab(for: translation).flatMap { registeredPDFView(for: $0.id) } : nil
    }

    // MARK: - Saving

    /// Nothing is written unless the reader asks, and then only once every page is translated.
    func saveTranslation(_ tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }), let path = tab.translatedPDFPath,
              let translation = translations[tabID], translation.problem == nil else { return }
        let pdf = URL(fileURLWithPath: path)
        let destination: URL?
        if let onRequestSaveAsURL {
            destination = onRequestSaveAsURL(tab)
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
            let language = PDFTranslation.name(of: translation.target)
            panel.nameFieldStringValue = "\(pdf.deletingPathExtension().lastPathComponent) (\(language)).md"
            panel.directoryURL = pdf.deletingLastPathComponent()
            destination = panel.runModal() == .OK ? panel.url : nil
        }
        guard let destination else { return }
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
}
