import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

public enum MarkdownArmedFormat: String, Sendable {
    case bold
    case italic
    case inlineCode

    public var marker: String {
        switch self {
        case .bold: "**"
        case .italic: "*"
        case .inlineCode: "`"
        }
    }

    public var displayName: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .inlineCode: "Inline Code"
        }
    }
}

public struct MarkdownHeadingScrollRequest: Equatable, Sendable {
    public let id = UUID()
    public let slug: String
    public let lineNumber: Int?
    public let characterLocation: Int?

    public init(slug: String, lineNumber: Int? = nil, characterLocation: Int? = nil) {
        self.slug = slug
        self.lineNumber = lineNumber
        self.characterLocation = characterLocation
    }
}

public struct MarkdownRenderedLinkClick: Sendable {
    public let target: String
    public let isWikilink: Bool
    public let openInNewTab: Bool

    public init(target: String, isWikilink: Bool, openInNewTab: Bool) {
        self.target = target
        self.isWikilink = isWikilink
        self.openInNewTab = openInNewTab
    }
}

/// Controller bridge so the right inspector or menu commands can trigger Markdown formatting actions.
@MainActor
public final class MarkdownEditorController: ObservableObject {
    public weak var textView: NSTextView?
    public weak var webView: WKWebView?
    public var onUndoStateChanged: (() -> Void)?
    public var onEditingEnded: (() -> Void)?
    @Published public var headingScrollRequest: MarkdownHeadingScrollRequest?
    private let autocompleteEngine = MarkdownAutocompleteEngine()
    private let highlighter = MarkdownSyntaxHighlighter()
    private let fallbackUndoManager = UndoManager()
    private var pendingTextMatch: NSRange?

    public init() {}

    public func scrollToHeading(slug: String, lineNumber: Int? = nil, characterLocation: Int? = nil) {
        headingScrollRequest = MarkdownHeadingScrollRequest(
            slug: slug,
            lineNumber: lineNumber,
            characterLocation: characterLocation
        )
        if let textView {
            scrollEditorToHeading(in: textView, slug: slug, lineNumber: lineNumber, characterLocation: characterLocation)
        }
    }

    private func scrollEditorToHeading(in textView: NSTextView, slug: String, lineNumber: Int?, characterLocation: Int?) {
        let ns = textView.string as NSString
        var targetLoc: Int? = characterLocation
        if targetLoc == nil, let lineNumber, lineNumber >= 1 {
            var currentLine = 1
            var offset = 0
            while offset < ns.length && currentLine < lineNumber {
                offset = ns.lineRange(for: NSRange(location: offset, length: 0)).upperBound
                currentLine += 1
            }
            targetLoc = offset
        }
        if targetLoc == nil {
            let parsed = WorkspaceLinkParser.parse(markdown: textView.string)
            targetLoc = parsed.headings.first(where: { $0.slug == slug })?.characterLocation
        }
        guard let loc = targetLoc, loc <= ns.length else { return }
        let lineRange = ns.lineRange(for: NSRange(location: loc, length: 0))
        textView.scrollRangeToVisible(lineRange)
        textView.setSelectedRange(NSRange(location: loc, length: 0))
        textView.showFindIndicator(for: lineRange)
    }

    public var hasSelection: Bool {
        (textView?.selectedRange().length ?? 0) > 0
    }

    private var activeUndoManager: UndoManager {
        textView?.undoManager ?? fallbackUndoManager
    }

    public var canUndo: Bool {
        activeUndoManager.canUndo
    }

    public var canRedo: Bool {
        activeUndoManager.canRedo
    }

    public func undo() {
        activeUndoManager.undo()
        onUndoStateChanged?()
    }

    public func redo() {
        activeUndoManager.redo()
        onUndoStateChanged?()
    }

    public func resetUndoHistory() {
        activeUndoManager.removeAllActions()
        onUndoStateChanged?()
    }

    public func revealTextMatch(_ range: NSRange) {
        guard let textView else {
            pendingTextMatch = range
            return
        }
        pendingTextMatch = nil
        guard range.upperBound <= textView.string.utf16.count else { return }
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        textView.showFindIndicator(for: range)
    }

    func editorDidMount() {
        if let match = pendingTextMatch { revealTextMatch(match) }
    }

    public func printDocument() {
        if let webView {
            let op = webView.printOperation(with: NSPrintInfo.shared)
            op.showsPrintPanel = true
            op.showsProgressPanel = true
            op.run()
        } else if let textView {
            textView.printView(nil)
        }
    }

    public func exportPDF(to url: URL) async throws {
        if let webView {
            let data = try await webView.pdf()
            try data.write(to: url, options: .atomic)
            return
        }
        let fallbackMarkdown = textView?.string ?? ""
        try await exportPDF(markdown: fallbackMarkdown, title: url.deletingPathExtension().lastPathComponent, baseDirectoryURL: url.deletingLastPathComponent(), to: url)
    }

    public func exportPDF(
        markdown: String,
        title: String,
        baseDirectoryURL: URL?,
        to url: URL
    ) async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.setURLSchemeHandler(MarkdownLocalImages(), forURLScheme: MarkdownLocalImages.scheme)
        let offscreen = WKWebView(frame: NSRect(x: 0, y: 0, width: 794, height: 1123), configuration: config)
        offscreen.appearance = NSAppearance(named: .aqua)

        let html = MarkdownHTMLRenderer(baseDirectoryURL: baseDirectoryURL).renderDocument(markdown, title: title)
        let loader = OffscreenWebViewLoadDelegate()
        offscreen.navigationDelegate = loader
        try await loader.load(html: html, baseURL: baseDirectoryURL, in: offscreen)
        if MermaidPreview.hasDiagrams(html) {
            try await MermaidPreview.render(in: offscreen)
        }
        if MathJaxPreview.hasMath(html) {
            try await MathJaxPreview.render(in: offscreen)
        }
        try await Task.sleep(for: .milliseconds(60))

