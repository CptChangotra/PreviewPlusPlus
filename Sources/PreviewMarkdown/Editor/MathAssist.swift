import AppKit

extension NSAttributedString.Key {
    /// Marks an empty place in the equation being written. A box is drawn there, the text itself never changes.
    /// The value is true when the box needs the kerning behind the character, false when it covers blanks.
    static let markdownMathGap = Self("PreviewPlusPlus.MathGap")
}

/// Suggestions, placeholders and the finished picture while someone writes an equation in the note.
@MainActor
final class MathAssist {
    private unowned let coordinator: MarkdownEditorView.Coordinator
    private(set) lazy var panel: SuggestionPanel = {
        let panel = SuggestionPanel()
        panel.onPick = { [weak self] in self?.accept($0) }
        panel.onWindowLeft = { [weak self] in self?.close() }
        return panel
    }()
    private var isPanelLoaded = false
    private(set) var query: MathQuery?
    private(set) var matches: [LaTeXMatch] = []
    private var lastSelection: NSRange?
    private var isAccepting = false
    /// Behind a command without placeholders that was just inserted: `\alpha` followed by `x` needs a space.
    private var commandEnd: Int?

    /// The equation as the renderer knows it, once everything in it is filled in.
    private(set) var wanted: MarkdownLiveRenderer.Element?
    /// The equation had a gap since the caret entered it, so filling it is news.
    private var hadGap = false
    private var check: Task<Void, Never>?
    /// Empty places are marked in the note, so it has to be styled again when the caret leaves the equation.
    private(set) var hasGaps = false
    /// The same note can be open twice, and only one of them is being typed in.
    var isFocused: (NSTextView) -> Bool = { $0.window?.isKeyWindow == true && $0.window?.firstResponder === $0 }

    init(_ coordinator: MarkdownEditorView.Coordinator) { self.coordinator = coordinator }

    private var view: NSTextView? { coordinator.textView }
    var isListOpen: Bool { isPanelLoaded && panel.isShowingList }

    /// The equation around the caret, if the note can be typed in right now.
    func equation() -> MathEquation? {
        guard let view, view.isEditable, !view.hasMarkedText(), view.selectedRanges.count == 1, view.selectedRange().length == 0 else { return nil }
        return MathEquation(in: view.string as NSString, caret: view.selectedRange().location, excluding: coordinator.rangesWithoutMath)
    }

    var isTyping: Bool {
        guard let vim = view as? VimTextView, vim.hasVimCommands else { return true }
        return vim.vim?.mode == .insert
    }

    // MARK: - What the editor reports

    /// Returns whether the caret is in an equation, where the other suggestions don't belong.
    @discardableResult
    func textChanged() -> Bool {
        lastSelection = view?.selectedRange()
        guard let view, let equation = equation() else {
            close()
            return false
        }
        let caret = view.selectedRange().location
        let isUndo = view.undoManager?.isUndoing == true || view.undoManager?.isRedoing == true
        if !isAccepting { commandEnd = nil }
        query = isAccepting || isUndo || !isTyping ? nil : MathQuery(in: equation, caret: caret)
        matches = query?.matches ?? []
        // Nothing left to complete.
        if matches.count == 1, let query, !matches[0].command.hasPlaceholders, #"\"# + query.text == matches[0].command.source { matches = [] }
        if !matches.isEmpty, let window = view.window, isFocused(view), let rect = caretRect(at: query?.range.location ?? caret) {
            isPanelLoaded = true
            panel.showList(matches.map(SuggestionRow.init), tint: view.suggestionTint, under: rect, of: window)
        } else {
            query = nil
            if isListOpen { panel.close() }
        }
        checkSoon(equation)
        return true
    }

    /// The caret moved without an edit. Restyling the note sets the same selection again, for example after each
    /// autosave, and that must not close anything.
    func selectionChanged() {
        guard let selection = view?.selectedRange(), selection != lastSelection else { return }
        lastSelection = selection
        commandEnd = nil
        guard isPanelLoaded || wanted != nil || hadGap else { return }
        closeList()
        guard let equation = equation() else { return close() }
        if let wanted, wanted.source != trimmed(equation) { close() }
    }

    func close() {
        check?.cancel()
        query = nil
        wanted = nil
        hadGap = false
        commandEnd = nil
        if isPanelLoaded { panel.close() }
    }

    private func closeList() {
        query = nil
        guard isListOpen else { return }
        panel.close()
        showEquation()
    }

    /// The note scrolled, or was laid out again.
    func reposition() {
        guard isPanelLoaded, panel.isVisible, let view else { return }
        let rect = isListOpen ? caretRect(at: query?.range.location ?? view.selectedRange().location) : wantedRange.flatMap(equationRect)
        guard let rect else { return close() }
        panel.move(under: rect)
    }

    // MARK: - Keys

