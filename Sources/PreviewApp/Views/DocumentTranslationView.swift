import PreviewCore
import PreviewMarkdown
import SwiftUI
import Translation

/// The translation of a note, a text file, or a rich text file, shown the way its original is.
struct DocumentTranslationView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.documentTopInset) private var topInset
    let session: WorkspaceSessionController
    let tab: TabState
    let translation: DocumentTranslation
    let onDocumentClick: () -> Void

    @State private var download: TranslationSession.Configuration?

    var body: some View {
        Group {
            if let problem = translation.problem {
                TranslationProblemView(problem: problem, path: tab.translatedPath)
            } else {
                document.overlay(alignment: .bottom) { status.padding(14) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
        .onChange(of: session.translationSource(for: tab), initial: true) { session.refreshTranslation(tab.id) }
        .onChange(of: topInset, initial: true) { translation.topLine = topInset }
        .downloadsLanguages(download) { translation.retry() }
        .onChange(of: translation.revision, initial: true) { session.settleTranslation(tab.id) }
        .onChange(of: session.isBesideOriginal(tab)) { session.settleTranslation(tab.id) }
        .onChange(of: isOriginalInEditMode) { session.settleTranslation(tab.id) }
        .onChange(of: translation.isLinked) { _, isLinked in if isLinked { session.settleTranslation(tab.id) } }
        .onChange(of: translation.scrollTarget) { _, target in if target != nil { session.settleTranslation(tab.id) } }
        // Keys, links, and Find move a text too, without a notification of their own.
        .onReceive(NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification)) { note in
            guard let clip = note.object as? NSClipView else { return }
            session.textDidMove(clip, besideTranslation: tab.id)
        }
    }

    /// Blank lines are taller there. The translation has the same ones, so that both sides stay level.
    private var isOriginalInEditMode: Bool { session.markdownViewMode(for: session.originalStandIn(for: tab).id) == .edit }

    @ViewBuilder
    private var document: some View {
        let original = session.originalStandIn(for: tab)
        switch original.kind {
        case .markdown:
            let settings = coordinator.appSettings
            MarkdownWorkspaceView(
                text: .constant(translation.text),
                title: original.title,
                fileURL: original.fileURL,
                baseDirectoryURL: original.fileURL.deletingLastPathComponent(),
                workspaceRootURL: session.contentRoot(for: original),
                allowedImageRoots: session.allowedMarkdownImageRoots(for: original),
                workspaceFileNames: session.workspaceFileNames,
                viewMode: .constant(.readOnly),
                keepsBlankLines: isOriginalInEditMode,
                controller: translation.controller,
                isInsideWorkspace: session.isTabInsideWorkspace(original),
                livePreviewImages: settings.livePreviewImagesInEditMode,
                loadRemoteImages: session.shouldLoadRemoteMarkdownContent(for: original.id),
                contentWidth: session.markdownContentWidth(for: original),
                renderHTML: settings.renderHTMLInMarkdown,
                assetRevision: session.markdownAssetRevision + (session.activeLinkIndex?.indexRevision ?? 0),
                resolveImageURL: session.makeMarkdownImageResolver(for: original),
                resolveLinkMeta: session.makeMarkdownLinkMetaResolver(for: original),
                onWikiLink: { session.openWikiLink($0, from: original) },
                onLinkClick: { session.openLink($0, inTranslation: tab) },
                onDocumentClick: onDocumentClick
            )
            .tint(session.headerColor.swiftUIColor)
        case .rtf:
            PlainTextEditorView(
                richDocument: translation.richDocument, controller: translation.controller,
                onChange: {}, onDocumentClick: onDocumentClick
            )
        default:
            PlainTextEditorView(
                text: .constant(translation.text), isJSON: false, isEditable: false,
                controller: translation.controller, onDocumentClick: onDocumentClick
            )
        }
    }

    @ViewBuilder
    private var status: some View {
        switch translation.status {
        case .working, .translated:
            EmptyView()
        case .original(let reason):
            Text(reason).modifier(FloatingBarSurface())
        case .needsDownload(let language):
            HStack(spacing: 10) {
                let pair = "\(PDFTranslation.name(of: language)) to \(PDFTranslation.name(of: translation.target))"
                Text("macOS needs to download \(pair) before it can translate this document.")
                Button("Download…") { download.ask(from: language, to: translation.target) }
            }
            .modifier(FloatingBarSurface())
        case .failed(let reason):
            HStack(spacing: 10) {
                Text("Part of this document could not be translated. \(reason)")
                Button("Try Again") { translation.retry() }
            }
            .modifier(FloatingBarSurface())
        }
    }
}

/// Why there is nothing to show.
struct TranslationProblemView: View {
    let problem: PDFTranslation.Problem
    let path: String?

    var body: some View {
        let name = path.map { ($0 as NSString).lastPathComponent } ?? "The document"
        let text: (title: String, detail: String) = switch problem {
        case .aiIsOff: ("AI features are off", "Turn them on in Settings to translate this document.")
        case .missing: ("Document not found", "\(name) was moved or deleted, so there is nothing to translate.")
        case .unreadable: ("Document can't be read", "\(name) may be damaged.")
        case .locked: ("PDF is locked", "Open \(name) and enter its password. The translation starts once it is unlocked.")
        case .copyingNotAllowed: ("Copying is not allowed", "The author of \(name) does not allow copying its text, so it can't be translated.")
        }
        ContentUnavailableView(text.title, systemImage: "translate", description: Text(verbatim: text.detail))
    }
}

extension TranslationSession.Configuration? {
    /// The same pair again asks again, after an earlier "no".
    mutating func ask(from source: Locale.Language, to target: Locale.Language) {
        if self?.source == source, self?.target == target {
            self?.invalidate()
        } else {
            self = .init(source: source, target: target)
        }
    }
}

extension View {
    /// macOS asks before it downloads a language, and shows the progress itself.
    func downloadsLanguages(_ download: TranslationSession.Configuration?, then finish: @escaping @MainActor () -> Void) -> some View {
        translationTask(download) { provided in
            nonisolated(unsafe) let session = provided
            try? await session.prepareTranslation()
            finish()
        }
    }
}
