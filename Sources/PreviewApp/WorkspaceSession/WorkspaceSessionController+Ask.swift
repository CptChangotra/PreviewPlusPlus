import AppKit
import PDFKit
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewImage

/// What an Ask reads. Leaving it makes the request stale. Scrolling to another page of a PDF does not.
struct AskTarget: Equatable {
    enum Part: Equatable { case pdf(ObjectIdentifier, revision: Int), chapter(Int), file }
    let tabID: UUID
    let url: URL
    let part: Part
}

/// The document text an Ask copies, and how to talk about it.
private struct AskExcerpt {
    let text: String
    /// As written in the copied text, such as "pages 3–9 of 200".
    var location: String?
    /// As in "Copied the whole PDF".
    let name: String
}

private struct AskSource {
    /// Where the student is, such as "page 12".
    var position: String?
    let emptyMessage: String
    /// Runs off the main thread, with the number of characters there is room for.
    let read: @Sendable (Int) throws -> AskExcerpt
}

extension AppCoordinator {
    var askProvider: AskProvider? { appSettings.askProviderID.flatMap(AskProvider.init(rawValue:)) }

    /// AI starts off, so the button also shows until a first choice is made. After that the switch decides.
    var showsAsk: Bool { appSettings.isAIEnabled || askProvider == nil }

    /// What menus offer: every site before the first choice, then only the chosen one.
    var askChoices: [AskProvider] {
        guard showsAsk else { return [] }
        return askProvider.map { [$0] } ?? AskProvider.allCases
    }

    func chooseAskProvider(_ provider: AskProvider) {
        guard askProvider != provider || !appSettings.isAIEnabled else { return }
        updateAppSettings {
            $0.askProviderID = provider.rawValue
            $0.isAIEnabled = true
        }
    }

    /// Turning the switch on in Settings also needs a site to open.
    func setAskEnabled(_ enabled: Bool) {
        updateAppSettings {
            $0.isAIEnabled = enabled
            if $0.askProviderID.flatMap(AskProvider.init(rawValue:)) == nil {
                $0.askProviderID = AskProvider.chatGPT.rawValue
            }
        }
    }
}

extension WorkspaceSessionController {
    /// Documents with text to ask about, unlike the graph.
    var canShowAsk: Bool { activeTab.map { DocumentKind.searchableKinds.contains($0.kind) } ?? false }

    var askTarget: AskTarget? {
        guard let tab = activeTab, canShowAsk else { return nil }
        let part: AskTarget.Part
        switch tab.kind {
        case .pdf:
            guard let document = pdfDocuments[tab.id] else { return nil }
            part = .pdf(ObjectIdentifier(document), revision: pdfRevisions[tab.id, default: 0])
        case .epub:
            part = .chapter(epubChapterIndices[tab.id, default: 0])
        default:
            part = .file
        }
        return AskTarget(tabID: tab.id, url: tab.fileURL, part: part)
    }

    /// Why Ask cannot be used on the open document, or `nil` when it can.
    /// It never reads a note's text, which would redraw the toolbar on every keystroke.
    var askBlockedReason: String? {
        guard let tab = activeTab, canShowAsk else { return "Open a document to ask about it" }
        if documentLoadErrors[tab.id] != nil { return "This file could not be opened" }
        switch tab.kind {
        case .pdf:
            guard let document = pdfDocuments[tab.id] else { return "This PDF is not open yet" }
            if document.isLocked { return "Unlock this PDF to ask about it" }
            return document.allowsCopying ? nil : "This PDF does not allow copying its text"
        case .epub:
            return epubDocuments[tab.id] == nil ? "This book is not open yet" : nil
        default:
            return nil
        }
    }

    func cancelAsk() {
        askTask?.cancel()
        askTask = nil
        isReadingForAsk = false
    }

