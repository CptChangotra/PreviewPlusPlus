import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

public struct MarkdownEditorView: NSViewRepresentable {
    @Binding public var text: String
    var renderHTML = true
    var readOnly = false
    /// Leaves blank lines as tall as they are while editing, also in a read-only note.
    var keepsBlankLines = false
    var style = MarkdownStyle()
    var onRename: ((String) -> String?)?
    public var inlineTitle: String?
    public var workspaceFileNames: [String]
    public var controller: MarkdownEditorController?
    public var armedFormat: MarkdownArmedFormat?
    public var isInsideWorkspace: Bool
    public var highlightMode: MarkdownEditorHighlightMode
    public var livePreviewImages: Bool
    public var loadRemoteImages: Bool
    public var assetRevision: Int
    public var noteBaseDirectory: URL?
    public var noteWorkspaceRoot: URL?
    public var onResolveImage: ((String, Bool) -> URL?)?
    public var resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?
    public var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
    public var onImageAction: ((InlineImageContextAction) -> Void)?
    public var onEscapePressed: (() -> Void)?
    public var onImageDrop: (([URL], Data?) -> String?)?
    public var onAsyncImageInsert: (([URL], Data?, NSRange, NSTextView) -> Void)?
    public var onPasteImages: (([ImagePastePayload], NSRange, NSTextView) -> Void)?
    public var onImagePasteError: ((String) -> Void)?
    public var onBlockedImageDropOrPaste: (() -> Void)?
    public var onDocumentClick: (() -> Void)?

