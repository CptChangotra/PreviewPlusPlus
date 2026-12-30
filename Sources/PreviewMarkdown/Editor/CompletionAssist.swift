import AppKit
import PreviewCore

/// Suggestions for `[[` links, `/` commands and checkboxes, in the same list and with the same keys as those for math.
@MainActor
final class CompletionAssist {
    private unowned let coordinator: MarkdownEditorView.Coordinator
    private(set) lazy var panel: SuggestionPanel = {
        let panel = SuggestionPanel()
        panel.onPick = { [weak self] in self?.accept($0) }
        panel.onWindowLeft = { [weak self] in self?.close() }
        return panel
    }()
    private var isPanelLoaded = false
    private(set) var match: MarkdownCompletionMatch?
    private var isAccepting = false
    private var lastSelection: NSRange?

    init(_ coordinator: MarkdownEditorView.Coordinator) { self.coordinator = coordinator }

    private var view: NSTextView? { coordinator.textView }
    var isListOpen: Bool { isPanelLoaded && panel.isShowingList }

    private func currentMatch() -> MarkdownCompletionMatch? {
        guard let view, view.isEditable, !view.hasMarkedText(), view.selectedRanges.count == 1, view.selectedRange().length == 0 else { return nil }
        let caret = view.selectedRange().location
        let source = coordinator.parent.controller?.suggestionSource
        guard let match = coordinator.autocomplete.completions(in: view.string, cursorUTF16Offset: caret, workspaceFileNames: coordinator.parent.workspaceFileNames,
                                                               noteText: source?.text, aliases: source?.aliases ?? { [] }, tags: source?.tags ?? { [] }),
              // `[[ -f x ]]` in a shell script is not a link.
              !coordinator.isInCode(caret), !coordinator.isInOpenCodeBlock(caret) else { return nil }
        return match
    }

    func textChanged(isMath: Bool) {
        lastSelection = view?.selectedRange()
        guard !isMath, !isAccepting, let view, coordinator.math.isTyping, coordinator.math.isFocused(view),
              view.undoManager?.isUndoing != true, view.undoManager?.isRedoing != true, let window = view.window,
              let match = currentMatch(), !match.items.isEmpty, let rect = anchor(of: match) else { return close() }
        self.match = match
        isPanelLoaded = true
        panel.showList(match.items.map(SuggestionRow.init), tint: view.suggestionTint, under: rect, of: window)
    }

    /// Restyling the note sets the same selection again, for example after each autosave.
    func selectionChanged() {
        guard let selection = view?.selectedRange(), selection != lastSelection else { return }
        lastSelection = selection
        close()
    }

    func reposition() {
        guard isListOpen, let match else { return }
        guard let rect = anchor(of: match) else { return close() }
        panel.move(under: rect)
    }

    func close() {
        match = nil
        if isPanelLoaded { panel.close() }
    }

    /// Where the suggestion will go. The marks of a list have no place of their own on screen.
    private func anchor(of match: MarkdownCompletionMatch) -> NSRect? {
        guard let view, let caret = view.visibleCaretRect(at: view.selectedRange().location) else { return nil }
        return view.visibleCaretRect(at: match.replaceRange.location) ?? caret
    }

    /// Returns true when the key was for the list.
    func handle(_ command: Selector) -> Bool {
        guard isListOpen, let view, view.isEditable, !view.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveUp(_:)): panel.moveSelection(by: -1)
        case #selector(NSResponder.moveDown(_:)): panel.moveSelection(by: 1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): accept(panel.selection)
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    private func accept(_ row: Int) {
        guard let view, let match, match.items.indices.contains(row) else { return }
        // The note may have been read again from disk in the meantime.
        guard currentMatch()?.replaceRange == match.replaceRange else { return close() }
        let item = match.items[row]
        let edit = Self.edit(for: item, replacing: match.replaceRange, in: view.string as NSString)
        isAccepting = true
        view.breakUndoCoalescing()
        view.insertText(edit.text, replacementRange: edit.range)
        view.breakUndoCoalescing()
        var caret = max(0, edit.range.location + edit.text.utf16.count - item.cursorBacktrack)
        if let block = item.newBlock {
            if block.note.isEmpty {
                // A block above the link was measured before the link was put in, one below has moved with it.
                let moved = block.range.location > edit.range.location ? edit.text.utf16.count - edit.range.length : 0
                let naming = MarkdownExcerpt.naming(NSRange(location: block.range.location + moved, length: block.range.length), id: block.id, in: view.string)
                view.insertText(naming.text, replacementRange: NSRange(location: naming.location, length: 0))
                if naming.location <= caret { caret += naming.text.utf16.count }
            } else {
                coordinator.parent.controller?.suggestionSource?.nameBlock(block)
            }
        }
        view.setSelectedRange(NSRange(location: caret, length: 0))
        view.scrollRangeToVisible(NSRange(location: caret, length: 0))
        isAccepting = false
        close()
    }

    /// The editor closes brackets while they are typed, so what is behind the caret can belong to the suggestion:
    /// `[[No|]]`, `[[No|te]]`, `[[No|#Heading]]` or `- [|]`.
    static func edit(for item: MarkdownCompletionItem, replacing range: NSRange, in text: NSString) -> (range: NSRange, text: String) {
        let caret = range.upperBound
        func character(_ i: Int) -> Character? { i < text.length ? Unicode.Scalar(text.character(at: i)).map(Character.init) : nil }
        func replacing(upTo end: Int, with new: String) -> (NSRange, String) { (NSRange(location: range.location, length: end - range.location), new) }
        guard item.insertText.hasPrefix("[["), item.insertText.hasSuffix("]]") else {
            return replacing(upTo: item.insertText.contains("[") && character(caret) == "]" ? caret + 1 : caret, with: item.insertText)
        }
        var end = caret
        while let next = character(end), !"[]|#\n\r".contains(next) { end += 1 }
        if character(end) == "]", character(end + 1) == "]" { return replacing(upTo: end + 2, with: item.insertText) }
        if character(end) == "|" || character(end) == "#" {
            var close = end
            while let next = character(close), !"[]\n\r".contains(next) { close += 1 }
            // The heading or the other name stays.
            if character(close) == "]", character(close + 1) == "]" { return replacing(upTo: end, with: String(item.insertText.dropLast(2))) }
        }
        return replacing(upTo: character(caret) == "]" ? caret + 1 : caret, with: item.insertText)
    }
}

extension SuggestionRow {
    init(_ item: MarkdownCompletionItem) {
        self.init(icon: item.symbolName, title: item.title, detail: item.subtitle)
    }
}

extension NSTextView {
    /// On screen, or nil when that part of the text is scrolled away.
    func visibleCaretRect(at location: Int) -> NSRect? {
        guard let window, location <= (string as NSString).length else { return nil }
        let rect = firstRect(forCharacterRange: NSRange(location: location, length: 0), actualRange: nil)
        guard rect.height > 0 else { return nil }
        let local = convert(window.convertFromScreen(rect), from: nil)
        return visibleRect.insetBy(dx: -2, dy: 0).intersects(local.insetBy(dx: -1, dy: 0)) ? rect : nil
    }

    /// The color of the workspace, which marks the selected row in the app's other lists too.
    var suggestionTint: NSColor { (self as? VimTextView)?.vimCursorColor ?? .controlAccentColor }
}
