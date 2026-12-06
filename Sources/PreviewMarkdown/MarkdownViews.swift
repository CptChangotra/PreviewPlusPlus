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

/// Controller bridge so the right inspector or menu commands can trigger Markdown formatting actions.
@MainActor
public final class MarkdownEditorController: ObservableObject {
    public weak var textView: NSTextView?
    public weak var webView: WKWebView?
    public var onUndoStateChanged: (() -> Void)?
    private let autocompleteEngine = MarkdownAutocompleteEngine()
    private let highlighter = MarkdownSyntaxHighlighter()
    private let fallbackUndoManager = UndoManager()
    private var findOnEditorMount = false

    public init() {}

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

    public func openFindBar() {
        performFindAction(.showFindInterface)
    }

    public func requestFindOnEditorMount() { findOnEditorMount = true }

    func editorDidMount() {
        guard findOnEditorMount else { return }
        findOnEditorMount = false
        DispatchQueue.main.async { [weak self] in self?.openFindBar() }
    }

    public func findNext() {
        performFindAction(.nextMatch)
    }

    public func findPrevious() {
        performFindAction(.previousMatch)
    }

    private func performFindAction(_ action: NSTextFinder.Action) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        let menuItem = NSMenuItem()
        menuItem.tag = action.rawValue
        textView.performFindPanelAction(menuItem)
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
        try await Task.sleep(for: .milliseconds(60))

        let data = try await offscreen.pdf()
        try data.write(to: url, options: .atomic)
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
                highlighter.applyHighlighting(to: storage)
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
            highlighter.applyHighlighting(to: storage)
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
    let isolatedUndoManager = UndoManager()

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let maxLineWidth: CGFloat = 680
        let targetInsetX = max(28, floor((newSize.width - maxLineWidth) / 2))
        if abs(textContainerInset.width - targetInsetX) > 1 {
            textContainerInset = NSSize(width: targetInsetX, height: 24)
        }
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
        guard acceptsImageDrop(board), let onImageDrop else { return super.performDragOperation(sender) }
        let files = imageFiles(on: board)
        let imageData = files.isEmpty
            ? NSImage(pasteboard: board)?.tiffRepresentation
                .flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
            : nil
        guard let markdown = onImageDrop(files, imageData) else { return false }
        let point = convert(sender.draggingLocation, from: nil)
        let index = min(characterIndexForInsertion(at: point), (string as NSString).length)
        breakUndoCoalescing()
        insertText(markdown, replacementRange: NSRange(location: index, length: 0))
        return true
    }

    private func acceptsImageDrop(_ board: NSPasteboard) -> Bool {
        onImageDrop != nil && (
            !imageFiles(on: board).isEmpty ||
            (board.availableType(from: [.fileURL]) == nil && board.availableType(from: [.png, .tiff, .init("public.jpeg")]) != nil)
        )
    }

    private func imageFiles(on board: NSPasteboard) -> [URL] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
    }
}

public struct MarkdownEditorView: NSViewRepresentable {
    @Binding public var text: String
    public var workspaceFileNames: [String]
    public var controller: MarkdownEditorController?
    public var armedFormat: MarkdownArmedFormat?
    public var onCompletionMatchChanged: ((MarkdownCompletionMatch?) -> Void)?
    public var onEscapePressed: (() -> Void)?
    public var onImageDrop: (([URL], Data?) -> String?)?
    public var onDocumentClick: (() -> Void)?

    public init(
        text: Binding<String>,
        workspaceFileNames: [String] = [],
        controller: MarkdownEditorController? = nil,
        armedFormat: MarkdownArmedFormat? = nil,
        onCompletionMatchChanged: ((MarkdownCompletionMatch?) -> Void)? = nil,
        onEscapePressed: (() -> Void)? = nil,
        onImageDrop: (([URL], Data?) -> String?)? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self._text = text
        self.workspaceFileNames = workspaceFileNames
        self.controller = controller
        self.armedFormat = armedFormat
        self.onCompletionMatchChanged = onCompletionMatchChanged
        self.onEscapePressed = onEscapePressed
        self.onImageDrop = onImageDrop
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
            context.coordinator.parent.onEscapePressed?()
        }
        textView.isRichText = false
        textView.registerForDraggedTypes(textView.registeredDraggedTypes + [.fileURL, .png, .tiff, .init("public.jpeg")])
        textView.onImageDrop = onImageDrop
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isContinuousSpellCheckingEnabled = true
        textView.usesFindBar = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        textView.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.backgroundColor = NSColor.textBackgroundColor
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true

        textView.delegate = context.coordinator
        textView.string = text
        context.coordinator.applyHighlighting(to: textView, cursor: 0)

        scrollView.documentView = textView
        controller?.textView = textView
        context.coordinator.observeUndoManager(textView.isolatedUndoManager)
        controller?.editorDidMount()
        context.coordinator.textView = textView
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.clickMonitor?.onClick = onDocumentClick
        guard let textView = scrollView.documentView as? NSTextView else { return }
        (textView as? MarkdownNSTextView)?.onImageDrop = onImageDrop
        controller?.textView = textView

