import AppKit

enum VimMode: String {
    case normal = "NORMAL", insert = "INSERT", visual = "VISUAL", visualLine = "V-LINE"
    var isVisual: Bool { self == .visual || self == .visualLine }
}

/// Vim's modes on top of `NSTextView`, which only offers Emacs-style bindings.
///
/// Every edit goes through the text view, so undo, autosave and live styling see ordinary typing.
/// Yanked text is on the Mac's clipboard, so it can be pasted in other apps and the other way round.
@MainActor
final class VimKeys {
    private(set) var mode = VimMode.normal { didSet { if oldValue != mode { onModeChange?(mode) } } }
    /// What has been typed of a command, such as `2d`.
    private(set) var pending = ""
    var onModeChange: ((VimMode) -> Void)?
    /// `/` and `?`, which open the find bar from the cursor.
    var onFind: ((VimSearch) -> Void)?
    /// `n` and `N`, which go to the next match from the cursor.
    var onFindStep: ((VimSearch) -> Void)?
    /// An editing command was used in text that can only be read.
    var onEditReadOnly: (() -> Void)?
    /// Where typed text really ends, for text that was completed behind the caret, such as closing braces.
    var insertEnd: ((_ start: Int, _ end: Int) -> Int)?

    private unowned let view: NSTextView
    private var anchor = 0
    private var cursor = 0
    private var wantedColumn: Int?
    private var lastFind: (key: Character, character: Character)?
    private var lineRegister: String?
    /// The last copied text with its fonts and colours, for RTF files.
    private var richRegister: NSAttributedString?
    private var insertStart = 0
    private var currentKeys: [(Character, Bool)] = []
    private var lastChange: (keys: [(Character, Bool)], inserted: String?)?
    private var isRepeating = false
    private var changed = false
    /// `?` searches upward, and then `n` does too.
    private var searchForward = true
    /// Where the cursor and selection were when `/` was typed, to go back to if the search is cancelled.
    private var searchOrigin: (anchor: Int, cursor: Int, mode: VimMode)?

    private let pasteboard: NSPasteboard

    init(view: NSTextView, pasteboard: NSPasteboard = .general) {
        self.view = view
        self.pasteboard = pasteboard
    }

    private var text: VimText { VimText(view.string) }

    /// The character under the block cursor, or nil where the normal caret belongs.
    var blockCursor: Int? {
        guard mode != .insert else { return nil }
        if mode.isVisual { return cursor }
        return view.selectedRange().length == 0 ? view.selectedRange().location : nil
    }

    func reset() {
        pending = ""
        currentKeys = []
        mode = .normal
        move(to: text.clamp(view.selectedRange().location))
    }

    // MARK: - Keys

    /// Returns false for keys the text view handles itself.
    func handle(_ event: NSEvent) -> Bool {
        guard !view.hasMarkedText() else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        guard !flags.contains(.command) else { return false }
        if event.keyCode == 53 || (flags == .control && event.charactersIgnoringModifiers == "[") {
            escape()
            // The text view still closes its popups and clears armed tools.
            return false
        }
        if mode == .insert { return false }
        if flags == .control {
            guard let key = event.charactersIgnoringModifiers?.first, "rdufb".contains(key) else { return false }
            press(key, control: true)
            return true
        }
        // Arrows and the other function keys move as usual. Characters typed with ⌥, such as [ or { on many
        // keyboards, are commands like any other.
        guard let key = event.characters?.first, let scalar = key.unicodeScalars.first,
              !(0xF700...0xF8FF).contains(scalar.value) else {
            if mode.isVisual { leaveVisual() }
            wantedColumn = nil
            return false
        }
        press(key == "\u{7F}" ? "\u{8}" : key)
        return true
    }

    func escape() {
        switch mode {
        case .insert:
            finishInsert()
        case .visual, .visualLine:
            leaveVisual()
        case .normal:
            break
        }
        pending = ""
        currentKeys = []
    }

    func press(_ keys: String) { for key in keys { if key == "\u{1B}" { escape() } else { press(key) } } }

    func press(_ key: Character, control: Bool = false) {
        guard mode != .insert else {
            // Only when a change is repeated or tested; typing reaches the text view directly.
            view.insertText(String(key), replacementRange: view.selectedRange())
            return
        }
        syncWithSelection()
        searchOrigin = nil
        if pending.isEmpty { currentKeys = []; changed = false }
        currentKeys.append((key, control))
        if control {
            pending = ""
            controlKey(key)
        } else {
            pending.append(key)
            if run(pending) { pending = "" }
        }
        if pending.isEmpty, changed, mode != .insert, !isRepeating { lastChange = (currentKeys, nil) }
        view.needsDisplay = true
    }

