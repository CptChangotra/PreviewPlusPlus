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
    /// A text view that only shows the document, such as neatly indented JSON. It has no part in editing or undo.
    weak var readingTextView: VimTextView?
    /// Where Vim's keys go: the editor, or text that can be moved through and copied.
    public var vimTextView: VimTextView? { (textView as? VimTextView) ?? readingTextView }
    /// The text Find looks through when it isn't the file's own.
    public var readingText: String? { textView == nil ? readingTextView?.string : nil }
    /// The text selected on screen, whether it can be edited or only read.
    public var selectedText: String? {
        guard let view = textView ?? readingTextView else { return nil }
        let range = view.selectedRange()
        guard range.length > 0, isValidRange(range, in: (view.string as NSString).length) else { return nil }
        return (view.string as NSString).substring(with: range)
    }
    /// The whole text on screen and the part of it Find can take as its query: one line, selected in the text.
    public var selectionForFind: (text: String, range: NSRange)? {
        guard let view = textView ?? readingTextView, let selected = selectedText,
              !selected.contains(where: \.isNewline),
              !selected.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        // While the find field or another field has the keyboard, what is typed there counts.
        if let field = view.window?.firstResponder as? NSTextView, field !== view { return nil }
        return (view.string, view.selectedRange())
    }
    public weak var webView: WKWebView?
    public var onUndoStateChanged: (() -> Void)?
    public var onEditingEnded: (() -> Void)?
    public var onDetachedEdit: ((String) -> Void)?
    public var onCodeCopied: (() -> Void)?
    /// Vim's `/`, `n` and `N`, which use the app's own Find.
    /// Vim's `/` and `?`.
    public var onFindRequest: ((VimSearch) -> Void)?
    /// Vim's `n` and `N`.
    public var onFindStep: ((VimSearch) -> Void)?
    /// A `#tag` was clicked: its name, the view it is drawn in and where.
    public var onTagClick: ((String, NSView, NSRect) -> Void)?
    /// What to suggest from the rest of the workspace.
    public var suggestionSource: MarkdownSuggestionSource?
    @Published public var headingScrollRequest: MarkdownHeadingScrollRequest?
    public var detailsOpenState: [Int: Bool] = [:]
    private let autocompleteEngine = MarkdownAutocompleteEngine()
    let highlighter = MarkdownSyntaxHighlighter()
    // TextKit's native undo operations target NSTextStorage. Keep it with the open
    // document so that SwiftUI can tear down the editor, layout and scroll views.
    let documentUndoManager = UndoManager()
    var documentStorage: NSTextStorage?
    var savedSelection: NSRange?
    var parkedEditor: ParkedMarkdownEditor?
    let fallbackUndoManager = UndoManager()
    private var pendingTextMatch: NSRange?
    var pendingCodeBlock = false

    public init() {
        documentUndoManager.levelsOfUndo = 0
    }

    /// Whether a letter pressed now would be typed. False in Vim's normal mode, where letters are commands.
    public static func isTyping(in responder: NSResponder?) -> Bool {
        guard let view = responder as? NSTextView, view.isEditable else { return false }
        return view.hasMarkedText() || ((view as? VimTextView)?.vim?.mode ?? .insert) == .insert
    }

    /// Whether the keys pressed now go to Vim's commands in a text.
    public static func runsVim(in responder: NSResponder?) -> Bool {
        (responder as? VimTextView)?.hasVimCommands == true
    }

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

    /// Keep a sidebar edit in the same undo history as typing without moving the caret.
    public func toggleTask(_ task: MarkdownTaskInfo) {
        guard let textView, textView.isEditable, !textView.hasMarkedText() else { return }
        let source = textView.string as NSString
        let range = NSRange(location: task.markerLocation, length: task.marker.utf16.count)
        guard isValidRange(range, in: source.length), source.substring(with: range) == task.marker else { return }
        let selection = textView.selectedRanges
        replaceTextUndoably(in: textView, range: range, with: ["x", "X"].contains(task.marker) ? " " : "x")
        textView.selectedRanges = selection
        textView.breakUndoCoalescing()
        onUndoStateChanged?()
    }

    public var canReplaceText: Bool { textView?.isEditable == true }

    /// Puts in new text at several places, in order, as one step to undo.
    @discardableResult
    public func replaceText(_ edits: [(range: NSRange, text: String)]) -> Bool {
        guard let textView, textView.isEditable, !textView.hasMarkedText(), let storage = textView.textStorage,
              let first = edits.first, let last = edits.last,
              edits.allSatisfy({ isValidRange($0.range, in: storage.length) }) else { return false }
        textView.breakUndoCoalescing()
        if textView.isRichText {
            // Each place keeps its own fonts and colours.
            guard textView.shouldChangeText(inRanges: edits.map { NSValue(range: $0.range) },
                                            replacementStrings: edits.map(\.text)) else { return false }
            storage.beginEditing()
            for edit in edits.reversed() { storage.replaceCharacters(in: edit.range, with: edit.text) }
            storage.endEditing()
        } else {
            // The highlighter follows one edit at a time, so this is one edit from the first place to the last.
            let span = NSUnionRange(first.range, last.range)
            let text = NSMutableString(string: (storage.string as NSString).substring(with: span))
            for edit in edits.reversed() {
                text.replaceCharacters(in: NSRange(location: edit.range.location - span.location, length: edit.range.length),
                                       with: edit.text)
            }
            guard textView.shouldChangeText(in: span, replacementString: text as String) else { return false }
            storage.replaceCharacters(in: span, with: text as String)
        }
        textView.didChangeText()
        textView.breakUndoCoalescing()
        textView.undoManager?.setActionName(edits.count > 1 ? "Replace All" : "Replace")
        onUndoStateChanged?()
        return true
    }

    public func revealTextMatch(_ range: NSRange) {
        guard let textView = textView ?? readingTextView else {
            pendingTextMatch = range
            return
        }
        pendingTextMatch = nil
        guard range.upperBound <= textView.string.utf16.count else { return }
        if let view = textView as? VimTextView, view.hasVimCommands, let vim = view.vim {
            // Vim moves the cursor to a match, and a selection stretches to it.
            vim.reveal(range)
        } else {
            textView.setSelectedRange(range)
        }
        textView.scrollRangeToVisible(range)
        textView.showFindIndicator(for: range)
    }

    /// Enter in the find bar after Vim's `/`: the cursor stays at the match.
    public func finishVimSearch() { vimTextView?.vim?.finishSearch() }

    /// Esc in the find bar after Vim's `/`: the cursor goes back to where it was.
    public func cancelVimSearch() { vimTextView?.vim?.cancelSearch() }

    func editorDidMount() {
        if let match = pendingTextMatch { revealTextMatch(match) }
        if pendingCodeBlock {
            pendingCodeBlock = false
            // Wait until SwiftUI has finished mounting the editor before editing its binding.
            Task { @MainActor [weak self, weak textView] in
                guard let self, let textView, self.textView === textView else { return }
                self.insertCodeBlock()
            }
        }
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

    public func toggleBold() { applyWrap("**") }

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

    public func insertCodeBlock() {
        guard let textView else {
            pendingCodeBlock = true
            return
        }
        guard textView.isEditable, !textView.hasMarkedText() else { return }
        let source = textView.string as NSString
        let range = textView.selectedRange()
        guard isValidRange(range, in: source.length) else { return }
        let body = source.substring(with: range)
        let newline = textView.string.contains("\r\n") ? "\r\n" : "\n"
        // A selection may itself contain a fenced example.
        var run = 0
        var length = 3
        for byte in body.utf8 {
            run = byte == UInt8(ascii: "`") ? run + 1 : 0
            length = max(length, run + 1)
        }
        let fence = String(repeating: "`", count: length)
        let breaks = CharacterSet.newlines
        func isBreak(_ location: Int) -> Bool {
            guard location >= 0, location < source.length else { return true }
            return Unicode.Scalar(source.character(at: location)).map(breaks.contains) ?? false
        }
        let prefix = (isBreak(range.location - 1) ? "" : newline) + fence + newline
        let endsWithBreak = body.last?.isNewline == true
        let suffix = (endsWithBreak ? "" : newline) + fence
            + (endsWithBreak || !isBreak(range.upperBound) ? newline : "")
        replaceTextUndoably(in: textView, range: range, with: prefix + body + suffix)
        let target = NSRange(location: range.location + prefix.utf16.count, length: range.length)
        textView.setSelectedRange(target)
        textView.scrollRangeToVisible(target)
        textView.window?.makeFirstResponder(textView)
        textView.breakUndoCoalescing()
    }

    public func insertSnippet(_ snippet: String) {
        guard let textView else { return }
        replaceTextUndoably(in: textView, range: textView.selectedRange(), with: snippet)
    }

    public func formatDocument(updating textBinding: Binding<String>) {
        guard textView?.isEditable != false else { return }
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
        guard textView.isEditable else { return }
        let nsText = textView.string as NSString
        guard isValidRange(range, in: nsText.length) else { return }
        if let nativeUndo = textView.undoManager, nativeUndo !== fallbackUndoManager {
            textView.breakUndoCoalescing()
            textView.insertText(replacement, replacementRange: range)
            if textView.delegate == nil, let storage = textView.textStorage {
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

    func clampedRange(_ range: NSRange, in length: Int) -> NSRange {
        guard length > 0 else { return NSRange(location: 0, length: 0) }
        let start = range.location == NSNotFound ? 0 : min(max(0, range.location), length)
        let maxLen = max(0, length - start)
        let len = min(max(0, range.length), maxLen)
        return NSRange(location: start, length: len)
    }
}