        let data = try await offscreen.pdf()
        try MarkdownPDFConversion.pdfData(data, preserving: markdown).write(to: url, options: .atomic)
    }

    public func toggleBold() { applyWrap("**") }
    public func toggleItalic() { applyWrap("*") }
    public func toggleInlineCode() { applyWrap("`") }

    public func applyArmedFormat(_ format: MarkdownArmedFormat) {
        applyWrap(format.marker, collapseSelectionToEnd: true)
    }

    public func insertPrefixAtCurrentLine(_ prefix: String) {
        guard let textView else { return }
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        replaceTextUndoably(in: textView, range: NSRange(location: lineRange.location, length: 0), with: prefix)
    }

    public func insertSnippet(_ snippet: String) {
        guard let textView else { return }
        replaceTextUndoably(in: textView, range: textView.selectedRange(), with: snippet)
    }

    public func formatDocument(updating textBinding: Binding<String>) {
        let current = textView?.string ?? textBinding.wrappedValue
        let formatted = autocompleteEngine.formatDocument(current)
        if let textView, textView.string != formatted {
            let previousLoc = min(textView.selectedRange().location, (formatted as NSString).length)
            let fullRange = NSRange(location: 0, length: (textView.string as NSString).length)
            replaceTextUndoably(in: textView, range: fullRange, with: formatted)
            textView.setSelectedRange(NSRange(location: previousLoc, length: 0))
        }
        textBinding.wrappedValue = formatted
    }

    private func applyWrap(_ marker: String, collapseSelectionToEnd: Bool = false) {
        guard let textView else { return }
        let sel = textView.selectedRange()
        let selected = (textView.string as NSString).substring(with: sel)
        let replacement: String
        let targetRange: NSRange

        if selected.hasPrefix(marker) && selected.hasSuffix(marker) && selected.count >= marker.count * 2 {
            let inner = String(selected.dropFirst(marker.count).dropLast(marker.count))
            replacement = inner
            targetRange = NSRange(location: sel.location, length: (inner as NSString).length)
        } else {
            replacement = "\(marker)\(selected)\(marker)"
            if selected.isEmpty {
                targetRange = NSRange(location: sel.location + (marker as NSString).length, length: 0)
            } else {
                targetRange = NSRange(location: sel.location, length: (replacement as NSString).length)
            }
        }

        replaceTextUndoably(in: textView, range: sel, with: replacement)
        if collapseSelectionToEnd {
            textView.setSelectedRange(NSRange(location: targetRange.upperBound, length: 0))
        } else {
            textView.setSelectedRange(targetRange)
        }
    }

    private func replaceTextUndoably(in textView: NSTextView, range: NSRange, with replacement: String) {
        if let nativeUndo = textView.undoManager, nativeUndo !== fallbackUndoManager {
            textView.breakUndoCoalescing()
            textView.insertText(replacement, replacementRange: range)
            if let storage = textView.textStorage {
                highlighter.applyHighlighting(to: storage, roundedCodeBlocks: textView is MarkdownNSTextView)
            }
        } else {
            let nsText = textView.string as NSString
            let previousSubstring = nsText.substring(with: range)
            let newRange = NSRange(location: range.location, length: (replacement as NSString).length)
            applyDirectReplacement(in: textView, range: range, with: replacement, restoreRange: newRange, undoPrevious: previousSubstring)
        }
    }

    private func applyDirectReplacement(
        in textView: NSTextView,
        range: NSRange,
        with replacement: String,
        restoreRange: NSRange,
        undoPrevious: String
    ) {
        textView.textStorage?.replaceCharacters(in: range, with: replacement)
        if let storage = textView.textStorage {
            highlighter.applyHighlighting(to: storage, roundedCodeBlocks: textView is MarkdownNSTextView)
        }
        textView.setSelectedRange(restoreRange)
        textView.didChangeText()

        let inverseRange = NSRange(location: range.location, length: (replacement as NSString).length)
        fallbackUndoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated{
            target.applyDirectReplacement(
                in: textView,
                range: inverseRange,
                with: undoPrevious,
                restoreRange: range,
                undoPrevious: replacement
            )
            }
        }
    }
}

final class MarkdownNSTextView: NSTextView {
    var onMouseUpWithSelection: (() -> Void)?
    var onEscapePressed: (() -> Void)?
    var onImageDrop: (([URL], Data?) -> String?)?
    var onAsyncImageInsert: (([URL], Data?, NSRange, NSTextView) -> Void)?
    var onBlockedImageDropOrPaste: (() -> Void)?
    var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
    var onClearImageSelection: (() -> Void)?
    var onQuickLookSelectedImage: (() -> Bool)?
    var isInsideWorkspace = true
    let isolatedUndoManager = UndoManager()

    var onPDFLinkHover: ((CGPoint, Bool) -> Void)?
    private var pdfTrackingArea: NSTrackingArea?
    private var pdfModifierMonitor: Any?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pdfTrackingArea { removeTrackingArea(pdfTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self
        )
        addTrackingArea(area)
        pdfTrackingArea = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let pdfModifierMonitor { NSEvent.removeMonitor(pdfModifierMonitor) }
        pdfModifierMonitor = nil
        guard window != nil else { return }
        pdfModifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if let self, let window, event.window === window {
                let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                onPDFLinkHover?(point, visibleRect.contains(point) && event.modifierFlags.contains(.command))
            }
            return event
        }
    }

    override func mouseMoved(with event: NSEvent) {
        onPDFLinkHover?(convert(event.locationInWindow, from: nil), event.modifierFlags.contains(.command))
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        onPDFLinkHover?(.zero, false)
        super.mouseExited(with: event)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let maxLineWidth: CGFloat = 680
        let targetInsetX = max(28, floor((newSize.width - maxLineWidth) / 2))
        if abs(textContainerInset.width - targetInsetX) > 1 {
            textContainerInset = NSSize(width: targetInsetX, height: 24)
        }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let storage = textStorage, storage.length > 0,
              let layout = layoutManager, let container = textContainer else { return }

        let origin = textContainerOrigin
        let radius: CGFloat = 8
        // Include neighboring lines so a partial repaint doesn't create corners mid-block.
        let rows = CGRect(x: 0, y: rect.minY - origin.y, width: container.size.width, height: rect.height)
            .insetBy(dx: 0, dy: -(radius + 2))
        let glyphs = layout.glyphRange(forBoundingRect: rows, in: container)
        guard glyphs.length > 0 else { return }
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: rect).addClip()
        CodeSyntaxHighlighter.codeBlockBackgroundNSColor(isDarkAppearance: isDark).setFill()
        storage.enumerateAttribute(.markdownCodeBlock, in: characters) { value, range, _ in
            guard value != nil else { return }
            let blockGlyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard blockGlyphs.length > 0 else { return }
            let first = layout.lineFragmentRect(forGlyphAt: blockGlyphs.location, effectiveRange: nil)
            let last = layout.lineFragmentRect(forGlyphAt: blockGlyphs.upperBound - 1, effectiveRange: nil)
            let block = CGRect(x: origin.x, y: origin.y + first.minY,
                               width: container.size.width, height: last.maxY - first.minY)
                .insetBy(dx: -3, dy: 1)
            NSBezierPath(roundedRect: block, xRadius: radius, yRadius: radius).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), let onLinkClick {
            let point = convert(event.locationInWindow, from: nil)
            let charIdx = characterIndexForInsertion(at: point)
            let parsed = WorkspaceLinkParser.parse(markdown: string)
            if let hit = parsed.links.first(where: {
                charIdx >= $0.rangeLocation && charIdx < ($0.rangeLocation + $0.rangeLength)
            }) {
                onLinkClick(MarkdownRenderedLinkClick(
                    target: hit.rawTarget,
                    isWikilink: hit.isWikilink,
                    openInNewTab: true
                ))
                return
            }
        }
        onClearImageSelection?()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49, onQuickLookSelectedImage?() == true {
            return
        }
        super.keyDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if selectedRange().length > 0 {
            onMouseUpWithSelection?()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        let files = imageFiles(on: board)
        if !files.isEmpty {
            handleImagePayload(files: files, imageData: nil, insertAt: selectedRange())
            return
        }
        if board.availableType(from: [.string]) == nil,
           let rawData = pastedImageData(from: board) {
            handleImagePayload(files: [], imageData: rawData, insertAt: selectedRange())
            return
        }
        super.paste(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptsImageDrop(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptsImageDrop(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        acceptsImageDrop(sender.draggingPasteboard) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        guard acceptsImageDrop(board) else { return super.performDragOperation(sender) }
        let files = imageFiles(on: board)
        let imageData = files.isEmpty ? pastedImageData(from: board) : nil
        let point = convert(sender.draggingLocation, from: nil)
        let index = min(characterIndexForInsertion(at: point), (string as NSString).length)
        return handleImagePayload(files: files, imageData: imageData, insertAt: NSRange(location: index, length: 0))
    }

    @discardableResult
    private func handleImagePayload(files: [URL], imageData: Data?, insertAt range: NSRange) -> Bool {
        guard isInsideWorkspace else {
            onBlockedImageDropOrPaste?()
            return false
        }
        if let onAsyncImageInsert {
            onAsyncImageInsert(files, imageData, range, self)
            return true
        }
        guard let onImageDrop, let markdown = onImageDrop(files, imageData) else { return false }
        breakUndoCoalescing()
        insertText(markdown, replacementRange: range)
        return true
    }

    private func acceptsImageDrop(_ board: NSPasteboard) -> Bool {
        (onAsyncImageInsert != nil || onImageDrop != nil || !isInsideWorkspace) && (
            !imageFiles(on: board).isEmpty ||
            (board.availableType(from: [.fileURL]) == nil && board.availableType(from: [.png, .tiff, .init("public.jpeg")]) != nil)
        )
    }

    private func pastedImageData(from board: NSPasteboard) -> Data? {
        if let png = board.data(forType: .png) { return png }
        if let tiff = board.data(forType: .tiff) ?? NSImage(pasteboard: board)?.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff) {
            return rep.representation(using: .png, properties: [:])
        }
        return nil
    }

    private func imageFiles(on board: NSPasteboard) -> [URL] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return files.filter {
            let ext = $0.pathExtension.lowercased()
            return WorkspaceLinkParser.isImageExtension(ext)
                || (UTType(filenameExtension: ext)?.conforms(to: .image) == true)
        }
    }
}