    /// Copies the document's text (the chapter of a long one) with the selection, and opens the chat site. The site
    /// knows nothing else about the document, so a selection alone would not do. Nothing is sent: the student
    /// pastes. The clipboard and the URL opener are parameters so tests never touch the real ones.
    func ask(
        _ provider: AskProvider,
        pasteboard: NSPasteboard = .general,
        open: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        cancelAsk()
        guard coordinator.aiGatekeeper.isAIEnabled else { return }
        if let reason = askBlockedReason {
            showStatus(reason)
            return
        }
        guard let tab = activeTab, let target = askTarget, let source = askSource(for: tab) else {
            showStatus("This file is not open yet")
            return
        }

        let selection = askSelection(in: tab)
        let fileName = tab.isUntitled ? tab.title : tab.fileURL.lastPathComponent
        isReadingForAsk = true
        askTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                let excerpt = try AskPrompt.contextLimit(beside: selection?.text).map(source.read)
                let prompt = AskPrompt(
                    excerpt: excerpt?.text ?? "", fileName: fileName, location: excerpt?.location, position: source.position,
                    selection: selection?.text, selectionLocation: selection?.location
                )
                return (prompt, name: excerpt?.name ?? "your selection")
            }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: { worker.cancel() }
            // A cancelled Ask has already been cleaned up, possibly by the one that replaced it.
            guard !Task.isCancelled, let self else { return }
            askTask = nil
            isReadingForAsk = false
            // The switch, page or tab may have changed while OCR ran.
            guard coordinator.aiGatekeeper.isAIEnabled, askTarget == target else { return }
            guard case .success((let prompt, let name)) = result else {
                showStatus("Could not read the text.")
                return
            }
            guard let prompt else {
                showStatus(source.emptyMessage)
                return
            }
            let context = prompt.cutDescription ?? name
            deliver(prompt, what: prompt.hasSelection ? "your selection and \(context)" : context, to: provider, pasteboard: pasteboard, open: open)
        }
    }

    private func askSelection(in tab: TabState) -> (text: String, location: String?)? {
        var location: String?
        let text: String?
        switch tab.kind {
        case .pdf:
            guard let document = pdfDocuments[tab.id], let selection = activePDFSelection,
                  selection.pages.first?.document === document else { return nil }
            location = Self.pageRange(of: selection, in: document)
            text = selection.string
        case .epub:
            text = epubSelectedTexts[tab.id]
        case .image:
            text = coordinator.window(forSession: self)?.contentView
                .flatMap { DocumentImageView.find(tab.fileURL, in: $0) }?.selectedText
        default:
            text = markdownController(for: tab.id).selectedText
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return (text, location)
    }

    /// `nil` while the document is still loading.
    private func askSource(for tab: TabState) -> AskSource? {
        let url = tab.fileURL
        switch tab.kind {
        case .pdf:
            guard let document = pdfDocuments[tab.id], document.pageCount > 0 else { return nil }
            // A selection can be pages away from the one on screen.
            let selectedPage = activePDFSelection?.pages.first.flatMap { page -> Int? in
                page.document === document && activePDFSelection?.string?.isEmpty == false ? document.index(for: page) : nil
            }
            let index = min(max(0, selectedPage ?? tab.pdfPageIndex), document.pageCount - 1)
            let count = document.pageCount
            // Read the open document, so unsaved page changes count. PDFKit reads pages off the main thread for
            // its own tiles too, and this only reads.
            nonisolated(unsafe) let source = document
            return AskSource(position: "page \(index + 1)", emptyMessage: "No text found in this PDF.") { limit in
                guard let context = try PDFTextContext.read(around: index, in: source, limit: limit) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let first = context.pages.lowerBound + 1
                let last = context.pages.upperBound + 1
                let pages = first == last ? "page \(first)" : "pages \(first)–\(last)"
                switch context.scope {
                case .document:
                    return AskExcerpt(text: context.text, location: count == 1 ? "page 1" : "all \(count) pages", name: "the whole PDF")
                case .chapter(let title) where !title.isEmpty:
                    return AskExcerpt(text: context.text, location: "\"\(title)\", \(pages) of \(count)", name: "“\(title)”, \(pages)")
                case .chapter, .pages:
                    return AskExcerpt(text: context.text, location: "\(pages) of \(count)", name: pages)
                }
            }
        case .epub:
            let index = epubChapterIndices[tab.id, default: 0]
            guard let book = epubDocuments[tab.id], book.chapters.indices.contains(index) else { return nil }
            let chapter = book.chapters[index].fileURL
            let location = Self.chapterName(index, in: book)
            return AskSource(emptyMessage: "No text found in this chapter.") { _ in
                AskExcerpt(text: try EPUBChapterText.read(from: chapter), location: location, name: "this chapter")
            }
        case .image:
            return AskSource(emptyMessage: "No text found in this image.") { _ in
                let lines = try DocumentTextRecognition.imageLines(at: url)
                return AskExcerpt(text: lines.map(\.text).joined(separator: "\n"), name: "the text in this image")
            }
        default:
            guard let text = tab.kind == .rtf ? rtfDocuments[tab.id]?.text : markdownTexts[tab.id] else { return nil }
            return AskSource(emptyMessage: "This file has no text yet.") { _ in AskExcerpt(text: text, name: "the whole file") }
        }
    }

    /// Books often start with a cover and a title page, so a chapter's own title says more than its position.
    private static func chapterName(_ index: Int, in book: EPUBDocument) -> String {
        guard book.chapters.indices.contains(index) else { return "chapter \(index + 1)" }
        let title = book.chapters[index].title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return title.isEmpty ? "chapter \(index + 1)" : "section \"\(title)\""
    }

    private func deliver(
        _ prompt: AskPrompt, what: String, to provider: AskProvider,
        pasteboard: NSPasteboard, open: @MainActor (URL) -> Bool
    ) {
        pasteboard.clearContents()
        guard pasteboard.setString(prompt.text, forType: .string) else {
            showStatus("Could not copy the text.")
            return
        }
        let copied = "Copied \(what)"
        if open(provider.url) {
            showStatus("\(copied). Press ⌘V in \(provider.displayName).", duration: 5)
        } else {
            showStatus("\(copied), but your browser did not open. Open \(provider.displayName) and press ⌘V.", duration: 6)
        }
    }

    private static func pageRange(of selection: PDFSelection, in document: PDFDocument) -> String? {
        let numbers = selection.pages.filter { $0.document === document }.map { document.index(for: $0) + 1 }
        guard let first = numbers.min(), let last = numbers.max() else { return nil }
        return first == last ? "page \(first)" : "pages \(first)–\(last)"
    }
}
