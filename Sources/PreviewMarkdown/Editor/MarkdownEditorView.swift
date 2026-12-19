import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

public struct MarkdownEditorView: NSViewRepresentable {
    @Binding public var text: String
    public var inlineTitle: String?
    public var workspaceFileNames: [String]
    public var controller: MarkdownEditorController?
    public var armedFormat: MarkdownArmedFormat?
    public var isInsideWorkspace: Bool
    public var livePreviewImages: Bool
    public var loadRemoteImages: Bool
    public var assetRevision: Int
    public var noteBaseDirectory: URL?
    public var noteWorkspaceRoot: URL?
    public var onResolveImage: ((String, Bool) -> URL?)?
    public var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
    public var onImageAction: ((InlineImageContextAction) -> Void)?
    public var onCompletionMatchChanged: ((MarkdownCompletionMatch?) -> Void)?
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
        workspaceFileNames: [String] = [],
        controller: MarkdownEditorController? = nil,
        armedFormat: MarkdownArmedFormat? = nil,
        isInsideWorkspace: Bool = true,
        livePreviewImages: Bool = true,
        loadRemoteImages: Bool = false,
        assetRevision: Int = 0,
        noteBaseDirectory: URL? = nil,
        noteWorkspaceRoot: URL? = nil,
        onResolveImage: ((String, Bool) -> URL?)? = nil,
        onLinkClick: ((MarkdownRenderedLinkClick) -> Void)? = nil,
        onImageAction: ((InlineImageContextAction) -> Void)? = nil,
        onCompletionMatchChanged: ((MarkdownCompletionMatch?) -> Void)? = nil,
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
        self.workspaceFileNames = workspaceFileNames
        self.controller = controller
        self.armedFormat = armedFormat
        self.isInsideWorkspace = isInsideWorkspace
        self.livePreviewImages = livePreviewImages
        self.loadRemoteImages = loadRemoteImages
        self.assetRevision = assetRevision
        self.noteBaseDirectory = noteBaseDirectory
        self.noteWorkspaceRoot = noteWorkspaceRoot
        self.onResolveImage = onResolveImage
        self.onLinkClick = onLinkClick
        self.onImageAction = onImageAction
        self.onCompletionMatchChanged = onCompletionMatchChanged
        self.onEscapePressed = onEscapePressed
        self.onImageDrop = onImageDrop
        self.onAsyncImageInsert = onAsyncImageInsert
        self.onPasteImages = onPasteImages
        self.onImagePasteError = onImagePasteError
        self.onBlockedImageDropOrPaste = onBlockedImageDropOrPaste
        self.onDocumentClick = onDocumentClick
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        context.coordinator.clickMonitor = DocumentClickMonitor(view: scrollView, onClick: onDocumentClick)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.textBackgroundColor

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
        textView.isContinuousSpellCheckingEnabled = true
        // Estimated heights jump as TextKit lays out styled paragraphs during edits.
        textView.layoutManager?.allowsNonContiguousLayout = false
        textView.textContainerInset = NSSize(width: 28, height: 24)
        textView.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        // Match the trailing empty line to the highlighted paragraphs before the first click.
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.35
        textView.defaultParagraphStyle = paragraphStyle
        textView.typingAttributes[.paragraphStyle] = paragraphStyle
        textView.backgroundColor = NSColor.textBackgroundColor
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.setInlineTitle(inlineTitle)

        textView.onPDFLinkHover = { [weak coordinator] point, command in
            coordinator?.hoverPDFLink(at: point, command: command)
        }
        if let controller {
            textView.isolatedUndoManager = controller.documentUndoManager
            controller.attachEditor(textView, text: text)
        } else {
            textView.string = text
        }
        textView.delegate = coordinator
        return textView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        applyUpdates(to: textView, coordinator: context.coordinator)
    }

    @MainActor
    func applyUpdates(to textView: NSTextView, coordinator: Coordinator) {
        let needsLiveRelayout =
            coordinator.parent.isInsideWorkspace != isInsideWorkspace
            || coordinator.parent.livePreviewImages != livePreviewImages
            || coordinator.parent.loadRemoteImages != loadRemoteImages
            || coordinator.parent.assetRevision != assetRevision
        coordinator.parent = self
        coordinator.clickMonitor?.onClick = onDocumentClick
        let currentIsDark = textView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let appearanceChanged = coordinator.lastIsDarkAppearance != currentIsDark
        if let mdTextView = textView as? MarkdownNSTextView {
            mdTextView.setInlineTitle(inlineTitle)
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
            let selected = textView.selectedRange()
            if let controller, textView.isEditable {
                controller.replaceTextFromModel(in: textView, with: text)
            } else {
                textView.string = text
            }
            coordinator.applyHighlighting(to: textView, cursor: selected.location)
            let clampedLoc = min(selected.location, (text as NSString).length)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
        } else if needsLiveRelayout || appearanceChanged {
            let selected = textView.selectedRange()
            coordinator.applyHighlighting(to: textView, cursor: selected.location)
            textView.setSelectedRange(selected)
        } else {
            coordinator.layoutVisibleImageCards()
        }
    }

    public static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.tearDown(scrollView: scrollView)
    }
}
