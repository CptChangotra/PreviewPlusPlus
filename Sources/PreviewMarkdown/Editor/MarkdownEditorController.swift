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
    public var detailsOpenState: [Int: Bool] = [:]
    private let autocompleteEngine = MarkdownAutocompleteEngine()
    let highlighter = MarkdownSyntaxHighlighter()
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
        let safeLoc = min(max(0, sel.location), ns.length)
        let lineRange = ns.lineRange(for: NSRange(location: safeLoc, length: 0))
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
            let clamped = NSRange(location: min(max(0, previousLoc), (textView.string as NSString).length), length: 0)
            textView.setSelectedRange(clamped)
        }
        textBinding.wrappedValue = formatted
    }

    private func applyWrap(_ marker: String, collapseSelectionToEnd: Bool = false) {
        guard let textView else { return }
        let nsText = textView.string as NSString
        let sel = textView.selectedRange()
        guard isValidRange(sel, in: nsText.length) else { return }
        let selected = nsText.substring(with: sel)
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
        let postLength = (textView.string as NSString).length
        let clampedTarget = clampedRange(targetRange, in: postLength)
        if collapseSelectionToEnd {
            textView.setSelectedRange(NSRange(location: clampedTarget.upperBound, length: 0))
        } else {
            textView.setSelectedRange(clampedTarget)
        }
    }

    private func replaceTextUndoably(in textView: NSTextView, range: NSRange, with replacement: String) {
        let nsText = textView.string as NSString
        guard isValidRange(range, in: nsText.length) else { return }
        if let nativeUndo = textView.undoManager, nativeUndo !== fallbackUndoManager {
            textView.breakUndoCoalescing()
            textView.insertText(replacement, replacementRange: range)
            if let storage = textView.textStorage {
                highlighter.applyHighlighting(to: storage, roundedCodeBlocks: textView is MarkdownNSTextView)
            }
        } else {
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
        let currentLength = (textView.string as NSString).length
        guard isValidRange(range, in: currentLength) else { return }
        textView.textStorage?.replaceCharacters(in: range, with: replacement)
        if let storage = textView.textStorage {
            highlighter.applyHighlighting(to: storage, roundedCodeBlocks: textView is MarkdownNSTextView)
        }
        let updatedLength = (textView.string as NSString).length
        textView.setSelectedRange(clampedRange(restoreRange, in: updatedLength))
        textView.didChangeText()

        let inverseRange = NSRange(location: range.location, length: (replacement as NSString).length)
        fallbackUndoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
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

    private func isValidRange(_ range: NSRange, in length: Int) -> Bool {
        range.location != NSNotFound && range.location >= 0 && range.length >= 0 && range.upperBound <= length
    }

    private func clampedRange(_ range: NSRange, in length: Int) -> NSRange {
        guard length > 0 else { return NSRange(location: 0, length: 0) }
        let start = range.location == NSNotFound ? 0 : min(max(0, range.location), length)
        let maxLen = max(0, length - start)
        let len = min(max(0, range.length), maxLen)
        return NSRange(location: start, length: len)
    }
}