        if !textView.string.utf16.elementsEqual(text.utf16) {
            let selected = textView.selectedRange()
            textView.string = text
            context.coordinator.applyHighlighting(to: textView, cursor: selected.location)
            let clampedLoc = min(selected.location, (text as NSString).length)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditorView
        var clickMonitor: DocumentClickMonitor?
        weak var textView: NSTextView?
        let highlighter = MarkdownSyntaxHighlighter()
        let autocomplete = MarkdownAutocompleteEngine()
        private var isUpdatingInternally = false
        private var previouslyHighlighted = false
        nonisolated(unsafe) private var undoObservers: [NSObjectProtocol] = []

        init(parent: MarkdownEditorView) {
            self.parent = parent
        }

        deinit {
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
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
            if storage.length <= 200_000 {
                highlighter.applyHighlighting(to: storage, cursorLocation: cursor)
                previouslyHighlighted = true
            } else if previouslyHighlighted {
                storage.setAttributes([.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)],
                    range: NSRange(location: 0, length: storage.length))
                previouslyHighlighted = false
            }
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
                guard result.resultType == .spelling || result.resultType == .grammar else {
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
    public var controller: MarkdownEditorController?
    public var onWikiLink: ((String) -> Void)?
    public var onDocumentClick: (() -> Void)?

    public init(
        markdown: String,
        title: String,
        baseDirectoryURL: URL? = nil,
        controller: MarkdownEditorController? = nil,
        onWikiLink: ((String) -> Void)? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self.markdown = markdown
        self.title = title
        self.baseDirectoryURL = baseDirectoryURL
        self.controller = controller
        self.onWikiLink = onWikiLink
        self.onDocumentClick = onDocumentClick
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.setURLSchemeHandler(MarkdownLocalImages(), forURLScheme: MarkdownLocalImages.scheme)
        let webView = WKWebView(frame: .zero, configuration: config)
        context.coordinator.clickMonitor = DocumentClickMonitor(view: webView, onClick: onDocumentClick)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        controller?.webView = webView
        loadHTML(into: webView, coordinator: context.coordinator)
        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.clickMonitor?.onClick = onDocumentClick
        controller?.webView = webView
        context.coordinator.onWikiLink = onWikiLink
        guard context.coordinator.lastMarkdown != markdown || context.coordinator.lastTitle != title
                || context.coordinator.lastBaseURL != baseDirectoryURL else {
            return
        }
        loadHTML(into: webView, coordinator: context.coordinator)
    }

    private func loadHTML(into webView: WKWebView, coordinator: Coordinator) {
        coordinator.lastMarkdown = markdown
        coordinator.lastTitle = title
        coordinator.lastBaseURL = baseDirectoryURL
        coordinator.onWikiLink = onWikiLink
        coordinator.renderTask?.cancel()
        coordinator.diagramTask?.cancel()
        let (source, documentTitle, baseURL) = (markdown, title, baseDirectoryURL)
        coordinator.renderTask = Task { @MainActor [weak webView] in
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            let worker = Task.detached(priority: .userInitiated) {
                MarkdownHTMLRenderer(baseDirectoryURL: baseURL).renderDocument(source, title: documentTitle)
            }
            let html = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            coordinator.diagramNavigation = nil
            let navigation = webView?.loadHTMLString(html, baseURL: baseURL)
            if MermaidPreview.hasDiagrams(html) {
                coordinator.diagramNavigation = navigation
            }
        }
    }

    public static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        coordinator.clickMonitor = nil
        coordinator.renderTask?.cancel()
        coordinator.diagramTask?.cancel()
    }

    @MainActor
    public final class Coordinator: NSObject, WKNavigationDelegate {
        var lastMarkdown: String = ""
        var lastTitle: String = ""
        var lastBaseURL: URL?
        var renderTask: Task<Void, Never>?
        var diagramTask: Task<Void, Never>?
        var diagramNavigation: WKNavigation?
        var onWikiLink: ((String) -> Void)?
        var clickMonitor: DocumentClickMonitor?

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let navigation, navigation === diagramNavigation else { return }
            diagramNavigation = nil
            diagramTask = Task { @MainActor [weak webView] in
                guard let webView else { return }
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
            switch url.scheme?.lowercased() {
            case "https", "http", "mailto":
                NSWorkspace.shared.open(url)
            case "previewpp-note":
                let target = String(url.absoluteString.dropFirst("previewpp-note:".count))
                if let decoded = target.removingPercentEncoding { onWikiLink?(decoded) }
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
    public let workspaceFileNames: [String]
    @Binding public var viewMode: MarkdownViewMode
    @ObservedObject public var controller: MarkdownEditorController
    @Binding public var armedFormat: MarkdownArmedFormat?
    public var onWikiLink: ((String) -> Void)?
    public var onImageDrop: (([URL], Data?) -> String?)?
    public var onDocumentClick: (() -> Void)?

    @State private var activeCompletions: MarkdownCompletionMatch?

    public init(
        text: Binding<String>,
        title: String,
        baseDirectoryURL: URL? = nil,
        workspaceFileNames: [String] = [],
        viewMode: Binding<MarkdownViewMode>,
        controller: MarkdownEditorController,
        armedFormat: Binding<MarkdownArmedFormat?> = .constant(nil),
        onWikiLink: ((String) -> Void)? = nil,
        onImageDrop: (([URL], Data?) -> String?)? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self._text = text
        self.title = title
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceFileNames = workspaceFileNames
        self._viewMode = viewMode
        self.controller = controller
        self._armedFormat = armedFormat
        self.onWikiLink = onWikiLink
        self.onImageDrop = onImageDrop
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
                            onCompletionMatchChanged: { match in
                                activeCompletions = match
                            },
                            onEscapePressed: {
                                armedFormat = nil
                            },
                            onImageDrop: onImageDrop,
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
                        controller: controller,
                        onWikiLink: onWikiLink,
                        onDocumentClick: onDocumentClick
                    )
                }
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