public struct MarkdownEditorView: NSViewRepresentable {
    @Binding public var text: String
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
    public var onBlockedImageDropOrPaste: (() -> Void)?
    public var onDocumentClick: (() -> Void)?

    public init(
        text: Binding<String>,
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
        onBlockedImageDropOrPaste: (() -> Void)? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self._text = text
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
        textView.onMouseUpWithSelection = { [weak controller] in
            if let format = context.coordinator.parent.armedFormat {
                controller?.applyArmedFormat(format)
            }
        }
        textView.onEscapePressed = {
            context.coordinator.clearSelectedImage()
            context.coordinator.parent.onEscapePressed?()
        }
        textView.isRichText = false
        textView.registerForDraggedTypes(textView.registeredDraggedTypes + [.fileURL, .png, .tiff, .init("public.jpeg")])
        textView.onImageDrop = onImageDrop
        textView.onAsyncImageInsert = onAsyncImageInsert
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
            mdTextView.onImageDrop = onImageDrop
            mdTextView.onAsyncImageInsert = onAsyncImageInsert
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

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        struct LiveImageEntry {
            let image: MarkdownParsedImage
            let resolvedURL: URL?
            let displaySize: CGSize
            let paragraphRange: NSRange
        }

        var parent: MarkdownEditorView
        var clickMonitor: DocumentClickMonitor?
        weak var textView: NSTextView?
        let highlighter = MarkdownSyntaxHighlighter()
        let autocomplete = MarkdownAutocompleteEngine()
        private var isUpdatingInternally = false
        private var previouslyHighlighted = false
        var lastIsDarkAppearance: Bool?
        private var pdfEmbeds: [MarkdownPDFEmbed] = []
        private var activePDFBlocks: [Int: EmbeddedPDFBlockView] = [:]
        private var pdfBlockViewports: [Int: EmbeddedPDFViewport] = [:]
        private let pdfResolver = MarkdownPDFResolver()
        private let pdfHoverPreview = FileHoverPreview()
        private var liveImages: [LiveImageEntry] = []
        private var activeCardViews: [Int: InlineMarkdownImageCardView] = [:]
        private var selectedSyntaxRange: NSRange?
        nonisolated(unsafe) private var undoObservers: [NSObjectProtocol] = []
        nonisolated(unsafe) private var layoutObservers: [NSObjectProtocol] = []

        init(parent: MarkdownEditorView) {
            self.parent = parent
        }

        deinit {
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
            for token in layoutObservers {
                NotificationCenter.default.removeObserver(token)
            }
        }

        func observeScrollView(_ scrollView: NSScrollView) {
            for token in layoutObservers {
                NotificationCenter.default.removeObserver(token)
            }
            layoutObservers.removeAll()
            scrollView.contentView.postsBoundsChangedNotifications = true
            let boundsToken = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.layoutVisibleImageCards()
                }
            }
            layoutObservers.append(boundsToken)