    /// Takes over a selection made with the mouse or by the app.
    private func syncWithSelection() {
        let selection = view.selectedRange()
        switch mode {
        case .normal:
            if selection.length > 0 {
                anchor = selection.location
                cursor = text.before(selection.upperBound)
                mode = .visual
            } else {
                cursor = text.clamp(selection.location)
            }
        case .visual, .visualLine:
            if selection != visualRange { if selection.length == 0 { mode = .normal; cursor = text.clamp(selection.location) }
                else { anchor = selection.location; cursor = text.before(selection.upperBound); mode = .visual } }
        case .insert: break
        }
    }

    private func controlKey(_ key: Character) {
        switch key {
        case "r": view.undoManager?.redo(); settle()
        case "d", "f": page(1, half: key == "d")
        case "u", "b": page(-1, half: key == "u")
        default: break
        }
    }

    private func page(_ direction: Int, half: Bool) {
        let height = view.enclosingScrollView?.documentVisibleRect.height ?? 400
        let lineHeight = max(12, view.layoutManager.map { $0.defaultLineHeight(for: view.font ?? .systemFont(ofSize: 16)) } ?? 20) * 1.3
        let lines = max(1, Int(height / lineHeight * (half ? 0.5 : 0.9)))
        vertical(direction * lines)
    }

    // MARK: - Commands

    /// Runs a command once it is complete. Returns false while more keys are needed.
    private func run(_ command: String) -> Bool {
        var rest = Substring(command)
        let count = Self.count(&rest)
        guard let key = rest.first else { return false }
        let tail = rest.dropFirst()

        if mode.isVisual { return runVisual(key, tail, count) }

        if "dcy><".contains(key) {
            var tail = tail
            let inner = Self.count(&tail)
            guard !tail.isEmpty else { return false }
            let total = count == nil && inner == nil ? nil : (count ?? 1) * (inner ?? 1)
            return operate(key, tail, total)
        }
        if key == "r" {
            guard let new = tail.first else { return false }
            let range = characters(count ?? 1)
            // With fewer characters left than that, nothing changes.
            if range.length > 0, text.text.substring(with: range).count == count ?? 1 {
                replace(range, with: String(repeating: new == "\r" ? "\n" : String(new), count: count ?? 1))
                move(to: text.clamp(max(range.location, range.location + String(new).utf16.count * ((count ?? 1) - 1))))
            }
            return true
        }
        if let (motion, complete) = motion(key, tail, count) {
            if complete, let motion { move(to: motion.linewise || key != "$" ? text.clamp(motion.target) : motion.target, keepColumn: "jk".contains(key)) }
            return complete
        }
        switch key {
        case "i": insert(at: cursor)
        case "a": insert(at: cursor < text.line(at: cursor).end ? text.after(cursor) : cursor)
        case "I": insert(at: insertionStart())
        case "A": insert(at: text.line(at: cursor).end)
        case "o":
            view.setSelectedRange(NSRange(location: text.line(at: cursor).end, length: 0))
            // The editor's own return key continues lists and quotes.
            changed = true
            view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            insert(at: view.selectedRange().location)
        case "O":
            let line = text.line(at: cursor)
            let indent = text.text.substring(with: NSRange(location: line.start, length: line.end - line.start)).prefix { $0 == " " || $0 == "\t" }
            replace(NSRange(location: line.start, length: 0), with: indent + "\n")
            insert(at: line.start + indent.utf16.count)
        case "v": anchor = cursor; mode = .visual; showVisual()
        case "V": anchor = cursor; mode = .visualLine; showVisual()
        case "x": delete(characters(count ?? 1))
        case "X":
            var start = cursor
            for _ in 0..<(count ?? 1) where start > text.line(at: cursor).start { start = text.before(start) }
            delete(NSRange(location: start, length: cursor - start))
        case "s":
            let range = characters(count ?? 1)
            yank(range)
            replace(range, with: "")
            insert(at: range.location)
        case "S": return operate("c", "c", count)
        case "D": return operate("d", "$", count)
        case "C": return operate("c", "$", count)
        case "Y": return operate("y", "y", count)
        case "p", "P": paste(after: key == "p", count: count ?? 1)
        case "J": join(count ?? 2)
        case "~":
            let range = characters(count ?? 1)
            if range.length > 0 { toggleCase(range); move(to: text.clamp(range.upperBound)) }
        case "u": for _ in 0..<(count ?? 1) { view.undoManager?.undo() }; settle()
        case ".": repeatChange()
        case "/", "?": search(forward: key == "/")
        case "n", "N": onFindStep?(VimSearch(from: cursor, forward: (key == "n") == searchForward))
        default: break
        }
        return true
    }

