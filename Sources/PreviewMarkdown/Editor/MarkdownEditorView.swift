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

        let textView = MarkdownNSTextView()
        textView.onMouseUpWithSelection = { [weak controller, weak coord = context.coordinator] in
            if let format = coord?.parent.armedFormat {
                controller?.applyArmedFormat(format)
            }
        }
        textView.onEscapePressed = { [weak coord = context.coordinator] in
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
        textView.onClearImageSelection = { [weak coord = context.coordinator] in
            coord?.clearSelectedImage()
        }
        textView.onQuickLookSelectedImage = { [weak coord = context.coordinator] in
            coord?.quickLookSelectedImage() ?? false
        }
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isContinuousSpellCheckingEnabled = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        textView.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.backgroundColor = NSColor.textBackgroundColor
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.setInlineTitle(inlineTitle)

        textView.onPDFLinkHover = { [weak coordinator = context.coordinator] point, command in
            coordinator?.hoverPDFLink(at: point, command: command)
        }
        textView.delegate = context.coordinator
        textView.string = text
        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.observeScrollView(scrollView)
        context.coordinator.applyHighlighting(to: textView, cursor: 0)

        controller?.textView = textView
        context.coordinator.observeUndoManager(textView.isolatedUndoManager)
        controller?.editorDidMount()
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let needsLiveRelayout =
            context.coordinator.parent.isInsideWorkspace != isInsideWorkspace
            || context.coordinator.parent.livePreviewImages != livePreviewImages
            || context.coordinator.parent.loadRemoteImages != loadRemoteImages
            || context.coordinator.parent.assetRevision != assetRevision
        context.coordinator.parent = self
        context.coordinator.clickMonitor?.onClick = onDocumentClick
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let currentIsDark = textView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let appearanceChanged = context.coordinator.lastIsDarkAppearance != currentIsDark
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

        if !textView.string.utf16.elementsEqual(text.utf16) {
            let selected = textView.selectedRange()
            textView.string = text
            context.coordinator.applyHighlighting(to: textView, cursor: selected.location)
            let clampedLoc = min(selected.location, (text as NSString).length)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
        } else if needsLiveRelayout || appearanceChanged {
            let selected = textView.selectedRange()
            context.coordinator.applyHighlighting(to: textView, cursor: selected.location)
            textView.setSelectedRange(selected)
        } else {
            context.coordinator.layoutVisibleImageCards()
        }
    }

    public static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.tearDown(scrollView: scrollView)
    }
}