            if let docView = scrollView.documentView {
                docView.postsFrameChangedNotifications = true
                let frameToken = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: docView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.relayoutLivePreviewHeightsAndCards()
                    }
                }
                layoutObservers.append(frameToken)
            }
        }

        func clearSelectedImage() {
            guard selectedSyntaxRange != nil else { return }
            selectedSyntaxRange = nil
            layoutVisibleImageCards()
        }

        func quickLookSelectedImage() -> Bool {
            guard let selectedSyntaxRange else { return false }
            guard let entry = liveImages.first(where: {
                NSEqualRanges(NSRange(location: $0.image.rangeLocation, length: $0.image.rangeLength), selectedSyntaxRange)
            }), let url = entry.resolvedURL else {
                return false
            }
            InlineImageQuickLookController.shared.preview(url)
            return true
        }

        func observeUndoManager(_ manager: UndoManager) {
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
            undoObservers.removeAll()
            let names: [Notification.Name] = [
                .NSUndoManagerDidOpenUndoGroup,
                .NSUndoManagerDidCloseUndoGroup,
                .NSUndoManagerDidUndoChange,
                .NSUndoManagerDidRedoChange
            ]
            for name in names {
                let token = NotificationCenter.default.addObserver(
                    forName: name,
                    object: manager,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.parent.controller?.onUndoStateChanged?()
                    }
                }
                undoObservers.append(token)
            }
        }

        public func undoManager(for view: NSTextView) -> UndoManager? {
            (view as? MarkdownNSTextView)?.isolatedUndoManager
        }

        func applyHighlighting(to view: NSTextView, cursor: Int) {
            guard let storage = view.textStorage else { return }
            let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            lastIsDarkAppearance = isDark
            if storage.length <= 200_000 {
                highlighter.applyHighlighting(to: storage, cursorLocation: cursor, isDarkAppearance: isDark,
                                              roundedCodeBlocks: view is MarkdownNSTextView)
                previouslyHighlighted = true
            } else if previouslyHighlighted {
                storage.setAttributes([.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)],
                    range: NSRange(location: 0, length: storage.length))
                previouslyHighlighted = false
            }
            if let layoutManager = view.layoutManager, storage.length > 0 {
                for range in highlighter.ignoredSpellCheckRanges(in: storage.string) {
                    let clamped = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
                    if clamped.length > 0 {
                        layoutManager.removeTemporaryAttribute(.spellingState, forCharacterRange: clamped)
                    }
                }
            }
            applyLiveImageSpacingAndCards(in: view)
        }

        private func relayoutLivePreviewHeightsAndCards() {
            guard let textView, !isUpdatingInternally else { return }
            applyLiveImageSpacingAndCards(in: textView)
        }

        private func applyLiveImageSpacingAndCards(in view: NSTextView) {
            guard let storage = view.textStorage else { return }
            let text = storage.string
            let ns = text as NSString
            let parsed = WorkspaceLinkParser.parse(markdown: text)
            pdfEmbeds = MarkdownPDFEmbed.parse(text, ignoring: parsed.codeBlockRanges)
            pdfResolver.configure(base: parent.noteBaseDirectory, workspace: parent.noteWorkspaceRoot, revision: parent.assetRevision)

            let columnWidth = max(240, min(680, view.bounds.width - view.textContainerInset.width * 2 - 12))
            var nextEntries: [LiveImageEntry] = []
            var spacingByParagraph: [Int: (range: NSRange, height: CGFloat)] = [:]

            for img in (parent.isInsideWorkspace && parent.livePreviewImages ? parsed.images : []) {
                guard img.rangeLocation < ns.length else { continue }
                let paraRange = ns.paragraphRange(for: NSRange(location: img.rangeLocation, length: 0))
                let resolvedURL: URL?
                let displaySize: CGSize
                if img.isRemote {
                    resolvedURL = nil
                    displaySize = CGSize(width: min(360, columnWidth), height: 42)
                } else if let candidate = parent.onResolveImage?(img.destination, img.isWikilink),
                          let meta = MarkdownImageCache.shared.metadata(at: candidate) {
                    resolvedURL = candidate
                    let req = img.requestedWidthPt.map { CGFloat($0) }
                    displaySize = meta.fittedSize(maxColumnWidth: columnWidth, requestedWidth: req)
                } else {
                    resolvedURL = nil
                    displaySize = CGSize(width: min(340, columnWidth), height: 42)
                }

                nextEntries.append(LiveImageEntry(
                    image: img,
                    resolvedURL: resolvedURL,
                    displaySize: displaySize,
                    paragraphRange: paraRange
                ))
                let existing = spacingByParagraph[paraRange.location]
                spacingByParagraph[paraRange.location] = (paraRange, (existing?.height ?? 0) + displaySize.height + 12)
            }

            liveImages = nextEntries
            storage.beginEditing()
            for embed in pdfEmbeds where !isEditing(embed, in: view) {
                let paragraph = ns.paragraphRange(for: embed.range)
                let old = spacingByParagraph[paragraph.location]?.height ?? 0
                spacingByParagraph[paragraph.location] = (paragraph, old + CGFloat(embed.height) + 10)
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: embed.range)
            }
            for (_, item) in spacingByParagraph {
                guard item.range.location + item.range.length <= storage.length else { continue }
                let existingStyle = storage.attribute(.paragraphStyle, at: item.range.location, effectiveRange: nil) as? NSParagraphStyle
                let mutableStyle = (existingStyle?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                mutableStyle.lineHeightMultiple = 1.35
                mutableStyle.paragraphSpacing = item.height + 6
                storage.addAttribute(.paragraphStyle, value: mutableStyle, range: item.range)
            }
            storage.endEditing()

            DispatchQueue.main.async { [weak self] in
                self?.layoutVisibleImageCards()
            }
        }

        func layoutVisibleImageCards() {
            layoutVisiblePDFBlocks()
            guard let textView, parent.isInsideWorkspace, parent.livePreviewImages, !liveImages.isEmpty,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                clearAllCardViews()
                return
            }

            layoutManager.ensureLayout(for: textContainer)
            let visibleBand = textView.visibleRect.insetBy(dx: 0, dy: -420)
            let origin = textView.textContainerOrigin
            let backingScale = textView.window?.backingScaleFactor ?? 2.0
            let nsLen = (textView.string as NSString).length

            var keptKeys = Set<Int>()
            var paragraphExtraY: [Int: CGFloat] = [:]

            for entry in liveImages {
                let syntaxRange = NSRange(location: entry.image.rangeLocation, length: entry.image.rangeLength)
                guard syntaxRange.location < nsLen else { continue }
                let lineEndChar = max(syntaxRange.location, min(nsLen - 1, entry.paragraphRange.upperBound - 1))
                let glyphRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: syntaxRange.location, length: max(1, lineEndChar - syntaxRange.location + 1)), actualCharacterRange: nil)
                guard glyphRange.length > 0 else { continue }
                var lineRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                lineRect.origin.x += origin.x
                lineRect.origin.y += origin.y

                let yOffset = paragraphExtraY[entry.paragraphRange.location, default: 6]
                let cardFrame = CGRect(
                    x: origin.x + textContainer.lineFragmentPadding,
                    y: lineRect.maxY + yOffset,
                    width: entry.displaySize.width,
                    height: entry.displaySize.height
                )
                paragraphExtraY[entry.paragraphRange.location] = yOffset + entry.displaySize.height + 10

                guard cardFrame.intersects(visibleBand) else { continue }
                let cardKey = entry.image.rangeLocation
                keptKeys.insert(cardKey)

                let cardView: InlineMarkdownImageCardView
                if let existing = activeCardViews[cardKey] {
                    cardView = existing
                } else {
                    cardView = InlineMarkdownImageCardView(frame: cardFrame)
                    activeCardViews[cardKey] = cardView
                    textView.addSubview(cardView)
                }
                cardView.frame = cardFrame
                cardView.onSelectCard = { [weak self, weak textView] _, range in
                    self?.selectedSyntaxRange = range
                    if let textView {
                        textView.window?.makeFirstResponder(textView)
                    }
                    self?.layoutVisibleImageCards()
                }
                cardView.onContextAction = { [weak self, weak textView] action in
                    switch action {
                    case .openInNewTab(let url):
                        self?.parent.onImageAction?(.openInNewTab(url))
                    case .revealInFinder(let url):
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    case .copyPath(let url):
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.path, forType: .string)
                    case .selectSourceRange(let range):
                        if let textView {
                            let safe = NSIntersectionRange(range, NSRange(location: 0, length: (textView.string as NSString).length))
                            textView.window?.makeFirstResponder(textView)
                            textView.setSelectedRange(safe)
                            textView.scrollRangeToVisible(safe)
                        }
                    }
                }
                let isSelected = selectedSyntaxRange.map { NSEqualRanges($0, syntaxRange) } ?? false
                let missingName = URL(fileURLWithPath: entry.image.destination).lastPathComponent
                cardView.configure(
                    resolvedURL: entry.resolvedURL,
                    missingLabel: missingName,
                    isBlockedRemote: entry.image.isRemote && !parent.loadRemoteImages,
                    syntaxRange: syntaxRange,
                    displaySize: entry.displaySize,
                    isSelected: isSelected,
                    backingScale: backingScale
                )
            }

            for key in Array(activeCardViews.keys) where !keptKeys.contains(key) {
                activeCardViews[key]?.prepareForReuse()
                activeCardViews[key]?.removeFromSuperview()
                activeCardViews.removeValue(forKey: key)
            }
        }

        private func isEditing(_ embed: MarkdownPDFEmbed, in view: NSTextView) -> Bool {
            let text = view.string as NSString
            guard embed.range.upperBound <= text.length else { return false }
            let paragraph = text.lineRange(for: embed.range)
            let selection = view.selectedRange()
            return NSLocationInRange(selection.location, paragraph)
                || (selection.location == text.length && paragraph.upperBound == text.length && !view.string.hasSuffix("\n"))
                || NSIntersectionRange(selection, paragraph).length > 0
        }

        fileprivate func hoverPDFLink(at point: CGPoint, command: Bool) {
            guard command, let view = textView,
                  let embed = pdfEmbeds.first(where: { NSLocationInRange(view.characterIndexForInsertion(at: point), $0.range) && isEditing($0, in: view) }),
                  let url = pdfResolver.resolve(embed), let layout = view.layoutManager, let container = view.textContainer else {
                pdfHoverPreview.dismiss()
                return
            }
            let glyphs = layout.glyphRange(forCharacterRange: embed.range, actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            if rect.contains(point) { pdfHoverPreview.show(url, relativeTo: rect, in: view) }
            else { pdfHoverPreview.dismiss() }
        }

        private func layoutVisiblePDFBlocks() {
            guard let view = textView, let layout = view.layoutManager, let container = view.textContainer else { return }
            let text = view.string as NSString
            let origin = view.textContainerOrigin
            let viewport = view.visibleRect
            let band = viewport.insetBy(dx: 0, dy: -200)
            var placements: [(Int, MarkdownPDFEmbed, CGRect)] = []
            var paragraphOffsets: [Int: CGFloat] = [:]
            layout.ensureLayout(for: container)
            for (index, embed) in pdfEmbeds.enumerated() where !isEditing(embed, in: view) {
                guard embed.range.upperBound <= text.length else { continue }
                let paragraph = text.paragraphRange(for: embed.range)
                let glyphs = layout.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
                guard glyphs.length > 0 else { continue }
                let lastLine = layout.lineFragmentUsedRect(forGlyphAt: glyphs.upperBound - 1, effectiveRange: nil)
                let imageHeight = liveImages.filter { $0.paragraphRange.location == paragraph.location }
                    .reduce(CGFloat.zero) { $0 + $1.displaySize.height + 12 }
                let offset = paragraphOffsets[paragraph.location] ?? (imageHeight + 4)
                let frame = CGRect(x: origin.x, y: origin.y + lastLine.maxY + offset,
                                   width: container.size.width, height: CGFloat(embed.height))
                paragraphOffsets[paragraph.location] = offset + CGFloat(embed.height) + 10
                if frame.intersects(band) { placements.append((index, embed, frame)) }
            }

            let nearest = placements.sorted { abs($0.2.midY - viewport.midY) < abs($1.2.midY - viewport.midY) }.prefix(5)
            let keys = Set(nearest.map { $0.0 })
            for key in Array(activePDFBlocks.keys) where !keys.contains(key) {
                if let block = activePDFBlocks.removeValue(forKey: key) {
                    pdfBlockViewports[key] = block.viewport()
                    block.removeFromSuperview()
                }
            }
            for (key, embed, frame) in nearest {
                let block: EmbeddedPDFBlockView
                if let existing = activePDFBlocks[key] {
                    block = existing
                } else {
                    block = EmbeddedPDFBlockView(frame: frame)
                    activePDFBlocks[key] = block
                    view.addSubview(block)
                }
                if block.frame != frame { block.frame = frame }
                block.configure(embed, url: pdfResolver.resolve(embed))
                if let viewport = pdfBlockViewports.removeValue(forKey: key) { block.restore(viewport) }
                block.onOpen = { [weak self] url in self?.parent.onImageAction?(.openInNewTab(url)) }
                block.onEditSource = { [weak view] embed in
                    guard let view else { return }
                    view.window?.makeFirstResponder(view)
                    view.setSelectedRange(embed.range)
                    view.scrollRangeToVisible(embed.range)
                }
                block.onResize = { [weak view] embed, height in
                    guard let view, embed.range.upperBound <= view.string.utf16.count,
                          (view.string as NSString).substring(with: embed.range) == embed.source else { return }
                    view.insertText(embed.resizing(to: height), replacementRange: embed.range)
                    let text = view.string as NSString
                    let line = text.lineRange(for: NSRange(location: embed.range.location, length: 0))
                    if line.upperBound < text.length {
                        view.setSelectedRange(NSRange(location: line.upperBound, length: 0))
                    } else if line.location > 0 {
                        view.setSelectedRange(NSRange(location: line.location - 1, length: 0))
                    }
                }
            }
        }

        private func clearAllCardViews() {
            for (_, view) in activeCardViews {
                view.prepareForReuse()
                view.removeFromSuperview()
            }
            activeCardViews.removeAll()
        }

        public func textDidEndEditing(_ notification: Notification) {
            parent.controller?.onEditingEnded?()
        }

        public func textDidChange(_ notification: Notification) {
            guard !isUpdatingInternally, let textView else { return }
            isUpdatingInternally = true
            defer { isUpdatingInternally = false }

            let updated = textView.string
            if !parent.text.utf16.elementsEqual(updated.utf16) {
                parent.text = updated
            }
            let selected = textView.selectedRange()
            applyHighlighting(to: textView, cursor: selected.location)
            textView.setSelectedRange(selected)

            let match = autocomplete.completions(
                in: updated,
                cursorUTF16Offset: selected.location,
                workspaceFileNames: parent.workspaceFileNames
            )
            parent.onCompletionMatchChanged?(match)
            parent.controller?.onUndoStateChanged?()
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdatingInternally, let textView else { return }
            isUpdatingInternally = true
            defer { isUpdatingInternally = false }
            let selected = textView.selectedRange()
            applyHighlighting(to: textView, cursor: selected.location)
            textView.setSelectedRange(selected)
        }

        public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let cursor = textView.selectedRange().location
                if let continuation = autocomplete.continuationForNewline(in: textView.string, cursorUTF16Offset: cursor) {
                    textView.insertText(continuation.insertText, replacementRange: continuation.replaceRange)
                    return true
                }
            }
            return false
        }

        public func textView(
            _ textView: NSTextView,
            didCheckTextIn range: NSRange,
            types checkingTypes: NSTextCheckingTypes,
            options: [NSSpellChecker.OptionKey: Any] = [:],
            results: [NSTextCheckingResult],
            orthography: NSOrthography,
            wordCount: Int
        ) -> [NSTextCheckingResult] {
            guard !results.isEmpty else { return results }
            let ignored = highlighter.ignoredSpellCheckRanges(in: textView.string)
            guard !ignored.isEmpty else { return results }
            return results.filter { result in
                guard result.resultType == .spelling
                        || result.resultType == .grammar
                        || result.resultType == .correction else {
                    return true
                }
                return !ignored.contains { NSIntersectionRange($0, result.range).length > 0 }
            }
        }

        public func textView(
            _ textView: NSTextView,
            shouldChangeTextIn affectedCharRange: NSRange,
            replacementString: String?
        ) -> Bool {
            guard let replacement = replacementString,
                  affectedCharRange.length == 0,
                  replacement.count == 1,
                  let closing = autocomplete.autoPairClosing(for: replacement) else {
                return true
            }
            // Auto-pair *, `, [, (, $ cleanly and place cursor in between
            textView.insertText("\(replacement)\(closing)", replacementRange: affectedCharRange)
            textView.setSelectedRange(NSRange(location: affectedCharRange.location + 1, length: 0))
            return false
        }
    }
}