    private func runVisual(_ key: Character, _ tail: Substring, _ count: Int?) -> Bool {
        if "ia".contains(key) {
            guard let object = tail.first else { return false }
            if let (range, linewise) = text.object(object, at: cursor, around: key == "a"), range.length > 0 {
                anchor = range.location
                cursor = text.before(range.upperBound)
                mode = linewise ? .visualLine : .visual
                showVisual()
            }
            return true
        }
        if key == "r" {
            guard let new = tail.first else { return false }
            let range = visualRange
            let old = text.text.substring(with: range)
            mode = .normal
            replace(range, with: String(old.map { $0.isNewline ? $0 : new }))
            move(to: text.clamp(range.location))
            return true
        }
        if let (motion, complete) = motion(key, tail, count) {
            if complete, let motion {
                cursor = key == "$" ? text.line(at: motion.target).end : min(motion.target, text.length)
                if !"jk".contains(key) { wantedColumn = nil }
                showVisual()
            }
            return complete
        }
        let range = visualRange, lines = mode == .visualLine
        switch key {
        case "v", "V":
            let new: VimMode = key == "v" ? .visual : .visualLine
            if mode == new { leaveVisual() } else { mode = new; showVisual() }
        case "o": swap(&anchor, &cursor); showVisual()
        case "d", "x", "X", "D":
            mode = .normal
            delete(range, linewise: lines)
        case "y", "Y":
            yank(range, linewise: lines)
            mode = .normal
            move(to: text.clamp(range.location))
        case "c", "s", "S", "C":
            mode = .normal
            change(range, linewise: lines)
        case "p", "P":
            let board = pasteboard.string(forType: .string) ?? ""
            mode = .normal
            var new = board
            if lines {
                // The last line may have no line break of its own.
                let hasBreak = text.line(at: range.location).next > text.line(at: range.location).end && text.line(at: range.upperBound).start == range.upperBound
                if board.hasSuffix("\n"), !hasBreak { new.removeLast() } else if !board.hasSuffix("\n"), hasBreak { new += "\n" }
            } else if board == lineRegister {
                new = "\n" + board
            }
            yank(range, linewise: lines)
            replace(range, with: new)
            move(to: text.clamp(range.location))
        case ">", "<": mode = .normal; indent(range, by: key == ">" ? 1 : -1)
        case "J": mode = .normal; cursor = range.location; join(max(2, lineCount(range)))
        case "~": mode = .normal; toggleCase(range); move(to: range.location)
        case "u", "U":
            let old = text.text.substring(with: range)
            mode = .normal
            replace(range, with: key == "u" ? old.lowercased() : old.uppercased())
            move(to: range.location)
        // The selection stretches to the match, as with any other motion.
        case "/", "?": search(forward: key == "/")
        case "n", "N": onFindStep?(VimSearch(from: cursor, forward: (key == "n") == searchForward))
        default: break
        }
        return true
    }

    // MARK: - Search

    private func search(forward: Bool) {
        searchForward = forward
        searchOrigin = (anchor, cursor, mode)
        onFind?(VimSearch(from: cursor, forward: forward))
    }

    /// Goes to a match the find bar chose. In Visual mode the selection stretches to its first character, as in Vim.
    func reveal(_ match: NSRange) {
        guard mode != .insert else {
            view.setSelectedRange(match)
            return
        }
        wantedColumn = nil
        if mode.isVisual {
            cursor = min(match.location, text.before(text.length))
            showVisual()
        } else {
            move(to: text.clamp(match.location))
        }
    }

    /// The search was confirmed, so the cursor stays at the match.
    func finishSearch() { searchOrigin = nil }