    /// Returns true when the key was for the list or the placeholders.
    func handle(_ command: Selector) -> Bool {
        guard let view, view.isEditable, !view.hasMarkedText(), isTyping || command == #selector(NSResponder.cancelOperation(_:)) else { return false }
        if isListOpen {
            switch command {
            case #selector(NSResponder.moveUp(_:)): panel.moveSelection(by: -1); return true
            case #selector(NSResponder.moveDown(_:)): panel.moveSelection(by: 1); return true
            case #selector(NSResponder.insertNewline(_:)): accept(panel.selection); return true
            case #selector(NSResponder.cancelOperation(_:)):
                closeList()
                // Vim leaves insert mode with the same key.
                return !((view as? VimTextView)?.hasVimCommands ?? false)
            case #selector(NSResponder.insertTab(_:)):
                // Two variables such as `ab` can look like a command. Inside a placeholder Tab goes on to the next one.
                let isWord = query?.isExplicit == false && !panel.hasMovedSelection
                let isDone = matches.indices.contains(panel.selection) && !panel.hasMovedSelection
                    && query.map { #"\"# + $0.text } == matches[panel.selection].command.source
                if !(isWord || isDone) || equation()?.slot(at: view.selectedRange().location) == nil { accept(panel.selection); return true }
                closeList()
            default: break
            }
        }
        let isBack = command == #selector(NSResponder.insertBacktab(_:))
        guard isBack || command == #selector(NSResponder.insertTab(_:)), let equation = equation() else { return false }
        let caret = view.selectedRange().location
        guard let stop = isBack ? equation.previousStop(before: caret) : equation.nextStop(after: caret) else { return false }
        closeList()
        view.breakUndoCoalescing()
        view.setSelectedRange(NSRange(location: stop, length: 0))
        view.scrollRangeToVisible(NSRange(location: stop, length: 0))
        return true
    }

    /// Returns false when the typed text was handled here.
    func shouldInsert(_ text: String, at range: NSRange) -> Bool {
        guard let view, !isAccepting, range.length == 0 else { return true }
        let end = commandEnd
        commandEnd = nil
        if end == range.location, text.utf16.count == 1, text.utf16.allSatisfy(MathEquation.isLetter) {
            view.insertText(" " + text, replacementRange: range)
            return false
        }
        let source = view.string as NSString
        if text == "}", range.location < source.length, source.character(at: range.location) == 125, equation()?.isBalanced == true {
            view.setSelectedRange(NSRange(location: range.location + 1, length: 0))
            return false
        }
        if text == "$", isClosingDollar(at: range.location, in: source) {
            view.setSelectedRange(NSRange(location: range.location + 1, length: 0))
            return false
        }
        return true
    }

    /// Whether the dollar sign behind the caret ends the equation in front of it, so typing one only has to step over it.
    /// Between the two of an empty `$|$` a second one starts `$$|$$` instead.
    private func isClosingDollar(at caret: Int, in source: NSString) -> Bool {
        guard caret > 0, caret < source.length, source.character(at: caret) == 36, !MathQuery.isEscaped(source, caret) else { return false }
        let code = coordinator.rangesWithoutMath
        if let equation = MathEquation(in: source, caret: caret, excluding: code) {
            return equation.content.upperBound == caret && (equation.isDisplay || equation.content.length > 0)
        }
        // Between the two that end `$$x$$`.
        guard let equation = MathEquation(in: source, caret: caret - 1, excluding: code) else { return false }
        return equation.isDisplay && equation.content.upperBound == caret - 1
    }

    private func accept(_ row: Int) {
        guard let view, let query, matches.indices.contains(row) else { return }
        let command = matches[row].command
        let source = view.string as NSString
        // The note may have been read again from disk in the meantime.
        guard let written = equation(), MathQuery(in: written, caret: view.selectedRange().location) == query else { return closeList() }
        var text = command.source
        if !command.hasPlaceholders, query.range.upperBound < source.length, MathEquation.isLetter(source.character(at: query.range.upperBound)) { text += " " }
        let caret = query.range.location + (command.hasPlaceholders ? command.caret : text.utf16.count)
        isAccepting = true
        view.breakUndoCoalescing()
        view.insertText(text, replacementRange: query.range)
        view.breakUndoCoalescing()
        self.query = nil
        panel.close()
        view.setSelectedRange(NSRange(location: caret, length: 0))
        view.scrollRangeToVisible(NSRange(location: caret, length: 0))
        isAccepting = false
        if !command.hasPlaceholders, text.utf16.last.map(MathEquation.isLetter) == true { commandEnd = caret }
        if let equation = equation() { checkSoon(equation) }
    }

    // MARK: - The finished equation

    private var wantedRange: NSRange?

    /// What will be rendered in the note. A space before the last dollar sign is still being typed after.
    private func trimmed(_ equation: MathEquation) -> String {
        guard !equation.isDisplay else { return equation.source }
        return "$" + equation.source.dropFirst().dropLast().trimmingCharacters(in: .whitespaces) + "$"
    }

    /// Looks at the equation once typing pauses. The picture is only as new as the last pause, which is less restless
    /// than one for every key.
    private func checkSoon(_ equation: MathEquation) {
        check?.cancel()
        if !equation.emptySlots.isEmpty { hadGap = true }
        guard equation.isFilled else {
            wanted = nil
            if isPanelLoaded, !panel.isShowingList { panel.close() }
            return
        }
        check = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, let view, let equation = self.equation(), equation.isFilled else { return }
            wanted = coordinator.mathElement(source: trimmed(equation), isDisplay: equation.isDisplay, at: equation.range.location)
            wantedRange = equation.range
            coordinator.renderVisibleElements(in: view)
            showEquation()
        }
    }