/// Native WebKit-based Markdown preview with zero external dependencies or network requests.
public struct MarkdownWebPreviewView: NSViewRepresentable {
    public let markdown: String
    public let title: String
    public let baseDirectoryURL: URL?
    public var workspaceRootURL: URL?
    public var isInsideWorkspace: Bool
    public var loadRemoteImages: Bool
    public var assetRevision: Int
    public var controller: MarkdownEditorController?
    public var resolveImageURL: (@Sendable (String, Bool) -> URL?)?
    public var resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?
    public var onWikiLink: ((String) -> Void)?
    public var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
    public var onSelectMissingImageSyntax: ((String) -> Void)?
    var onOpenPDFEmbed: ((URL) -> Void)?
    var onResizePDFEmbed: ((MarkdownPDFEmbed, Int) -> Void)?
    var onEditPDFEmbed: ((MarkdownPDFEmbed) -> Void)?
    public var onDocumentClick: (() -> Void)?

    public init(
        markdown: String,
        title: String,
        baseDirectoryURL: URL? = nil,
        workspaceRootURL: URL? = nil,
        isInsideWorkspace: Bool = true,
        loadRemoteImages: Bool = false,
        assetRevision: Int = 0,
        controller: MarkdownEditorController? = nil,
        resolveImageURL: (@Sendable (String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil,
        onWikiLink: ((String) -> Void)? = nil,
        onLinkClick: ((MarkdownRenderedLinkClick) -> Void)? = nil,
        onSelectMissingImageSyntax: ((String) -> Void)? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self.markdown = markdown
        self.title = title
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceRootURL = workspaceRootURL
        self.isInsideWorkspace = isInsideWorkspace
        self.loadRemoteImages = loadRemoteImages
        self.assetRevision = assetRevision
        self.controller = controller
        self.resolveImageURL = resolveImageURL
        self.resolveLinkMeta = resolveLinkMeta
        self.onWikiLink = onWikiLink
        self.onLinkClick = onLinkClick
        self.onSelectMissingImageSyntax = onSelectMissingImageSyntax
        self.onDocumentClick = onDocumentClick
    }

    func pdfEmbedCallbacks(
        onOpen: ((URL) -> Void)?,
        onResize: @escaping (MarkdownPDFEmbed, Int) -> Void,
        onEdit: @escaping (MarkdownPDFEmbed) -> Void
    ) -> Self {
        var view = self
        view.onOpenPDFEmbed = onOpen
        view.onResizePDFEmbed = onResize
        view.onEditPDFEmbed = onEdit
        return view
    }

    private func configurePDFEmbeds(_ coordinator: Coordinator) {
        coordinator.pdfEmbeds.onOpen = onOpenPDFEmbed
        coordinator.pdfEmbeds.onResize = onResizePDFEmbed
        coordinator.pdfEmbeds.onEdit = onEditPDFEmbed
        coordinator.pdfEmbeds.configure(markdown, base: baseDirectoryURL, root: workspaceRootURL, revision: assetRevision)
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.setURLSchemeHandler(MarkdownLocalImages(), forURLScheme: MarkdownLocalImages.scheme)
        MarkdownCodeCopy().install(in: config.userContentController)
        let webView = WKWebView(frame: .zero, configuration: config)
        context.coordinator.clickMonitor = DocumentClickMonitor(view: webView, onClick: onDocumentClick)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        controller?.webView = webView
        context.coordinator.pdfEmbeds.attach(to: webView)
        configurePDFEmbeds(context.coordinator)
        loadHTML(into: webView, coordinator: context.coordinator)
        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.clickMonitor?.onClick = onDocumentClick
        controller?.webView = webView
        context.coordinator.onWikiLink = onWikiLink
        context.coordinator.onLinkClick = onLinkClick
        context.coordinator.onSelectMissingImageSyntax = onSelectMissingImageSyntax

        if let scrollReq = controller?.headingScrollRequest,
           context.coordinator.lastHeadingScrollID != scrollReq.id {
            context.coordinator.lastHeadingScrollID = scrollReq.id
            context.coordinator.pendingHeadingSlug = scrollReq.slug
            context.coordinator.scrollToHeadingIfLoaded(slug: scrollReq.slug, in: webView)
        }

        let coordinator = context.coordinator
        if coordinator.lastMarkdown != markdown || coordinator.lastAssetRevision != assetRevision {
            configurePDFEmbeds(coordinator)
        } else {
            coordinator.pdfEmbeds.onOpen = onOpenPDFEmbed
            coordinator.pdfEmbeds.onResize = onResizePDFEmbed
            coordinator.pdfEmbeds.onEdit = onEditPDFEmbed
        }
        if coordinator.lastMarkdown != markdown,
           coordinator.lastTitle == title,
           coordinator.lastBaseURL == baseDirectoryURL,
           coordinator.lastIsInsideWorkspace == isInsideWorkspace,
           coordinator.lastLoadRemoteImages == loadRemoteImages,
           coordinator.pdfEmbeds.updateParameters(oldMarkdown: coordinator.lastMarkdown, newMarkdown: markdown) {
            coordinator.lastMarkdown = markdown
            coordinator.lastAssetRevision = assetRevision
            return
        }

        guard context.coordinator.lastMarkdown != markdown
                || context.coordinator.lastTitle != title
                || context.coordinator.lastBaseURL != baseDirectoryURL
                || context.coordinator.lastIsInsideWorkspace != isInsideWorkspace
                || context.coordinator.lastLoadRemoteImages != loadRemoteImages
                || context.coordinator.lastAssetRevision != assetRevision else {
            return
        }
        loadHTML(into: webView, coordinator: context.coordinator)
    }

    private func loadHTML(into webView: WKWebView, coordinator: Coordinator) {
        coordinator.lastMarkdown = markdown
        coordinator.lastTitle = title
        coordinator.lastBaseURL = baseDirectoryURL
        coordinator.lastIsInsideWorkspace = isInsideWorkspace
        coordinator.lastLoadRemoteImages = loadRemoteImages
        coordinator.lastAssetRevision = assetRevision
        coordinator.onWikiLink = onWikiLink
        coordinator.onLinkClick = onLinkClick
        coordinator.onSelectMissingImageSyntax = onSelectMissingImageSyntax
        coordinator.renderTask?.cancel()
        coordinator.diagramTask?.cancel()

        let context = MarkdownHTMLRenderContext(
            baseDirectoryURL: baseDirectoryURL,
            workspaceRootURL: workspaceRootURL,
            isInsideWorkspace: isInsideWorkspace,
            loadRemoteImages: loadRemoteImages,
            resolveImageURL: resolveImageURL,
            resolveLinkMeta: resolveLinkMeta
        )
        let (source, documentTitle, baseURL) = (markdown, title, baseDirectoryURL)
        coordinator.renderTask = Task { @MainActor [weak webView] in
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            let worker = Task.detached(priority: .userInitiated) {
                MarkdownHTMLRenderer(context: context).renderDocument(source, title: documentTitle)
            }
            let html = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            coordinator.pdfEmbeds.clear()
            coordinator.diagramNavigation = nil
            let navigation = webView?.loadHTMLString(html, baseURL: baseURL)
            coordinator.needsMath = MathJaxPreview.hasMath(html)
            coordinator.needsMermaid = MermaidPreview.hasDiagrams(html)
            if coordinator.needsMermaid || coordinator.needsMath {
                coordinator.diagramNavigation = navigation
            } else {
                coordinator.scrollNavigation = navigation
            }
        }
    }

    public static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        coordinator.pdfEmbeds.detach()
        coordinator.clickMonitor = nil
        coordinator.renderTask?.cancel()
        coordinator.diagramTask?.cancel()
    }

    @MainActor
    public final class Coordinator: NSObject, WKNavigationDelegate {
        let pdfEmbeds = EmbeddedPDFWebBridge()
        var lastMarkdown: String = ""
        var lastTitle: String = ""
        var lastBaseURL: URL?
        var lastIsInsideWorkspace: Bool = true
        var lastLoadRemoteImages: Bool = false
        var lastAssetRevision: Int = 0
        var lastHeadingScrollID: UUID?
        var pendingHeadingSlug: String?
        var renderTask: Task<Void, Never>?
        var diagramTask: Task<Void, Never>?
        var diagramNavigation: WKNavigation?
        var needsMath = false
        var needsMermaid = false
        var scrollNavigation: WKNavigation?
        var onWikiLink: ((String) -> Void)?
        var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
        var onSelectMissingImageSyntax: ((String) -> Void)?
        var clickMonitor: DocumentClickMonitor?

        func scrollToHeadingIfLoaded(slug: String, in webView: WKWebView) {
            guard let encoded = try? JSONEncoder().encode(slug),
                  let json = String(data: encoded, encoding: .utf8) else { return }
            let script = """
            (() => {
              const el = document.getElementById(\(json));
              if (!el) return;
              el.scrollIntoView({ behavior: 'smooth', block: 'start' });
              const prev = el.style.backgroundColor;
              el.style.transition = 'background-color 0.35s ease';
              el.style.backgroundColor = 'rgba(116, 169, 196, 0.25)';
              setTimeout(() => { el.style.backgroundColor = prev; }, 900);
            })();
            """
            webView.evaluateJavaScript(script, completionHandler: nil)
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            pdfEmbeds.install()
            if let slug = pendingHeadingSlug, !slug.isEmpty {
                pendingHeadingSlug = nil
                scrollToHeadingIfLoaded(slug: slug, in: webView)
            }
            guard let navigation, navigation === diagramNavigation else { return }
            diagramNavigation = nil
            let (renderMath, renderMermaid) = (needsMath, needsMermaid)
            diagramTask = Task { @MainActor [weak webView] in
                guard let webView else { return }
                if renderMath { try? await MathJaxPreview.render(in: webView) }
                guard renderMermaid, !Task.isCancelled else { return }
                do {
                    try await MermaidPreview.render(in: webView)
                } catch where !Task.isCancelled {
                    await MermaidPreview.showUnavailable(in: webView)
                } catch {}
            }
        }

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if let fragment = url.fragment {
                var target = URLComponents(url: url, resolvingAgainstBaseURL: true)
                target?.fragment = nil
                var current = webView.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: true) }
                current?.fragment = nil
                if !fragment.isEmpty, target?.url == current?.url || target?.url == lastBaseURL {
                    decisionHandler(.allow)
                    return
                }
            }
            decisionHandler(.cancel)
            let isCommandClick = navigationAction.modifierFlags.contains(.command)
                || (NSApp.currentEvent?.modifierFlags.contains(.command) == true)
            switch url.scheme?.lowercased() {
            case "https", "http", "mailto":
                NSWorkspace.shared.open(url)
            case "previewpp-note":
                let target = String(url.absoluteString.dropFirst("previewpp-note:".count))
                if let decoded = target.removingPercentEncoding {
                    if let onLinkClick {
                        onLinkClick(MarkdownRenderedLinkClick(target: decoded, isWikilink: true, openInNewTab: isCommandClick))
                    } else {
                        onWikiLink?(decoded)
                    }
                }
            case "previewpp-mdlink":
                let target = String(url.absoluteString.dropFirst("previewpp-mdlink:".count))
                if let decoded = target.removingPercentEncoding {
                    if let onLinkClick {
                        onLinkClick(MarkdownRenderedLinkClick(target: decoded, isWikilink: false, openInNewTab: isCommandClick))
                    } else {
                        onWikiLink?(decoded)
                    }
                }
            case "previewpp-image-click":
                let rawPath = String(url.absoluteString.dropFirst("previewpp-image-click:".count))
                if let decoded = rawPath.removingPercentEncoding {
                    InlineImageQuickLookController.shared.preview(URL(fileURLWithPath: decoded))
                }
            case "previewpp-missing-image":
                let rawSyntax = String(url.absoluteString.dropFirst("previewpp-missing-image:".count))
                if let decoded = rawSyntax.removingPercentEncoding {
                    onSelectMissingImageSyntax?(decoded)
                }
            default:
                break
            }
        }
    }
}