    /// Esc in the find bar puts the cursor and selection back where `/` was typed.
    func cancelSearch() {
        guard let origin = searchOrigin else { return }
        searchOrigin = nil
        anchor = origin.anchor
        mode = origin.mode
        if mode.isVisual {
            cursor = origin.cursor
            showVisual()
        } else {
            move(to: origin.cursor)
        }
    }

    // MARK: - Operators

    private func operate(_ name: Character, _ tail: Substring, _ count: Int?) -> Bool {
        guard let key = tail.first else { return false }
        var range: NSRange
        var linewise = false
        if key == name {
            let start = text.line(at: cursor).start
            let last = text.lineStart(byMoving: (count ?? 1) - 1, from: cursor) ?? start
            range = NSRange(location: start, length: text.line(at: last).next - start)
            linewise = true
        } else if "ia".contains(key) {
            guard let object = tail.dropFirst().first else { return false }
            guard let found = text.object(object, at: cursor, around: key == "a") else { return true }
            (range, linewise) = found
        } else {
            // `cw` stops at the end of the word instead of taking the space after it.
            let onWord = cursor < text.length && !text.isSpace(cursor)
            let used: Character = name == "c" && onWord && key == "w" ? "e" : name == "c" && onWord && key == "W" ? "E" : key
            let from = used != key && isWordEnd(big: used == "E") ? cursor - 1 : cursor
            guard let (result, complete) = motion(used, tail.dropFirst(), count, from: from) else { return true }
            guard complete else { return false }
            guard var target = result else { return true }
            let line = text.line(at: cursor)
            if "wW".contains(key), name != "c", line.start == line.end, target.target > cursor { target = VimText.Motion(target: cursor, linewise: true) }
            if "wW".contains(used), target.target > cursor {
                // The last word of a line ends the deletion there, not at the next line's first word.
                var last = cursor
                for _ in 1..<max(1, count ?? 1) { last = text.nextWord(last, big: used == "W") }
                let end = text.line(at: last).end
                if target.target > end { target.target = max(end, cursor) }
            }
            if target.linewise {
                let start = text.line(at: min(cursor, target.target)).start
                range = NSRange(location: start, length: text.line(at: max(cursor, target.target)).next - start)
                linewise = true
            } else {
                let low = min(cursor, target.target)
                var high = max(cursor, target.target)
                if target.inclusive { high = text.after(high) }
                // A motion that ends where a line starts leaves the line break before it, or takes only whole lines.
                let end = text.line(at: high)
                if !target.inclusive, high == end.start, end.start > text.line(at: low).start {
                    linewise = (text.line(at: low).start..<low).allSatisfy(text.isSpace)
                    if !linewise { high = text.line(at: high - 1).end }
                }
                let start = linewise ? text.line(at: low).start : low
                range = NSRange(location: start, length: high - start)
            }
        }
        switch name {
        case "d": delete(range, linewise: linewise)
        case "c": change(range, linewise: linewise)
        case "y":
            yank(range, linewise: linewise)
            if !linewise { move(to: range.location) } else if range.location < text.line(at: cursor).start { move(to: text.place(column: text.column(cursor), onLineAt: range.location)) }
        case ">": indent(range, by: 1)
        case "<": indent(range, by: -1)
        default: break
        }
        return true
    }

    private func isWordEnd(big: Bool) -> Bool {
        let next = text.after(cursor)
        return next >= text.length || text.isSpace(next) || text.nextWord(cursor, big: big) == next
    }