    public init(
        text: Binding<String>,
        inlineTitle: String? = nil,
        onRename: ((String) -> String?)? = nil,
        readOnly: Bool = false,
        keepsBlankLines: Bool = false,
        renderHTML: Bool = true,
        workspaceFileNames: [String] = [],
        controller: MarkdownEditorController? = nil,
        armedFormat: MarkdownArmedFormat? = nil,
        isInsideWorkspace: Bool = true,
        highlightMode: MarkdownEditorHighlightMode = .livePreview,
        livePreviewImages: Bool = true,
        loadRemoteImages: Bool = false,
        assetRevision: Int = 0,
        noteBaseDirectory: URL? = nil,
        noteWorkspaceRoot: URL? = nil,
        onResolveImage: ((String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil,
        onLinkClick: ((MarkdownRenderedLinkClick) -> Void)? = nil,
        onImageAction: ((InlineImageContextAction) -> Void)? = nil,
        onEscapePressed: (() -> Void)? = nil,
        onImageDrop: (([URL], Data?) -> String?)? = nil,
        onAsyncImageInsert: (([URL], Data?, NSRange, NSTextView) -> Void)? = nil,
        onPasteImages: (([ImagePastePayload], NSRange, NSTextView) -> Void)? = nil,
        onImagePasteError: ((String) -> Void)? = nil,
        onBlockedImageDropOrPaste: (() -> Void)? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self._text = text
        self.inlineTitle = inlineTitle
        self.onRename = onRename
        self.renderHTML = renderHTML
        self.readOnly = readOnly
        self.keepsBlankLines = keepsBlankLines
        self.workspaceFileNames = workspaceFileNames
        self.controller = controller
        self.armedFormat = armedFormat
        self.isInsideWorkspace = isInsideWorkspace
        self.highlightMode = highlightMode
        self.livePreviewImages = livePreviewImages
        self.loadRemoteImages = loadRemoteImages
        self.assetRevision = assetRevision
        self.noteBaseDirectory = noteBaseDirectory
        self.noteWorkspaceRoot = noteWorkspaceRoot
        self.onResolveImage = onResolveImage
        self.resolveLinkMeta = resolveLinkMeta
        self.onLinkClick = onLinkClick
        self.onImageAction = onImageAction
        self.onEscapePressed = onEscapePressed
        self.onImageDrop = onImageDrop
        self.onAsyncImageInsert = onAsyncImageInsert
        self.onPasteImages = onPasteImages
        self.onImagePasteError = onImagePasteError
        self.onBlockedImageDropOrPaste = onBlockedImageDropOrPaste
        self.onDocumentClick = onDocumentClick
    }

    /// The same lookup for the web renderer, which works off the main actor. Links and pictures share one index.
    var embeddedImageResolver: (@Sendable (String, Bool) -> URL?)? {
        guard let resolveLinkMeta else { return nil }
        return { path, isWikilink in resolveLinkMeta(path, isWikilink).url }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// The same configuration without the document or the window behind it, so that an editor kept
    /// off screen cannot hold either of them alive.
    func detached() -> MarkdownEditorView {
        MarkdownEditorView(
            text: .constant(""),
            inlineTitle: inlineTitle,
            readOnly: readOnly,
            keepsBlankLines: keepsBlankLines,
            renderHTML: renderHTML,
            workspaceFileNames: workspaceFileNames,
            isInsideWorkspace: isInsideWorkspace,
            highlightMode: highlightMode,
            livePreviewImages: livePreviewImages,
            loadRemoteImages: loadRemoteImages,
            assetRevision: assetRevision,
            noteBaseDirectory: noteBaseDirectory,
            noteWorkspaceRoot: noteWorkspaceRoot
        )
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        context.coordinator.clickMonitor = DocumentClickMonitor(view: scrollView, onClick: onDocumentClick)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = MarkdownStyle.background

        let textView = makeConfiguredTextView(coordinator: context.coordinator)
        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.observeScrollView(scrollView)
        context.coordinator.applyHighlighting(to: textView, cursor: textView.selectedRange().location)

        context.coordinator.observeUndoManager(textView.isolatedUndoManager)
        controller?.editorDidMount()
        return scrollView
    }

    @MainActor
    func makeConfiguredTextView(coordinator: Coordinator) -> MarkdownNSTextView {
        let textView = MarkdownNSTextView()
        textView.onMouseUpWithSelection = { [weak controller, weak coord = coordinator] in
            if let format = coord?.parent.armedFormat {
                controller?.applyArmedFormat(format)
            }
        }
        textView.onEscapePressed = { [weak coord = coordinator] in
            coord?.clearSelectedImage()
            coord?.parent.onEscapePressed?()
        }
        textView.isRichText = false
        textView.registerForDraggedTypes(textView.registeredDraggedTypes + [.fileURL, .png, .tiff, .init("public.jpeg")])
        textView.onImageDrop = onImageDrop
        textView.onAsyncImageInsert = onAsyncImageInsert
        textView.onPasteImages = onPasteImages
        textView.onImagePasteError = onImagePasteError
        textView.onBlockedImageDropOrPaste = onBlockedImageDropOrPaste
        textView.onLinkClick = onLinkClick
        textView.isInsideWorkspace = isInsideWorkspace
        textView.onClearImageSelection = { [weak coord = coordinator] in
            coord?.clearSelectedImage()
        }
        textView.onQuickLookSelectedImage = { [weak coord = coordinator] in
            coord?.quickLookSelectedImage() ?? false
        }
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isContinuousSpellCheckingEnabled = style.spelling && !readOnly
        // Estimated heights jump as TextKit lays out styled paragraphs during edits.
        textView.layoutManager?.allowsNonContiguousLayout = false
        textView.layoutManager?.delegate = coordinator
        let typesetter = MarkdownTypesetter()
        if let behavior = textView.layoutManager?.typesetterBehavior { typesetter.typesetterBehavior = behavior }
        textView.layoutManager?.typesetter = typesetter
        textView.textContainerInset = NSSize(width: 24, height: 24)
        textView.textContainer?.lineFragmentPadding = 0
        textView.font = style.font
        // Match the trailing empty line to the highlighted paragraphs before the first click.
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.minimumLineHeight = style.size * 1.5
        textView.defaultParagraphStyle = paragraphStyle
        textView.typingAttributes[.paragraphStyle] = paragraphStyle
        textView.backgroundColor = MarkdownStyle.background
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.setInlineTitle(inlineTitle, size: style.size, rename: onRename)

        textView.onLinkHover = { [weak coordinator] point, command in
            coordinator?.hoverLink(at: point, command: command)
        }
        if let controller {
            textView.isolatedUndoManager = controller.documentUndoManager
            controller.attachEditor(textView, text: text)
        } else {
            textView.string = text
            // AppKit leaves the caret behind the last character.
            textView.setSelectedRange(NSRange(location: 0, length: 0))
        }
        textView.isEditable = !readOnly
        textView.delegate = coordinator
        textView.applyEditorOptions(style)
        return textView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        applyUpdates(to: textView, coordinator: context.coordinator)
    }

    @MainActor
    func applyUpdates(to textView: NSTextView, coordinator: Coordinator) {
        let needsLiveRelayout =
            coordinator.parent.style != style
            || coordinator.parent.renderHTML != renderHTML
            || coordinator.parent.readOnly != readOnly
            || coordinator.parent.keepsBlankLines != keepsBlankLines
            || coordinator.parent.inlineTitle != inlineTitle
            || coordinator.parent.isInsideWorkspace != isInsideWorkspace
            || coordinator.parent.highlightMode != highlightMode
            || coordinator.parent.livePreviewImages != livePreviewImages
            || coordinator.parent.loadRemoteImages != loadRemoteImages
            || coordinator.parent.assetRevision != assetRevision
        if coordinator.parent.style.spelling != style.spelling || coordinator.parent.readOnly != readOnly { textView.isContinuousSpellCheckingEnabled = style.spelling && !readOnly }
        if textView.isEditable == readOnly { textView.isEditable = !readOnly }
        coordinator.parent = self
        coordinator.clickMonitor?.onClick = onDocumentClick
        let currentIsDark = textView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let appearanceChanged = coordinator.lastIsDarkAppearance != currentIsDark
        if let mdTextView = textView as? MarkdownNSTextView {
            mdTextView.applyEditorOptions(style)
            mdTextView.setInlineTitle(inlineTitle, size: style.size, rename: onRename)
            mdTextView.onImageDrop = onImageDrop
            mdTextView.onAsyncImageInsert = onAsyncImageInsert
            mdTextView.onPasteImages = onPasteImages
            mdTextView.onImagePasteError = onImagePasteError
            mdTextView.onBlockedImageDropOrPaste = onBlockedImageDropOrPaste
            mdTextView.onLinkClick = onLinkClick
            mdTextView.isInsideWorkspace = isInsideWorkspace
        }
        controller?.textView = textView
        guard !textView.hasMarkedText() else { return }

        if !textView.string.utf16.elementsEqual(text.utf16) {
            textView.keepingPlace {
                if let controller, textView.isEditable {
                    controller.replaceTextFromModel(in: textView, with: text)
                } else {
                    textView.string = text
                }
            } restyle: { cursor in
                coordinator.applyHighlighting(to: textView, cursor: cursor)
            }
        } else if needsLiveRelayout || appearanceChanged {
            let selected = textView.selectedRange()
            coordinator.applyHighlighting(to: textView, cursor: selected.location)
            textView.setSelectedRange(selected)
        }
    }

    public static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.tearDown(scrollView: scrollView)
    }
}