@MainActor
final class OffscreenWebViewLoadDelegate: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var timeout: Task<Void, Never>?

    func load(html: String, baseURL: URL?, in webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            guard webView.loadHTMLString(html, baseURL: baseURL) != nil else {
                finish(.failure(URLError(.cannotLoadFromNetwork)))
                return
            }
            timeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(15)) }
                catch { return }
                self?.finish(.failure(URLError(.timedOut)))
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(WKError(.webContentProcessTerminated)))
    }

    private func finish(_ result: Result<Void, Error>) {
        timeout?.cancel()
        timeout = nil
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }
}

/// Unified Markdown editor + live WebKit preview + autocomplete popup bar.
public struct MarkdownWorkspaceView: View {
    @Binding public var text: String
    public let title: String
    public let baseDirectoryURL: URL?
    public var workspaceRootURL: URL?
    public let workspaceFileNames: [String]
    @Binding public var viewMode: MarkdownViewMode
    @ObservedObject public var controller: MarkdownEditorController
    @Binding public var armedFormat: MarkdownArmedFormat?
    public var isInsideWorkspace: Bool
    public var livePreviewImages: Bool
    public var loadRemoteImages: Bool
    public var assetRevision: Int
    public var resolveImageURL: (@Sendable (String, Bool) -> URL?)?
    public var resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?
    public var onWikiLink: ((String) -> Void)?
    public var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
    public var onImageAction: ((InlineImageContextAction) -> Void)?
    public var onImageDrop: (([URL], Data?) -> String?)?
    public var onAsyncImageInsert: (([URL], Data?, NSRange, NSTextView) -> Void)?
    public var onRenderedImageDrop: (([URL], Data?) -> Void)?
    public var onBlockedImageDropOrPaste: (() -> Void)?
    public var onDocumentClick: (() -> Void)?

