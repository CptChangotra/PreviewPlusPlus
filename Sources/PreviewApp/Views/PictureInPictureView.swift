import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewImage
import PreviewMarkdown
import PreviewPDF
import SwiftUI

/// The floating window's content: the document alone, with its controls only while the pointer is over it.
struct PictureInPictureView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PDFPageAppearance.defaultsKey) private var pdfPageAppearance = PDFPageAppearance.defaultAppearance
    // Not private: before Swift 6.4 that would make this view's memberwise initializer private too.
    var documentAppearances = DocumentAppearanceChoices()
    let picture: PictureInPicture
    let session: WorkspaceSessionController

    @State private var isHovered = false
    @State private var page = 0
    @State private var zoom = 1.0
    @State private var zoomMode = TabZoomMode.fitWidth
    @State private var rotation = 0.0

    private static let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    private static let barHeight: CGFloat = 38

    init(picture: PictureInPicture, session: WorkspaceSessionController) {
        self.picture = picture
        self.session = session
        _page = State(initialValue: picture.tab.pdfPageIndex)
        _zoomMode = State(initialValue: picture.tab.kind == .image ? .fitPage : .fitWidth)
        _rotation = State(initialValue: session.imageRotations[picture.tab.id, default: 0])
    }

    var body: some View {
        let palette = session.epubPalette(for: picture.tab, systemIsDark: colorScheme == .dark)
        let fixedScheme = documentAppearances.colorScheme(for: picture.tab.kind)
        document
            .environment(\.isPictureInPicture, true)
            // Text starts below the controls. Pages and pictures use the whole window.
            .environment(\.documentTopInset, picture.tab.kind == .image || picture.tab.kind == .pdf ? 0 : Self.barHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette?.background ?? Color(nsColor: AppSurfaceColors.contentIslandBackground))
            .documentColorScheme(fixedScheme)
            .overlay(alignment: .top) { controls.environment(\.colorScheme, palette?.colorScheme ?? fixedScheme ?? colorScheme) }
            .clipShape(Self.shape)
            .overlay { Self.shape.strokeBorder(AppSurfaceColors.tabOutlineStroke, lineWidth: 1).allowsHitTesting(false) }
            .ignoresSafeArea()
            .tint(session.headerColor.swiftUIColor)
            .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { isHovered = inside } }
            .onChange(of: LiveContent(picture: picture, session: session)) { picture.sync() }
            .task(id: picture.liveTab?.id) {
                // The tab can be one that was restored and never shown.
                if let live = picture.liveTab { session.loadDocumentIfNeeded(for: live.id) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Picture in Picture, \(picture.tab.title)")
    }

    private var controls: some View {
        ZStack {
            // The whole strip moves the window, also while the controls are hidden.
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: 8) {
                    button("xmark", label: "Close Picture in Picture", help: "Close (Esc)") { session.closePicture(picture.id) }
                    Text(picture.tab.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 11)
                        .modifier(ToolbarGlassPill())
                        .allowsHitTesting(false)
                        .frame(maxWidth: .infinity)
                    button("pip.exit", label: "Back to Tab", help: "Back to Tab (⌃⌘P)") { session.returnPictureToTab(picture) }
                }
            }
            .padding(.horizontal, 6)
            .opacity(isHovered ? 1 : 0)
        }
        .frame(height: Self.barHeight)
    }

    private func button(_ symbol: String, label: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.8))
                .frame(width: ToolbarGlassPill.height)
                .modifier(ToolbarGlassPill())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(help)
    }

    @ViewBuilder
    private var document: some View {
        let tab = picture.tab
        if let error = picture.error {
            ContentUnavailableView("Could Not Open \(tab.title)", systemImage: "exclamationmark.document", description: Text(error))
        } else {
            switch tab.kind {
            case .pdf: pdf(tab)
            case .markdown: markdown(tab)
            case .text, .json:
                PlainTextEditorView(text: .constant(shownText(tab)), isJSON: tab.kind == .json, isEditable: false)
                    .modifier(StartsWhereTabIs(source: startPosition(tab), picture: picture))
            case .rtf:
                if let text = picture.richText { RichTextReader(text: text) } else { ProgressView() }
            case .image:
                ImageViewerView(url: tab.fileURL, zoomScale: $zoom, zoomMode: $zoomMode, rotationDegrees: $rotation)
            case .epub:
                if let epub = picture.epub {
                    EPUBReaderView(
                        document: epub,
                        chapterIndex: Binding(get: { picture.chapterIndex }, set: { picture.chapterIndex = $0 }),
                        zoomScale: $zoom,
                        appearance: .constant(session.epubAppearance(for: tab.id)),
                        initialCFI: session.epubInitialCFI(for: tab.id),
                        initialScrollY: session.epubInitialScrollY(for: tab.id),
                        initialScrollRatio: session.epubInitialScrollRatio(for: tab.id),
                        isFocused: false
                    )
                } else {
                    ProgressView()
                }
            case .graph, .translation, .unsupported:
                ContentUnavailableView("Unsupported File", systemImage: "doc", description: Text(tab.title))
            }
        }
    }

    @ViewBuilder
    private func pdf(_ tab: TabState) -> some View {
        let live = picture.liveTab?.id ?? tab.id
        PDFCanvasView(
            document: picture.pdf,
            currentPageIndex: $page,
            zoomScale: $zoom,
            zoomMode: $zoomMode,
            canvasBackgroundColor: AppSurfaceColors.contentIslandBackground,
            usesDarkPages: session.usesDarkPDFPages(for: tab, default: pdfPageAppearance, systemIsDark: colorScheme == .dark),
            documentRevision: session.pdfRevisions[live, default: 0],
            annotationRevision: session.pdfAnnotationRevisions[live, default: 0]
        )
    }

    private func markdown(_ tab: TabState) -> some View {
        MarkdownWorkspaceView(
            text: .constant(picture.text),
            title: tab.title,
            fileURL: tab.isUntitled ? nil : tab.fileURL,
            baseDirectoryURL: tab.isUntitled ? nil : tab.fileURL.deletingLastPathComponent(),
            workspaceRootURL: session.contentRoot(for: tab),
            allowedImageRoots: picture.imageRoots,
            workspaceFileNames: session.workspaceFileNames,
            viewMode: .constant(.readOnly),
            controller: picture.controller,
            isInsideWorkspace: session.isTabInsideWorkspace(tab),
            livePreviewImages: session.coordinator.appSettings.livePreviewImagesInEditMode,
            loadRemoteImages: session.shouldLoadRemoteMarkdownContent(for: tab.id),
            contentWidth: .readable,
            renderHTML: session.coordinator.appSettings.renderHTMLInMarkdown,
            assetRevision: session.markdownAssetRevision + (session.activeLinkIndex?.indexRevision ?? 0),
            resolveImageURL: picture.resolveImage,
            resolveLinkMeta: picture.resolveLinkMeta,
            // Links open in the workspace window and leave the picture as it is.
            onWikiLink: { session.openWikiLink($0, from: tab) },
            onLinkClick: { session.openMarkdownLink($0, from: tab) }
        )
        .modifier(StartsWhereTabIs(source: startPosition(tab), picture: picture))
    }

    private func shownText(_ tab: TabState) -> String {
        if tab.kind == .json, case .success(let formatted) = JSONDocumentFormatter.prettyPrint(picture.text) { return formatted }
        return picture.text
    }

    private func startPosition(_ tab: TabState) -> (() -> EditorScrollPosition?) {
        { session.markdownController(for: tab.id).textView?.scrollPosition }
    }
}