    /// Called when a rendered picture arrives, too.
    func showEquation() {
        guard let wanted, let range = wantedRange, !isListOpen, let view, let window = view.window, isFocused(view),
              // An equation that is broken for a moment, on the way to `\alpha`, leaves the last picture alone.
              case .image(let image) = coordinator.liveRenderer.value(for: wanted), let rect = equationRect(range) else { return }
        // The split view already shows it beside the text.
        let isBeside = (view.superview as? MarkdownSplitContentView)?.splitVisible == true
        let isNew = hadGap
        hadGap = false
        if isBeside && !isNew { return }
        isPanelLoaded = true
        panel.showEquation(isBeside ? nil : image, isNew: isNew, under: rect, of: window)
    }

    // MARK: - Drawing

    /// Marks the empty places of the equation the caret is in.
    func markGaps(in storage: NSTextStorage) {
        hasGaps = false
        guard let view else { return }
        if !view.isEditable { coordinator.closeSuggestions() }
        guard storage.length > 0, let equation = equation(), !equation.emptySlots.isEmpty else { return }
        hasGaps = true
        let size = coordinator.parent.style.size
        for slot in equation.emptySlots where slot.range.location > 0 {
            if slot.range.length > 0 {
                storage.addAttribute(.markdownMathGap, value: false, range: slot.range)
            } else {
                storage.addAttributes([.markdownMathGap: true, .kern: size * MarkdownNSTextView.mathGapWidth], range: NSRange(location: slot.range.location - 1, length: 1))
            }
        }
    }

    private func caretRect(at location: Int) -> NSRect? { view?.visibleCaretRect(at: location) }

    /// Where the equation starts, and below its last line, so that all of its source stays readable.
    private func equationRect(_ range: NSRange) -> NSRect? {
        guard let view, let caret = caretRect(at: view.selectedRange().location) else { return nil }
        let start = caretRect(at: range.location) ?? caret
        let end = caretRect(at: min(range.upperBound, (view.string as NSString).length)) ?? caret
        let bottom = min(caret.minY, end.minY)
        return NSRect(x: min(start.minX, caret.minX), y: bottom, width: 1, height: max(start.maxY, caret.maxY) - bottom)
    }
}

extension SuggestionRow {
    init(_ match: LaTeXMatch) {
        self.init(symbol: match.command.symbol ?? "", title: match.command.title, detail: match.phrase ?? "", isCode: true, name: match.command.name)
    }
}

extension MarkdownNSTextView {
    /// In relation to the size of the text.
    static let mathGapWidth: CGFloat = 0.7

    /// The faint boxes where something still has to be written.
    func drawMathGaps(in characters: NSRange, storage: NSTextStorage, layout: NSLayoutManager, container: NSTextContainer) {
        storage.enumerateAttribute(.markdownMathGap, in: characters) { value, range, _ in
            guard let isKerned = value as? Bool else { return }
            for index in isKerned ? Array(range.location..<range.upperBound) : [range.location] {
                let run = layout.glyphRange(forCharacterRange: isKerned ? NSRange(location: index, length: 1) : range, actualCharacterRange: nil)
                guard run.length > 0 else { continue }
                let font = storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 14)
                let bounds = layout.boundingRect(forGlyphRange: run, in: container)
                let width = isKerned ? storage.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat ?? 0 : bounds.width
                let baseline = layout.lineFragmentRect(forGlyphAt: run.location, effectiveRange: nil).minY + layout.location(forGlyphAt: run.location).y
                let box = NSRect(x: textContainerOrigin.x + bounds.maxX - width, y: textContainerOrigin.y + baseline - font.capHeight - 1,
                                 width: width, height: font.capHeight + 2).insetBy(dx: isKerned ? 1.5 : max(1, (width - font.pointSize * 0.6) / 2), dy: 0)
                let path = NSBezierPath(roundedRect: box, xRadius: 2.5, yRadius: 2.5)
                NSColor.tertiaryLabelColor.withAlphaComponent(0.18).setFill()
                path.fill()
                NSColor.tertiaryLabelColor.setStroke()
                path.lineWidth = 0.75
                path.stroke()
            }
        }
    }
}