    @State private var activeCompletions: MarkdownCompletionMatch?

    public init(
        text: Binding<String>,
        title: String,
        baseDirectoryURL: URL? = nil,
        workspaceRootURL: URL? = nil,
        workspaceFileNames: [String] = [],
        viewMode: Binding<MarkdownViewMode>,
        controller: MarkdownEditorController,
        armedFormat: Binding<MarkdownArmedFormat?> = .constant(nil),
        isInsideWorkspace: Bool = true,
        livePreviewImages: Bool = true,
        loadRemoteImages: Bool = false,
        assetRevision: Int = 0,
        resolveImageURL: (@Sendable (String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil,
        onWikiLink: ((String) -> Void)? = nil,
        onLinkClick: ((MarkdownRenderedLinkClick) -> Void)? = nil,
        onImageAction: ((InlineImageContextAction) -> Void)? = nil,
        onImageDrop: (([URL], Data?) -> String?)? = nil,
        onAsyncImageInsert: (([URL], Data?, NSRange, NSTextView) -> Void)? = nil,
        onRenderedImageDrop: (([URL], Data?) -> Void)? = nil,
        onBlockedImageDropOrPaste: (() -> Void)? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self._text = text
        self.title = title
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceRootURL = workspaceRootURL
        self.workspaceFileNames = workspaceFileNames
        self._viewMode = viewMode
        self.controller = controller
        self._armedFormat = armedFormat
        self.isInsideWorkspace = isInsideWorkspace
        self.livePreviewImages = livePreviewImages
        self.loadRemoteImages = loadRemoteImages
        self.assetRevision = assetRevision
        self.resolveImageURL = resolveImageURL
        self.resolveLinkMeta = resolveLinkMeta
        self.onWikiLink = onWikiLink
        self.onLinkClick = onLinkClick
        self.onImageAction = onImageAction
        self.onImageDrop = onImageDrop
        self.onAsyncImageInsert = onAsyncImageInsert
        self.onRenderedImageDrop = onRenderedImageDrop
        self.onBlockedImageDropOrPaste = onBlockedImageDropOrPaste
        self.onDocumentClick = onDocumentClick
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if viewMode == .edit || viewMode == .split {
                    ZStack(alignment: .bottomLeading) {
                        MarkdownEditorView(
                            text: $text,
                            workspaceFileNames: workspaceFileNames,
                            controller: controller,
                            armedFormat: armedFormat,
                            isInsideWorkspace: isInsideWorkspace,
                            livePreviewImages: livePreviewImages,
                            loadRemoteImages: loadRemoteImages,
                            assetRevision: assetRevision,
                            noteBaseDirectory: baseDirectoryURL,
                            noteWorkspaceRoot: workspaceRootURL,
                            onResolveImage: resolveImageURL,
                            onLinkClick: onLinkClick,
                            onImageAction: onImageAction,
                            onCompletionMatchChanged: { match in
                                activeCompletions = match
                            },
                            onEscapePressed: {
                                armedFormat = nil
                            },
                            onImageDrop: onImageDrop,
                            onAsyncImageInsert: onAsyncImageInsert,
                            onBlockedImageDropOrPaste: onBlockedImageDropOrPaste,
                            onDocumentClick: onDocumentClick
                        )
                        if let match = activeCompletions, !match.items.isEmpty {
                            completionPopover(match: match)
                                .padding(14)
                        } else if let armedFormat {
                            HStack(spacing: 6) {
                                Text("\(armedFormat.displayName) Armed — select text to apply")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                                Button("Done") {
                                    self.armedFormat = nil
                                }
                                .font(.caption)
                                .buttonStyle(.link)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .glassEffect(.regular, in: Capsule())
                            .padding(14)
                        }
                    }
                }

                if viewMode == .split {
                    Divider()
                }

                if viewMode == .preview || viewMode == .split {
                    MarkdownWebPreviewView(
                        markdown: text,
                        title: title,
                        baseDirectoryURL: baseDirectoryURL,
                        workspaceRootURL: workspaceRootURL,
                        isInsideWorkspace: isInsideWorkspace,
                        loadRemoteImages: loadRemoteImages,
                        assetRevision: assetRevision,
                        controller: controller,
                        resolveImageURL: resolveImageURL,
                        resolveLinkMeta: resolveLinkMeta,
                        onWikiLink: onWikiLink,
                        onLinkClick: onLinkClick,
                        onSelectMissingImageSyntax: { syntax in
                            if viewMode == .preview {
                                viewMode = .split
                            }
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
                        onDocumentClick: onDocumentClick
                    )
                    .pdfEmbedCallbacks(
                        onOpen: { url in onImageAction?(.openInNewTab(url)) },
                        onResize: { embed, height in
                            let source = text as NSString
                            guard embed.range.upperBound <= source.length, source.substring(with: embed.range) == embed.source else { return }
                            text = source.replacingCharacters(in: embed.range, with: embed.resizing(to: height))
                        },
                        onEdit: { embed in
                            if viewMode == .preview { viewMode = .split }
                            controller.revealTextMatch(embed.range)
                        }
                    )
                    .onDrop(of: [UTType.fileURL, UTType.image, UTType.png, UTType.tiff], isTargeted: nil) { providers in
                        handleRenderedViewDrop(providers: providers)
                    }
                }
            }
        }
    }

    private func handleRenderedViewDrop(providers: [NSItemProvider]) -> Bool {
        let imageProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        }
        guard !imageProviders.isEmpty else { return false }
        guard isInsideWorkspace else {
            DispatchQueue.main.async { onBlockedImageDropOrPaste?() }
            return true
        }
        Task { @MainActor in
            var droppedURLs: [URL] = []
            var rawData: Data?
            for provider in imageProviders {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = await loadDroppedFileURL(from: provider),
                       WorkspaceLinkParser.isImageExtension(url.pathExtension) {
                        droppedURLs.append(url)
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                    rawData = await loadDroppedData(from: provider, type: UTType.png.identifier)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    rawData = await loadDroppedData(from: provider, type: UTType.image.identifier)
                }
            }
            if !droppedURLs.isEmpty || rawData != nil {
                onRenderedImageDrop?(droppedURLs, rawData)
            }
        }
        return true
    }

    private func loadDroppedFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadDroppedData(from provider: NSItemProvider, type: String) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private func completionPopover(match: MarkdownCompletionMatch) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Suggestions")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 4)

            ForEach(match.items.prefix(6)) { item in
                Button {
                    applyCompletion(item, replaceRange: match.replaceRange)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbolName)
                            .frame(width: 16)
                            .foregroundStyle(.secondary)
                        Text(item.title)
                            .font(.callout.weight(.medium))
                        Spacer()
                        Text(item.subtitle)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(width: 280)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    private func applyCompletion(_ item: MarkdownCompletionItem, replaceRange: NSRange) {
        if let textView = controller.textView {
            textView.insertText(item.insertText, replacementRange: replaceRange)
            let newCursor = max(0, replaceRange.location + (item.insertText as NSString).length - item.cursorBacktrack)
            textView.setSelectedRange(NSRange(location: newCursor, length: 0))
            textView.didChangeText()
        } else {
            let ns = NSMutableString(string: text)
            if replaceRange.location + replaceRange.length <= ns.length {
                ns.replaceCharacters(in: replaceRange, with: item.insertText)
                text = ns as String
            }
        }
        activeCompletions = nil
    }
}