/// What the picture copies from the tab, compared to notice when there is something new.
private struct LiveContent: Equatable {
    let tab: TabState?
    let text: String?
    let document: ObjectIdentifier?
    let isEPUBLoaded: Bool
    let error: String?
    let links: Int

    @MainActor init(picture: PictureInPicture, session: WorkspaceSessionController) {
        let live = picture.liveTab
        tab = live
        text = live.flatMap { session.rtfDocuments[$0.id]?.text ?? session.markdownTexts[$0.id] }
        document = live.flatMap { session.pdfDocuments[$0.id].map(ObjectIdentifier.init) }
        isEPUBLoaded = live.map { session.epubDocuments[$0.id] != nil } ?? false
        error = live.flatMap { session.documentLoadErrors[$0.id] }
        links = session.markdownAssetRevision + (session.activeLinkIndex?.indexRevision ?? 0)
    }
}

/// Opens at the passage the tab was showing.
private struct StartsWhereTabIs: ViewModifier {
    let source: () -> EditorScrollPosition?
    let picture: PictureInPicture

    func body(content: Content) -> some View {
        content.onAppear {
            guard let start = source() else { return }
            // The editor joins the window after this, in the same turn.
            DispatchQueue.main.async {
                guard let root = picture.window?.contentView else { return }
                root.layoutSubtreeIfNeeded()
                root.firstTextView?.scroll(to: start)
            }
        }
    }
}

private extension NSView {
    var firstTextView: NSTextView? {
        if let view = self as? NSTextView { return view }
        for child in subviews { if let found = child.firstTextView { return found } }
        return nil
    }
}

/// Formatted text for reading. The editor's own storage stays with its tab.
private struct RichTextReader: NSViewRepresentable {
    @Environment(\.documentTopInset) private var topInset
    let text: NSAttributedString

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.backgroundColor = AppSurfaceColors.contentIslandBackground
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.backgroundColor = AppSurfaceColors.contentIslandBackground
            view.usesAdaptiveColorMappingForDarkAppearance = true
            view.textContainerInset = NSSize(width: 16, height: 12)
        }
        scroll.setDocumentTopInset(topInset)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, let storage = view.textStorage, !storage.isEqual(to: text) else { return }
        storage.setAttributedString(text)
    }
}
