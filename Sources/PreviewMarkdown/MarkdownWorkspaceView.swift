import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Unified Markdown editor + live WebKit preview.
public struct MarkdownWorkspaceView: View {
    @Binding public var text: String
    public let title: String
    private let fileURL: URL?
    @State private var locked = false
    public let baseDirectoryURL: URL?
    public var workspaceRootURL: URL?
    public var allowedImageRoots: [URL]?
    public let workspaceFileNames: [String]
    @Binding public var viewMode: MarkdownViewMode
    @ObservedObject public var controller: MarkdownEditorController
    @Binding public var armedFormat: MarkdownArmedFormat?
    public var isInsideWorkspace: Bool
    public var livePreviewImages: Bool
    public var loadRemoteImages: Bool
    public var contentWidth: MarkdownContentWidth
    public var renderHTML: Bool
    public var assetRevision: Int
    public var resolveImageURL: (@Sendable (String, Bool) -> URL?)?
    public var resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?
    public var onWikiLink: ((String) -> Void)?
    public var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
    public var onImageAction: ((InlineImageContextAction) -> Void)?
    public var onImageDrop: (([URL], Data?) -> String?)?
    public var onAsyncImageInsert: (([URL], Data?, NSRange, NSTextView) -> Void)?
    public var onPasteImages: (([ImagePastePayload], NSRange, NSTextView) -> Void)?
    public var onImagePasteError: ((String) -> Void)?
    public var onBlockedImageDropOrPaste: (() -> Void)?
    public var onEnableRemoteContent: (() -> Void)?
    public var onDocumentClick: (() -> Void)?

    @AppStorage("markdown.title") private var showTitle = true
    @Environment(\.isPictureInPicture) private var isPictureInPicture
    @AppStorage("markdown.status") private var showStatus = true
    @AppStorage("markdown.family") private var family = "System"
    @AppStorage("markdown.size") private var size = 16.0
    @AppStorage("markdown.width") private var width = 700.0
    @AppStorage("markdown.strictBreaks") private var strict = false
    @AppStorage("markdown.spelling") private var spelling = false
    @AppStorage(MarkdownLineNumbers.key) private var lineNumbers = MarkdownLineNumbers.off
    @AppStorage("markdown.vim") private var vim = false
    private let keepsBlankLines: Bool
    private let backlinks: Int?
    private let onRename: ((String) -> String?)?