    /// Nil when the key is no motion. The flag is false while it needs another key.
    private func motion(_ key: Character, _ tail: Substring, _ count: Int?, from start: Int? = nil) -> (VimText.Motion?, Bool)? {
        let text = text, n = count ?? 1
        let from = start ?? cursor
        func times(_ step: (Int) -> Int) -> Int { (0..<n).reduce(max(0, from)) { at, _ in step(at) } }
        typealias M = VimText.Motion
        switch key {
        case "h", "\u{8}":
            let start = text.line(at: from).start
            return (M(target: max(start, times { $0 > start ? text.before($0) : $0 })), true)
        case "l", " ":
            let end = text.line(at: from).end
            return (M(target: min(end, times { $0 < end ? text.after($0) : $0 })), true)
        case "j", "k", "\r", "+", "-":
            let down = key != "k" && key != "-"
            guard let line = text.lineStart(byMoving: down ? n : -n, from: from) else { return (nil, true) }
            if key == "j" || key == "k" {
                let column = wantedColumn ?? text.column(from)
                wantedColumn = column
                return (M(target: text.place(column: column, onLineAt: line), linewise: true), true)
            }
            return (M(target: text.firstNonBlank(line), linewise: true), true)
        case "w", "W": return (M(target: times { text.nextWord($0, big: key == "W") }), true)
        case "b", "B": return (M(target: times { text.previousWord($0, big: key == "B") }), true)
        case "e", "E":
            let target = (0..<n).reduce(from) { at, _ in text.wordEnd(at, big: key == "E") }
            return (M(target: target, inclusive: true), true)
        case "0": return (M(target: text.line(at: from).start), true)
        case "^": return (M(target: text.firstNonBlank(from)), true)
        case "_": return (M(target: text.firstNonBlank(text.lineStart(byMoving: n - 1, from: from) ?? from), linewise: true), true)
        case "$":
            let line = text.lineStart(byMoving: n - 1, from: from) ?? from
            return (M(target: text.lastColumn(of: n == 1 ? from : line), inclusive: text.line(at: line).start < text.line(at: line).end), true)
        case "G":
            let line = count.map(text.start(ofLine:)) ?? text.line(at: text.length).start
            return (M(target: text.firstNonBlank(line), linewise: true), true)
        case "{", "}":
            return (M(target: times { text.paragraph($0, forward: key == "}") }), true)
        case "%": return (text.matchingBracket(from).map { M(target: $0, inclusive: true) }, true)
        case "f", "F", "t", "T":
            guard let character = tail.first else { return (nil, false) }
            lastFind = (key, character)
            return (found(key, character, from, n), true)
        case ";", ",":
            guard let lastFind else { return (nil, true) }
            let flip: [Character: Character] = ["f": "F", "F": "f", "t": "T", "T": "t"]
            let used = key == ";" ? lastFind.key : flip[lastFind.key]!
            // Step over the character that `t` stopped in front of.
            let near = used == "t" ? text.after(from) : used == "T" ? text.before(from) : from
            return (found(used, lastFind.character, near, n), true)
        case "g":
            guard let second = tail.first else { return (nil, false) }
            switch second {
            case "g": return (M(target: text.firstNonBlank(text.start(ofLine: n)), linewise: true), true)
            case "e", "E": return (M(target: times { text.previousWordEnd($0, big: second == "E") }, inclusive: true), true)
            case "j", "k":
                // One row on screen, for long wrapped paragraphs.
                view.setSelectedRange(NSRange(location: from, length: 0))
                for _ in 0..<n { view.doCommand(by: second == "j" ? #selector(NSResponder.moveDown(_:)) : #selector(NSResponder.moveUp(_:))) }
                return (M(target: view.selectedRange().location), true)
            case "_":
                let line = text.line(at: from)
                var last = text.lastColumn(of: from)
                while last > line.start, text.isSpace(last) { last = text.before(last) }
                return (M(target: last, inclusive: line.start < line.end), true)
            default: return (nil, true)
            }
        default:
            return nil
        }
    }

    private func found(_ key: Character, _ character: Character, _ from: Int, _ count: Int) -> VimText.Motion? {
        let forward = key == "f" || key == "t"
        return text.find(character, from: from, forward: forward, until: key == "t" || key == "T", count: count)
            .map { VimText.Motion(target: $0, inclusive: forward) }
    }

    private static func count(_ rest: inout Substring) -> Int? {
        guard let first = rest.first, ("1"..."9").contains(first) else { return nil }
        let digits = rest.prefix { ("0"..."9").contains($0) }
        rest = rest.dropFirst(digits.count)
        return min(9999, Int(digits) ?? 9999)
    }

    // MARK: - Cursor

    private func move(to location: Int, keepColumn: Bool = false) {
        cursor = pastBullet(min(max(0, location), text.length))
        if !keepColumn { wantedColumn = nil }
        let range = NSRange(location: cursor, length: 0)
        if view.selectedRange() != range { view.setSelectedRange(range) }
        view.scrollRangeToVisible(range)
    }

    private func vertical(_ delta: Int) {
        guard let line = text.lineStart(byMoving: delta, from: cursor) else { return }
        let column = wantedColumn ?? text.column(cursor)
        let target = text.place(column: column, onLineAt: line)
        if mode.isVisual { cursor = target; showVisual() } else { move(to: target, keepColumn: true) }
        wantedColumn = column
    }

    /// After undo and redo, which choose a selection of their own.
    private func settle() { mode = .normal; move(to: text.clamp(view.selectedRange().location)) }

    private var visualRange: NSRange {
        let low = min(anchor, cursor), high = max(anchor, cursor)
        if mode == .visualLine {
            let start = text.line(at: low).start
            return NSRange(location: start, length: text.line(at: high).next - start)
        }
        return NSRange(location: low, length: min(text.length, text.after(high)) - low)
    }

    private func showVisual() {
        view.setSelectedRange(visualRange)
        view.scrollRangeToVisible(NSRange(location: min(cursor, text.length), length: 0))
    }

    private func leaveVisual() {
        mode = .normal
        move(to: text.clamp(cursor))
    }

    // MARK: - Edits

    private func insertionStart() -> Int {
        let line = text.line(at: cursor)
        var index = line.start
        while index < line.end, text.isSpace(index) { index += 1 }
        return pastBullet(index)
    }

    /// The `- ` behind a drawn bullet is hidden, so the cursor rests on the item's text instead.
    private func pastBullet(_ location: Int) -> Int {
        guard let storage = view.textStorage, location < storage.length,
              storage.attribute(.markdownBullet, at: location, effectiveRange: nil) != nil else { return location }
        let end = text.line(at: location).end
        var index = location
        while index < end, storage.attribute(.markdownBullet, at: index, effectiveRange: nil) != nil
                || storage.attribute(.markdownHidden, at: index, effectiveRange: nil) != nil { index += 1 }
        return index
    }

    private func insert(at location: Int) {
        guard view.isEditable else { onEditReadOnly?(); return }
        mode = .insert
        wantedColumn = nil
        view.breakUndoCoalescing()
        view.setSelectedRange(NSRange(location: min(location, text.length), length: 0))
        view.scrollRangeToVisible(view.selectedRange())
        insertStart = view.selectedRange().location
    }

    private func finishInsert() {
        let end = view.selectedRange().location
        if !isRepeating {
            let typedEnd = end > insertStart ? min(text.length, max(end, insertEnd?(insertStart, end) ?? end)) : end
            let typed = end > insertStart && end <= text.length
                ? text.text.substring(with: NSRange(location: insertStart, length: typedEnd - insertStart)) : ""
            if changed || !typed.isEmpty { lastChange = (currentKeys, typed) }
        }
        view.breakUndoCoalescing()
        mode = .normal
        let line = text.line(at: end)
        move(to: text.clamp(end > line.start ? text.before(end) : end))
    }

    private func repeatChange() {
        guard let change = lastChange, !isRepeating else { return }
        isRepeating = true
        pending = ""
        for (key, control) in change.keys { press(key, control: control) }
        if mode == .insert {
            if let inserted = change.inserted, !inserted.isEmpty { replace(view.selectedRange(), with: inserted, cursorAtEnd: true) }
            finishInsert()
        }
        isRepeating = false
        changed = false
    }

    /// The characters from the cursor to the right, never past the line.
    private func characters(_ count: Int) -> NSRange {
        let end = text.line(at: cursor).end
        var index = cursor
        for _ in 0..<count where index < end { index = text.after(index) }
        return NSRange(location: cursor, length: index - cursor)
    }

    private func replace(_ range: NSRange, with new: String, rich: NSAttributedString? = nil, cursorAtEnd: Bool = false) {
        guard range.length > 0 || !new.isEmpty else { return }
        guard view.isEditable else { onEditReadOnly?(); return }
        view.breakUndoCoalescing()
        guard view.shouldChangeText(in: range, replacementString: new) else { return }
        if let rich, let storage = view.textStorage {
            storage.replaceCharacters(in: range, with: rich)
        } else {
            view.replaceCharacters(in: range, with: new)
        }
        view.setSelectedRange(NSRange(location: range.location + (cursorAtEnd ? new.utf16.count : 0), length: 0))
        view.didChangeText()
        view.breakUndoCoalescing()
        changed = true
    }

    private func yank(_ range: NSRange, linewise: Bool = false) {
        guard range.length > 0 else { return }
        var copied = text.text.substring(with: range)
        if linewise, copied.last?.isNewline != true { copied += "\n" }
        lineRegister = linewise ? copied : nil
        pasteboard.clearContents()
        pasteboard.setString(copied, forType: .string)
        richRegister = nil
        guard view.isRichText, let storage = view.textStorage else { return }
        let rich = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        if rich.length < copied.utf16.count { rich.append(NSAttributedString(string: "\n", attributes: rich.attributes(at: rich.length - 1, effectiveRange: nil))) }
        richRegister = rich
        if let data = rich.rtf(from: NSRange(location: 0, length: rich.length)) { pasteboard.setData(data, forType: .rtf) }
    }

    private func delete(_ range: NSRange, linewise: Bool = false) {
        guard range.length > 0 else { return }
        yank(range, linewise: linewise)
        var removed = range
        // The last line has no line break of its own, so it takes the one before it.
        if linewise, range.upperBound == text.length, range.location > 0, text.line(at: text.length).start != text.length {
            removed.location -= 1
            removed.length += 1
        }
        replace(removed, with: "")
        move(to: linewise ? text.firstNonBlank(min(range.location, text.length)) : text.clamp(range.location))
    }

    private func change(_ range: NSRange, linewise: Bool) {
        var range = range
        yank(range, linewise: linewise)
        if linewise {
            // The line itself stays, with its indentation.
            let line = text.line(at: range.location)
            var start = line.start
            while start < line.end, text.isSpace(start) { start += 1 }
            let last = text.line(at: max(range.location, range.upperBound - 1))
            range = NSRange(location: start, length: max(0, last.end - start))
        }
        replace(range, with: "")
        changed = true
        insert(at: range.location)
    }

    private func paste(after: Bool, count: Int) {
        guard let board = pasteboard.string(forType: .string), !board.isEmpty else { return }
        let repeated = String(repeating: board, count: count)
        let rich = richRegister.flatMap { $0.string == board ? $0 : nil }.map { copied in
            let all = NSMutableAttributedString()
            for _ in 0..<count { all.append(copied) }
            return all
        }
        if board == lineRegister {
            let line = text.line(at: cursor)
            if after, line.next == line.end {
                // The text has no last line break, so the copied one moves in front.
                let moved = rich.map { all in
                    let end = NSRange(location: all.length - 1, length: 1), lineBreak = all.attributedSubstring(from: end)
                    all.deleteCharacters(in: end)
                    all.insert(lineBreak, at: 0)
                    return all
                }
                replace(NSRange(location: line.end, length: 0), with: "\n" + repeated.dropLast(), rich: moved)
                move(to: text.firstNonBlank(line.end + 1))
            } else {
                let start = after ? line.next : line.start
                replace(NSRange(location: start, length: 0), with: repeated, rich: rich)
                move(to: text.firstNonBlank(start))
            }
        } else {
            let start = after && cursor < text.line(at: cursor).end ? text.after(cursor) : cursor
            replace(NSRange(location: start, length: 0), with: repeated, rich: rich)
            move(to: text.clamp(text.before(start + repeated.utf16.count)))
        }
    }

    private func join(_ count: Int) {
        for _ in 0..<max(1, count - 1) {
            let line = text.line(at: cursor)
            guard line.next > line.end else { return }
            var next = line.next
            let end = text.line(at: next).end
            while next < end, text.isSpace(next) { next += 1 }
            let needsSpace = line.end > line.start && next < end && !text.isSpace(line.end - 1)
            replace(NSRange(location: line.end, length: next - line.end), with: needsSpace ? " " : "")
            move(to: text.clamp(line.end))
        }
    }

    private func toggleCase(_ range: NSRange) {
        let old = text.text.substring(with: range)
        replace(range, with: old.map { $0.isUppercase ? $0.lowercased() : $0.uppercased() }.joined())
    }

    private func lineCount(_ range: NSRange) -> Int {
        var count = 0, location = range.location
        while location < range.upperBound { count += 1; let next = text.line(at: location).next; guard next > location else { break }; location = next }
        return count
    }

    private func indent(_ range: NSRange, by direction: Int) {
        let start = text.line(at: range.location).start
        let end = text.line(at: max(start, range.upperBound - 1)).end
        let block = NSRange(location: start, length: end - start)
        let lines = text.text.substring(with: block).components(separatedBy: "\n").map { line -> String in
            if direction > 0 { return line.isEmpty ? line : "  " + line }
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            return String(line.dropFirst(line.prefix(2).prefix { $0 == " " }.count))
        }
        replace(block, with: lines.joined(separator: "\n"))
        move(to: text.firstNonBlank(start))
    }
}
