import AppKit
import PreviewCore
import SwiftUI
import WebKit

/// Controller bridge so the right inspector or menu commands can trigger Markdown formatting actions.
@MainActor
public final class MarkdownEditorController: ObservableObject {
    weak var textView: NSTextView?
    private let autocompleteEngine = MarkdownAutocompleteEngine()
    private let highlighter = MarkdownSyntaxHighlighter()

    public init() {}

    public func toggleBold() { applyWrap("**") }
    public func toggleItalic() { applyWrap("*") }
    public func toggleInlineCode() { applyWrap("`") }

    public func insertPrefixAtCurrentLine(_ prefix: String) {
        guard let textView else { return }
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        textView.insertText(prefix, replacementRange: NSRange(location: lineRange.location, length: 0))
        if let storage = textView.textStorage {
            highlighter.applyHighlighting(to: storage)
        }
    }

    public func insertSnippet(_ snippet: String) {
        guard let textView else { return }
        textView.insertText(snippet, replacementRange: textView.selectedRange())
        if let storage = textView.textStorage {
            highlighter.applyHighlighting(to: storage)
        }
    }

    public func formatDocument(updating textBinding: Binding<String>) {
        let formatted = autocompleteEngine.formatDocument(textBinding.wrappedValue)
        textBinding.wrappedValue = formatted
        if let textView, textView.string != formatted {
            let previousLoc = min(textView.selectedRange().location, (formatted as NSString).length)
            textView.string = formatted
            if let storage = textView.textStorage {
                highlighter.applyHighlighting(to: storage)
            }
            textView.setSelectedRange(NSRange(location: previousLoc, length: 0))
        }
    }

    private func applyWrap(_ marker: String) {
        guard let textView else { return }
        let sel = textView.selectedRange()
        let result = autocompleteEngine.toggleWrap(in: textView.string, selectedRange: sel, marker: marker)
        textView.string = result.newText
        textView.setSelectedRange(result.newSelection)
        if let storage = textView.textStorage {
            highlighter.applyHighlighting(to: storage)
        }
        textView.didChangeText()
    }
}

public struct MarkdownEditorView: NSViewRepresentable {
    @Binding public var text: String
    public var workspaceFileNames: [String]
    public var controller: MarkdownEditorController?
    public var onCompletionMatchChanged: ((MarkdownCompletionMatch?) -> Void)?

    public init(
        text: Binding<String>,
        workspaceFileNames: [String] = [],
        controller: MarkdownEditorController? = nil,
        onCompletionMatchChanged: ((MarkdownCompletionMatch?) -> Void)? = nil
    ) {
        self._text = text
        self.workspaceFileNames = workspaceFileNames
        self.controller = controller
        self.onCompletionMatchChanged = onCompletionMatchChanged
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

        let textView = NSTextView()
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
            context.coordinator.highlighter.applyHighlighting(to: storage)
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
                context.coordinator.highlighter.applyHighlighting(to: storage)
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
                highlighter.applyHighlighting(to: storage)
            }
            textView.setSelectedRange(selected)

            let match = autocomplete.completions(
                in: updated,
                cursorUTF16Offset: selected.location,
                workspaceFileNames: parent.workspaceFileNames
            )
            parent.onCompletionMatchChanged?(match)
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

    private let renderer = MarkdownHTMLRenderer()

    public init(markdown: String, title: String, baseDirectoryURL: URL? = nil) {
        self.markdown = markdown
        self.title = title
        self.baseDirectoryURL = baseDirectoryURL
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
        loadHTML(into: webView, coordinator: context.coordinator)
        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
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

/// Unified Markdown editor + live WebKit preview + autocomplete popup bar.
public struct MarkdownWorkspaceView: View {
    @Binding public var text: String
    public let title: String
    public let baseDirectoryURL: URL?
    public let workspaceFileNames: [String]
    @Binding public var viewMode: MarkdownViewMode
    @ObservedObject public var controller: MarkdownEditorController

    @State private var activeCompletions: MarkdownCompletionMatch?

    public init(
        text: Binding<String>,
        title: String,
        baseDirectoryURL: URL? = nil,
        workspaceFileNames: [String] = [],
        viewMode: Binding<MarkdownViewMode>,
        controller: MarkdownEditorController
    ) {
        self._text = text
        self.title = title
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceFileNames = workspaceFileNames
        self._viewMode = viewMode
        self.controller = controller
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
                            onCompletionMatchChanged: { match in
                                activeCompletions = match
                            }
                        )
                        if let match = activeCompletions, !match.items.isEmpty {
                            completionPopover(match: match)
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
                        baseDirectoryURL: baseDirectoryURL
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
