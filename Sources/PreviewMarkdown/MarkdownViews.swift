import AppKit
import PreviewCore
import SwiftUI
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
    private let autocompleteEngine = MarkdownAutocompleteEngine()
    private let highlighter = MarkdownSyntaxHighlighter()
    private let fallbackUndoManager = UndoManager()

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
    }

    public func redo() {
        activeUndoManager.redo()
    }

    public func openFindBar() {
        performFindAction(.showFindInterface)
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
        let offscreen = WKWebView(frame: NSRect(x: 0, y: 0, width: 794, height: 1123), configuration: config)
        offscreen.appearance = NSAppearance(named: .aqua)

        let html = MarkdownHTMLRenderer().renderDocument(markdown, title: title)
        let loader = OffscreenWebViewLoadDelegate()
        offscreen.navigationDelegate = loader
        try await loader.load(html: html, baseURL: baseDirectoryURL, in: offscreen)
        try? await Task.sleep(for: .milliseconds(60))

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
    let isolatedUndoManager = UndoManager()

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if selectedRange().length > 0 {
            onMouseUpWithSelection?()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }
}

public struct MarkdownEditorView: NSViewRepresentable {
    @Binding public var text: String
    public var workspaceFileNames: [String]
    public var controller: MarkdownEditorController?
    public var armedFormat: MarkdownArmedFormat?
    public var onCompletionMatchChanged: ((MarkdownCompletionMatch?) -> Void)?
    public var onEscapePressed: (() -> Void)?

    public init(
        text: Binding<String>,
        workspaceFileNames: [String] = [],
        controller: MarkdownEditorController? = nil,
        armedFormat: MarkdownArmedFormat? = nil,
        onCompletionMatchChanged: ((MarkdownCompletionMatch?) -> Void)? = nil,
        onEscapePressed: (() -> Void)? = nil
    ) {
        self._text = text
        self.workspaceFileNames = workspaceFileNames
        self.controller = controller
        self.armedFormat = armedFormat
        self.onCompletionMatchChanged = onCompletionMatchChanged
        self.onEscapePressed = onEscapePressed
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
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
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.usesFindBar = true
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
        if let storage = textView.textStorage {
            context.coordinator.highlighter.applyHighlighting(to: storage, cursorLocation: 0)
        }

        scrollView.documentView = textView
        controller?.textView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        controller?.textView = textView

        if textView.string != text {
            let selected = textView.selectedRange()
            textView.string = text
            if let storage = textView.textStorage {
                context.coordinator.highlighter.applyHighlighting(to: storage, cursorLocation: selected.location)
            }
            let clampedLoc = min(selected.location, (text as NSString).length)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditorView
        weak var textView: NSTextView?
        let highlighter = MarkdownSyntaxHighlighter()
        let autocomplete = MarkdownAutocompleteEngine()
        private var isUpdatingInternally = false

        init(parent: MarkdownEditorView) {
            self.parent = parent
        }

        public func undoManager(for view: NSTextView) -> UndoManager? {
            (view as? MarkdownNSTextView)?.isolatedUndoManager
        }

        public func textDidChange(_ notification: Notification) {
            guard !isUpdatingInternally, let textView else { return }
            isUpdatingInternally = true
            defer { isUpdatingInternally = false }

            let updated = textView.string
            if parent.text != updated {
                parent.text = updated
            }
            let selected = textView.selectedRange()
            if let storage = textView.textStorage {
                highlighter.applyHighlighting(to: storage, cursorLocation: selected.location)
            }
            textView.setSelectedRange(selected)

            let match = autocomplete.completions(
                in: updated,
                cursorUTF16Offset: selected.location,
                workspaceFileNames: parent.workspaceFileNames
            )
            parent.onCompletionMatchChanged?(match)
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdatingInternally, let textView, let storage = textView.textStorage else { return }
            isUpdatingInternally = true
            defer { isUpdatingInternally = false }
            let selected = textView.selectedRange()
            highlighter.applyHighlighting(to: storage, cursorLocation: selected.location)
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

    private let renderer = MarkdownHTMLRenderer()

    public init(
        markdown: String,
        title: String,
        baseDirectoryURL: URL? = nil,
        controller: MarkdownEditorController? = nil
    ) {
        self.markdown = markdown
        self.title = title
        self.baseDirectoryURL = baseDirectoryURL
        self.controller = controller
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        controller?.webView = webView
        loadHTML(into: webView, coordinator: context.coordinator)
        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        controller?.webView = webView
        guard context.coordinator.lastMarkdown != markdown || context.coordinator.lastTitle != title else {
            return
        }
        loadHTML(into: webView, coordinator: context.coordinator)
    }

    private func loadHTML(into webView: WKWebView, coordinator: Coordinator) {
        coordinator.lastMarkdown = markdown
        coordinator.lastTitle = title
        let html = renderer.renderDocument(markdown, title: title)
        webView.loadHTMLString(html, baseURL: baseDirectoryURL)
    }

    @MainActor
    public final class Coordinator: NSObject, WKNavigationDelegate {
        var lastMarkdown: String = ""
        var lastTitle: String = ""

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

@MainActor
private final class OffscreenWebViewLoadDelegate: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?

    func load(html: String, baseURL: URL?, in webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            webView.loadHTMLString(html, baseURL: baseURL)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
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

    @State private var activeCompletions: MarkdownCompletionMatch?

    public init(
        text: Binding<String>,
        title: String,
        baseDirectoryURL: URL? = nil,
        workspaceFileNames: [String] = [],
        viewMode: Binding<MarkdownViewMode>,
        controller: MarkdownEditorController,
        armedFormat: Binding<MarkdownArmedFormat?> = .constant(nil)
    ) {
        self._text = text
        self.title = title
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceFileNames = workspaceFileNames
        self._viewMode = viewMode
        self.controller = controller
        self._armedFormat = armedFormat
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
                            }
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
                            .background(.ultraThinMaterial, in: Capsule())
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
                        controller: controller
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
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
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