    public init(
        text: Binding<String>,
        title: String,
        fileURL: URL? = nil,
        baseDirectoryURL: URL? = nil,
        workspaceRootURL: URL? = nil,
        allowedImageRoots: [URL]? = nil,
        workspaceFileNames: [String] = [],
        viewMode: Binding<MarkdownViewMode>,
        keepsBlankLines: Bool = false,
        controller: MarkdownEditorController,
        armedFormat: Binding<MarkdownArmedFormat?> = .constant(nil),
        isInsideWorkspace: Bool = true,
        livePreviewImages: Bool = true,
        loadRemoteImages: Bool = false,
        contentWidth: MarkdownContentWidth = .readable,
        renderHTML: Bool = true,
        assetRevision: Int = 0,
        resolveImageURL: (@Sendable (String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil,
        onWikiLink: ((String) -> Void)? = nil,
        onLinkClick: ((MarkdownRenderedLinkClick) -> Void)? = nil,
        onImageAction: ((InlineImageContextAction) -> Void)? = nil,
        onImageDrop: (([URL], Data?) -> String?)? = nil,
        onAsyncImageInsert: (([URL], Data?, NSRange, NSTextView) -> Void)? = nil,
        onPasteImages: (([ImagePastePayload], NSRange, NSTextView) -> Void)? = nil,
        onImagePasteError: ((String) -> Void)? = nil,
        onBlockedImageDropOrPaste: (() -> Void)? = nil,
        onEnableRemoteContent: (() -> Void)? = nil,
        onDocumentClick: (() -> Void)? = nil,
        backlinks: Int? = nil,
        onRename: ((String) -> String?)? = nil
    ) {
        self.keepsBlankLines = keepsBlankLines
        self.backlinks = backlinks
        self.onRename = onRename
        self._text = text
        self.title = title
        self.fileURL = fileURL
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceRootURL = workspaceRootURL
        self.allowedImageRoots = allowedImageRoots
        self.workspaceFileNames = workspaceFileNames
        self._viewMode = viewMode
        self.controller = controller
        self._armedFormat = armedFormat
        self.isInsideWorkspace = isInsideWorkspace
        self.livePreviewImages = livePreviewImages
        self.loadRemoteImages = loadRemoteImages
        self.contentWidth = contentWidth
        self.renderHTML = renderHTML
        self.assetRevision = assetRevision
        self.resolveImageURL = resolveImageURL
        self.resolveLinkMeta = resolveLinkMeta
        self.onWikiLink = onWikiLink
        self.onLinkClick = onLinkClick
        self.onImageAction = onImageAction
        self.onImageDrop = onImageDrop
        self.onAsyncImageInsert = onAsyncImageInsert
        self.onPasteImages = onPasteImages
        self.onImagePasteError = onImagePasteError
        self.onBlockedImageDropOrPaste = onBlockedImageDropOrPaste
        self.onEnableRemoteContent = onEnableRemoteContent
        self.onDocumentClick = onDocumentClick
    }

    public var body: some View {
        let readOnly = locked || viewMode == .readOnly
        let inlineTitle = showTitle ? MarkdownPDFExporter.cleanTitleBaseName(from: title) : nil
        let editorView = MarkdownEditorView(
            text: $text,
            inlineTitle: inlineTitle,
            onRename: readOnly ? nil : onRename,
            readOnly: readOnly,
            keepsBlankLines: keepsBlankLines,
            renderHTML: renderHTML,
            workspaceFileNames: workspaceFileNames,
            controller: controller,
            armedFormat: armedFormat,
            isInsideWorkspace: isInsideWorkspace,
            highlightMode: .livePreview,
            livePreviewImages: livePreviewImages,
            loadRemoteImages: loadRemoteImages,
            assetRevision: assetRevision,
            noteBaseDirectory: baseDirectoryURL,
            noteWorkspaceRoot: workspaceRootURL,
            onResolveImage: resolveImageURL,
            resolveLinkMeta: resolveLinkMeta,
            onLinkClick: onLinkClick,
            onImageAction: onImageAction,
            onEscapePressed: {
                armedFormat = nil
            },
            onImageDrop: onImageDrop,
            onAsyncImageInsert: onAsyncImageInsert,
            onPasteImages: onPasteImages,
            onImagePasteError: onImagePasteError,
            onBlockedImageDropOrPaste: onBlockedImageDropOrPaste,
            onDocumentClick: onDocumentClick
        )
        let previewView = MarkdownWebPreviewView(
            markdown: text,
            title: title,
            inlineTitle: inlineTitle,
            baseDirectoryURL: baseDirectoryURL,
            workspaceRootURL: workspaceRootURL,
            allowedImageRoots: allowedImageRoots,
            isInsideWorkspace: isInsideWorkspace,
            loadRemoteImages: loadRemoteImages,
            contentWidth: contentWidth,
            renderHTML: renderHTML,
            assetRevision: assetRevision,
            controller: controller,
            resolveImageURL: resolveImageURL,
            resolveLinkMeta: resolveLinkMeta,
            onWikiLink: onWikiLink,
            onLinkClick: onLinkClick,
            onSelectMissingImageSyntax: { syntax in
                if let tv = controller.textView {
                    let ns = tv.string as NSString
                    let range = ns.range(of: syntax)
                    if range.location != NSNotFound {
                        tv.window?.makeFirstResponder(tv)
                        tv.setSelectedRange(range)
                        tv.scrollRangeToVisible(range)
                    }
                }
            },
            onEnableRemoteContent: onEnableRemoteContent,
            onDocumentClick: onDocumentClick
        )
        .pdfEmbedCallbacks(
            onOpen: { url in onImageAction?(.openInNewTab(url)) },
            onResize: { embed, height in
                guard !readOnly else { return }
                let source = text as NSString
                guard embed.range.upperBound <= source.length, source.substring(with: embed.range) == embed.source else { return }
                text = source.replacingCharacters(in: embed.range, with: embed.resizing(to: height))
            },
            onEdit: { embed in
                controller.revealTextMatch(embed.range)
            }
        )

        ZStack(alignment: .bottomLeading) {
            MarkdownSplitEditorView(
                editor: editorView,
                preview: previewView,
                showsPreview: false
            )
            .task(id: fileURL) {
                guard let fileURL else { locked = false; return }
                let result = await Task.detached(priority: .utility) {
                    let info = try? fileURL.resourceValues(forKeys: [.isWritableKey, .isUserImmutableKey, .isSystemImmutableKey])
                    return info?.isWritable == false || info?.isUserImmutable == true || info?.isSystemImmutable == true
                }.value
                if !Task.isCancelled { locked = result }
            }
            .overlay(alignment: .bottomTrailing) {
                if showStatus && !isPictureInPicture {
                    MarkdownStatusView(text: text, controller: controller, backlinks: backlinks)
                        .padding(.vertical, 14)
                        // Clear of the scroll bar, which can always be visible.
                        .padding(.trailing, 28)
                }
            }

            if !readOnly, let armedFormat {
                HStack(spacing: 6) {
                    Text("\(armedFormat.displayName) Armed — select text to apply")
                        .font(.caption.weight(.medium))
                    Button("Done") {
                        self.armedFormat = nil
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: Capsule())
                .padding(14)
            }
        }
    }
}
