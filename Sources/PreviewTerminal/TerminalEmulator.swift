import Foundation

struct TerminalPosition: Equatable, Comparable, Sendable {
    /// Counted from the first line ever printed, so it stays put while output scrolls.
    var line: Int
    var column: Int
    static func < (a: Self, b: Self) -> Bool { a.line == b.line ? a.column < b.column : a.line < b.line }
}

/// The screen of an xterm-compatible terminal. Apple ships no terminal component, so this holds the grid
/// and applies what `TerminalParser` reads. It knows nothing about processes or drawing.
struct TerminalEmulator: Sendable {
    enum CursorShape: Sendable { case block, underline, bar }
    enum MouseMode: Sendable { case off, click, drag, move }

    struct Modes: Equatable, Sendable {
        var applicationCursor = false
        var origin = false
        var wrap = true
        var insert = false
        var newLine = false
        var bracketedPaste = false
        var focusReports = false
        var mouse = MouseMode.off
        var sgrMouse = false
        var alternateScroll = true
    }

    private struct SavedCursor: Sendable {
        var row = 0, column = 0
        var style = TerminalStyle()
        var charsets = [false, false]
        var activeCharset = 0
        var origin = false
    }

    static let scrollbackLimit = 5000

    private(set) var columns: Int
    private(set) var rows: Int
    private(set) var screen: [TerminalLine]
    private(set) var scrollback: [TerminalLine] = []
    /// Lines dropped from the start of the scrollback so far.
    private(set) var droppedLines = 0
    private(set) var cursorRow = 0
    private(set) var cursorColumn = 0
    private(set) var modes = Modes()
    private(set) var cursorVisible = true
    private(set) var cursorShape = CursorShape.block
    private(set) var isAlternate = false
    private(set) var title = ""
    private(set) var workingDirectory: String?
    /// Between these a program is partway through a redraw.
    private(set) var isSynchronizing = false
    private(set) var clusters: [String] = []

    /// Bytes the program is waiting for, and things the window should do.
    var replies: [UInt8] = []
    var bell = false
    /// What a program is told when it asks for the colours, so it can pick a light or dark theme.
    var reportedForeground = (r: 0xD4, g: 0xD4, b: 0xD4)
    var reportedBackground = (r: 0x1E, g: 0x1E, b: 0x1E)

    private var parser = TerminalParser()
    private var style = TerminalStyle()
    private var pendingWrap = false
    private var scrollTop = 0
    private var scrollBottom: Int
    private var tabStops: Set<Int>
    /// True where G0/G1 are the line-drawing set.
    private var charsets = [false, false]
    private var activeCharset = 0
    private var saved = SavedCursor()
    private var savedMain = SavedCursor()
    private var mainScreen: [TerminalLine] = []
    private var lastScalar: Unicode.Scalar?
    private var joinsNext = false
    private var clusterIndex: [String: UInt32] = [:]

    init(columns: Int, rows: Int) {
        self.columns = max(2, columns)
        self.rows = max(1, rows)
        screen = Array(repeating: TerminalLine(), count: max(1, rows))
        scrollBottom = max(1, rows) - 1
        tabStops = Set(stride(from: 8, to: 1000, by: 8))
    }

    // MARK: - Reading

    var lineCount: Int { scrollback.count + rows }
    var firstLine: Int { droppedLines }
    /// The absolute number of the first line of the live screen.
    var screenStart: Int { droppedLines + scrollback.count }

    func line(_ absolute: Int) -> TerminalLine {
        let index = absolute - droppedLines
        guard index >= 0 else { return TerminalLine() }
        if index < scrollback.count { return scrollback[index] }
        let row = index - scrollback.count
        return row < screen.count ? screen[row] : TerminalLine()
    }

    func text(of cell: TerminalCell) -> String {
        if cell.code & TerminalCell.clusterBit != 0 {
            let index = Int(cell.code & ~TerminalCell.clusterBit)
            return index < clusters.count ? clusters[index] : " "
        }
        guard cell.code != 0, let scalar = Unicode.Scalar(cell.code) else { return " " }
        return String(Character(scalar))
    }

    /// Text from `start` up to, not including, `end`. Lines that only wrapped are joined again.
    func text(from start: TerminalPosition, to end: TerminalPosition) -> String {
        guard start < end else { return "" }
        var result = ""
        for number in max(start.line, firstLine)...min(end.line, firstLine + lineCount - 1) {
            let line = line(number)
            let from = number == start.line ? start.column : 0
            let to = number == end.line ? min(end.column, columns) : columns
            var part = ""
            if from < to { for column in from..<to where line[column].width != 0 { part += text(of: line[column]) } }
            let continues = line.wraps && number != end.line
            if !continues { while part.last == " " { part.removeLast() } }
            result += part
            if number != end.line, !continues { result += "\n" }
        }
        return result
    }

    /// Everything on the live screen, for tests and accessibility.
    var screenText: String {
        text(from: TerminalPosition(line: screenStart, column: 0), to: TerminalPosition(line: screenStart + rows - 1, column: columns))
    }

    // MARK: - Writing

    mutating func feed(_ bytes: some Sequence<UInt8>) {
        // Taken out while it runs: it calls back into this value.
        var parser = self.parser
        for byte in bytes { parser.consume(byte, into: &self) }
        self.parser = parser
    }

    mutating func print(_ input: Unicode.Scalar) {
        var scalar = input
        if charsets[activeCharset], let drawn = Self.lineDrawing[scalar.value] { scalar = drawn }
        let width = TerminalWidth.of(scalar)
        if width == 0 || joinsNext {
            joinsNext = scalar.value == 0x200D
            extendPreviousCell(with: scalar)
            return
        }
        lastScalar = scalar
        if pendingWrap, modes.wrap {
            screen[cursorRow].wraps = true
            cursorColumn = 0
            lineFeed()
        }
        pendingWrap = false
        if width == 2, cursorColumn == columns - 1 {
            guard modes.wrap else { return }
            clearWidePartner(at: cursorColumn)
            screen[cursorRow].set(.gap, at: cursorColumn)
            screen[cursorRow].wraps = true
            cursorColumn = 0
            lineFeed()
        }
        if modes.insert { insertBlanks(width) }
        clearWidePartner(at: cursorColumn)
        if width == 2 { clearWidePartner(at: cursorColumn + 1) }
        screen[cursorRow].set(TerminalCell(code: scalar.value, style: style, width: UInt8(width)), at: cursorColumn)
        if width == 2 { screen[cursorRow].set(TerminalCell(code: 0, style: style, width: 0), at: cursorColumn + 1) }
        cursorColumn += width
        if cursorColumn >= columns {
            cursorColumn = columns - 1
            pendingWrap = true
        }
    }

    private mutating func extendPreviousCell(with scalar: Unicode.Scalar) {
        var column = pendingWrap ? cursorColumn : cursorColumn - 1
        if column > 0, screen[cursorRow][column].width == 0 { column -= 1 }
        guard column >= 0 else { return }
        var cell = screen[cursorRow][column]
        let cluster = text(of: cell) + String(Character(scalar))
        guard cluster.unicodeScalars.count <= 12 else { return }
        if let known = clusterIndex[cluster] {
            cell.code = known
        } else {
            // A program could print endless combinations. Past this they show without the extra marks.
            guard clusters.count < 20_000 else { return }
            let code = TerminalCell.clusterBit | UInt32(clusters.count)
            clusters.append(cluster)
            clusterIndex[cluster] = code
            cell.code = code
        }
        screen[cursorRow].set(cell, at: column)
    }

    /// Overwriting half of a wide character removes the other half too.
    private mutating func clearWidePartner(at column: Int) {
        let cell = screen[cursorRow][column]
        if cell.width == 0, cell != .gap, column > 0 {
            screen[cursorRow].set(TerminalCell(code: 0, style: cell.style), at: column - 1)
        } else if cell.width == 2, column + 1 < columns {
            screen[cursorRow].set(TerminalCell(code: 0, style: cell.style), at: column + 1)
        }
    }

    mutating func control(_ byte: UInt8) {
        switch byte {
        case 0x07: bell = true
        case 0x08:
            if cursorColumn > 0 { cursorColumn -= 1 }
            pendingWrap = false
        case 0x09: tab(forward: 1)
        case 0x0A, 0x0B, 0x0C:
            if modes.newLine { cursorColumn = 0 }
            lineFeed()
            pendingWrap = false
        case 0x0D:
            cursorColumn = 0
            pendingWrap = false
        case 0x0E: activeCharset = 1
        case 0x0F: activeCharset = 0
        default: break
        }
    }

    mutating func escape(_ final: UInt8, intermediate: UInt8?) {
        if let intermediate {
            switch intermediate {
            case UInt8(ascii: "("): charsets[0] = final == UInt8(ascii: "0")
            case UInt8(ascii: ")"): charsets[1] = final == UInt8(ascii: "0")
            case UInt8(ascii: "#") where final == UInt8(ascii: "8"):
                for row in 0..<rows { screen[row].fill(0..<columns, with: TerminalCell(code: 69)) }
            default: break
            }
            return
        }
        switch final {
        case UInt8(ascii: "7"): saveCursor()
        case UInt8(ascii: "8"): restoreCursor()
        case UInt8(ascii: "D"): lineFeed()
        case UInt8(ascii: "E"):
            cursorColumn = 0
            lineFeed()
        case UInt8(ascii: "M"): reverseLineFeed()
        case UInt8(ascii: "H"): tabStops.insert(cursorColumn)
        case UInt8(ascii: "c"): reset()
        default: break
        }
    }

    mutating func csi(_ final: UInt8, parameters: [[Int]], prefix: UInt8?, intermediate: UInt8?) {
        func value(_ index: Int, default fallback: Int = 1) -> Int {
            guard index < parameters.count, let first = parameters[index].first, first > 0 else { return fallback }
            return min(first, 100_000)
        }
        if let intermediate {
            switch (intermediate, final) {
            case (UInt8(ascii: " "), UInt8(ascii: "q")):
                cursorShape = switch value(0, default: 0) { case 3, 4: .underline; case 5, 6: .bar; default: .block }
            case (UInt8(ascii: "!"), UInt8(ascii: "p")): softReset()
            case (UInt8(ascii: "$"), UInt8(ascii: "p")) where prefix == UInt8(ascii: "?"): reportMode(value(0, default: 0))
            default: break
            }
            return
        }
        if let prefix {
            switch (prefix, final) {
            case (UInt8(ascii: "?"), UInt8(ascii: "h")): parameters.forEach { setPrivateMode($0.first ?? 0, true) }
            case (UInt8(ascii: "?"), UInt8(ascii: "l")): parameters.forEach { setPrivateMode($0.first ?? 0, false) }
            case (UInt8(ascii: "?"), UInt8(ascii: "J")): eraseDisplay(value(0, default: 0))
            case (UInt8(ascii: "?"), UInt8(ascii: "K")): eraseLine(value(0, default: 0))
            case (UInt8(ascii: "?"), UInt8(ascii: "n")) where value(0) == 6: reply("\u{1B}[?\(reportedRow);\(cursorColumn + 1)R")
            case (UInt8(ascii: ">"), UInt8(ascii: "c")): reply("\u{1B}[>0;10;1c")
            case (UInt8(ascii: ">"), UInt8(ascii: "q")): reply("\u{1B}P>|Preview++ 1\u{1B}\\")
            default: break
            }
            return
        }
        switch final {
        case UInt8(ascii: "@"): insertBlanks(value(0))
        case UInt8(ascii: "A"): moveCursor(rows: -value(0))
        case UInt8(ascii: "B"), UInt8(ascii: "e"): moveCursor(rows: value(0))
        case UInt8(ascii: "C"), UInt8(ascii: "a"): setColumn(cursorColumn + value(0))
        case UInt8(ascii: "D"): setColumn(cursorColumn - value(0))
        case UInt8(ascii: "E"):
            moveCursor(rows: value(0))
            setColumn(0)
        case UInt8(ascii: "F"):
            moveCursor(rows: -value(0))
            setColumn(0)
        case UInt8(ascii: "G"), UInt8(ascii: "`"): setColumn(value(0) - 1)
        case UInt8(ascii: "H"), UInt8(ascii: "f"): place(row: value(0) - 1, column: value(1) - 1)
        case UInt8(ascii: "I"): tab(forward: value(0))
        case UInt8(ascii: "Z"): tab(forward: -value(0))
        case UInt8(ascii: "J"): eraseDisplay(value(0, default: 0))
        case UInt8(ascii: "K"): eraseLine(value(0, default: 0))
        case UInt8(ascii: "L"):
            guard (scrollTop...scrollBottom).contains(cursorRow) else { return }
            scrollDown(value(0), from: cursorRow)
            cursorColumn = 0
        case UInt8(ascii: "M"):
            guard (scrollTop...scrollBottom).contains(cursorRow) else { return }
            scrollUp(value(0), from: cursorRow, keeping: false)
            cursorColumn = 0
        case UInt8(ascii: "P"): deleteCharacters(value(0))
        case UInt8(ascii: "S"): scrollUp(value(0), from: scrollTop, keeping: true)
        case UInt8(ascii: "T"): scrollDown(value(0), from: scrollTop)
        case UInt8(ascii: "X"): erase(row: cursorRow, cursorColumn..<min(columns, cursorColumn + value(0)))
        case UInt8(ascii: "b"):
            if let lastScalar { for _ in 0..<min(value(0), columns * rows) { print(lastScalar) } }
        case UInt8(ascii: "c"): reply("\u{1B}[?62;22c")
        case UInt8(ascii: "d"): place(row: value(0) - 1, column: cursorColumn)
        case UInt8(ascii: "g"):
            if value(0, default: 0) == 3 { tabStops.removeAll() } else { tabStops.remove(cursorColumn) }
        case UInt8(ascii: "h"), UInt8(ascii: "l"):
            for mode in parameters {
                if mode.first == 4 { modes.insert = final == UInt8(ascii: "h") }
                if mode.first == 20 { modes.newLine = final == UInt8(ascii: "h") }
            }
        case UInt8(ascii: "m"): setStyle(parameters)
        case UInt8(ascii: "n"):
            if value(0) == 5 { reply("\u{1B}[0n") }
            if value(0) == 6 { reply("\u{1B}[\(reportedRow);\(cursorColumn + 1)R") }
        case UInt8(ascii: "r"):
            let top = value(0) - 1, bottom = min(value(1, default: rows), rows) - 1
            guard top < bottom else { return }
            (scrollTop, scrollBottom) = (top, bottom)
            place(row: 0, column: 0)
        case UInt8(ascii: "s"): saveCursor()
        case UInt8(ascii: "u"): restoreCursor()
        case UInt8(ascii: "t") where value(0) == 18: reply("\u{1B}[8;\(rows);\(columns)t")
        default: break
        }
    }

    mutating func osc(_ text: String) {
        let parts = text.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        guard let code = parts.first.flatMap({ Int($0) }) else { return }
        let body = parts.count > 1 ? String(parts[1]) : ""
        switch code {
        case 0, 2: title = String(body.prefix(200)).filter { !$0.isNewline }
        case 7: workingDirectory = URL(string: body).flatMap { $0.isFileURL ? $0.path : nil }
        case 10 where body == "?": reportColor(10, reportedForeground)
        case 11 where body == "?": reportColor(11, reportedBackground)
        default: break
        }
    }

    private mutating func reportColor(_ code: Int, _ color: (r: Int, g: Int, b: Int)) {
        reply(String(format: "\u{1B}]%d;rgb:%02x%02x/%02x%02x/%02x%02x\u{1B}\\", code, color.r, color.r, color.g, color.g, color.b, color.b))
    }

    private mutating func reply(_ text: String) { replies.append(contentsOf: text.utf8) }
    private var reportedRow: Int { cursorRow - (modes.origin ? scrollTop : 0) + 1 }

    // MARK: - Cursor

    private mutating func setColumn(_ column: Int) {
        cursorColumn = min(max(0, column), columns - 1)
        pendingWrap = false
    }

    private mutating func moveCursor(rows delta: Int) {
        // The scroll region stops the cursor only when it starts inside it.
        let top = cursorRow >= scrollTop ? scrollTop : 0
        let bottom = cursorRow <= scrollBottom ? scrollBottom : rows - 1
        cursorRow = min(max(top, cursorRow + delta), bottom)
        pendingWrap = false
    }

    private mutating func place(row: Int, column: Int) {
        cursorRow = modes.origin ? min(scrollTop + max(0, row), scrollBottom) : min(max(0, row), rows - 1)
        setColumn(column)
    }

    private mutating func tab(forward count: Int) {
        var column = cursorColumn
        for _ in 0..<min(abs(count), columns) {
            if count > 0 {
                column = tabStops.filter { $0 > column }.min() ?? columns - 1
            } else {
                column = tabStops.filter { $0 < column }.max() ?? 0
            }
        }
        setColumn(column)
    }

    private mutating func saveCursor() {
        saved = SavedCursor(row: cursorRow, column: cursorColumn, style: style, charsets: charsets, activeCharset: activeCharset, origin: modes.origin)
    }

    private mutating func restoreCursor() {
        cursorRow = min(saved.row, rows - 1)
        setColumn(saved.column)
        (style, charsets, activeCharset, modes.origin) = (saved.style, saved.charsets, saved.activeCharset, saved.origin)
    }

    // MARK: - Scrolling and erasing

    /// Erased space takes the current background, as programs that paint their whole screen expect.
    private var blank: TerminalCell {
        TerminalCell(code: 0, style: TerminalStyle(background: style.background))
    }

    private var blankLine: TerminalLine {
        var line = TerminalLine()
        if style.background != .standard { line.fill(0..<columns, with: blank) }
        return line
    }

    private mutating func lineFeed() {
        if cursorRow == scrollBottom {
            scrollUp(1, from: scrollTop, keeping: true)
        } else if cursorRow < rows - 1 {
            cursorRow += 1
        }
    }

    private mutating func reverseLineFeed() {
        if cursorRow == scrollTop { scrollDown(1, from: scrollTop) } else if cursorRow > 0 { cursorRow -= 1 }
        pendingWrap = false
    }

    private mutating func scrollUp(_ count: Int, from top: Int, keeping: Bool) {
        let count = min(count, scrollBottom - top + 1)
        guard count > 0 else { return }
        if keeping, top == 0, !isAlternate {
            scrollback.append(contentsOf: screen[0..<count])
            trimScrollback()
        }
        screen.removeSubrange(top..<(top + count))
        screen.insert(contentsOf: repeatElement(blankLine, count: count), at: scrollBottom - count + 1)
    }

    private mutating func trimScrollback() {
        // In batches: removing from the front of an array moves everything behind it.
        guard scrollback.count > Self.scrollbackLimit + 512 else { return }
        let extra = scrollback.count - Self.scrollbackLimit
        scrollback.removeFirst(extra)
        droppedLines += extra
    }

    private mutating func scrollDown(_ count: Int, from top: Int) {
        let count = min(count, scrollBottom - top + 1)
        guard count > 0 else { return }
        screen.removeSubrange((scrollBottom - count + 1)...scrollBottom)
        screen.insert(contentsOf: repeatElement(blankLine, count: count), at: top)
    }

    private mutating func erase(row: Int, _ range: Range<Int>) {
        guard !range.isEmpty else { return }
        if row == cursorRow {
            clearWidePartner(at: range.lowerBound)
            clearWidePartner(at: range.upperBound - 1)
        }
        screen[row].fill(range, with: blank)
        if range.upperBound == columns { screen[row].wraps = false }
        pendingWrap = false
    }

    private mutating func eraseLine(_ mode: Int) {
        switch mode {
        case 0: erase(row: cursorRow, cursorColumn..<columns)
        case 1: erase(row: cursorRow, 0..<(cursorColumn + 1))
        case 2: erase(row: cursorRow, 0..<columns)
        default: break
        }
    }

    private mutating func eraseDisplay(_ mode: Int) {
        switch mode {
        case 0:
            eraseLine(0)
            for row in (cursorRow + 1)..<max(rows, cursorRow + 1) { screen[row] = blankLine }
        case 1:
            eraseLine(1)
            for row in 0..<cursorRow { screen[row] = blankLine }
        case 2: for row in 0..<rows { screen[row] = blankLine }
        case 3:
            droppedLines += scrollback.count
            scrollback.removeAll()
        default: break
        }
    }

    private mutating func insertBlanks(_ count: Int) {
        let count = min(count, columns - cursorColumn)
        guard count > 0, cursorColumn < screen[cursorRow].cells.count else { return }
        screen[cursorRow].cells.insert(contentsOf: repeatElement(blank, count: count), at: cursorColumn)
        if screen[cursorRow].cells.count > columns { screen[cursorRow].cells.removeLast(screen[cursorRow].cells.count - columns) }
        pendingWrap = false
    }

    private mutating func deleteCharacters(_ count: Int) {
        let length = screen[cursorRow].cells.count
        pendingWrap = false
        guard cursorColumn < length else { return }
        let count = min(count, columns - cursorColumn)
        screen[cursorRow].cells.removeSubrange(cursorColumn..<min(length, cursorColumn + count))
        if style.background != .standard { screen[cursorRow].fill((columns - count)..<columns, with: blank) }
    }

    /// Clears the screen and its history but keeps the line being typed, like ⌘K in Terminal.
    mutating func clearAll() {
        guard !isAlternate else { return }
        let line = screen[cursorRow]
        droppedLines += scrollback.count + cursorRow
        scrollback.removeAll()
        screen = Array(repeating: TerminalLine(), count: rows)
        screen[0] = line
        cursorRow = 0
    }

    // MARK: - Modes

    private mutating func setPrivateMode(_ mode: Int, _ on: Bool) {
        switch mode {
        case 1: modes.applicationCursor = on
        case 6:
            modes.origin = on
            place(row: 0, column: 0)
        case 7: modes.wrap = on
        case 25: cursorVisible = on
        case 47, 1047: setAlternate(on, savingCursor: false)
        case 1048: if on { saveCursor() } else { restoreCursor() }
        case 1049: setAlternate(on, savingCursor: true)
        case 1000: modes.mouse = on ? .click : .off
        case 1002: modes.mouse = on ? .drag : .off
        case 1003: modes.mouse = on ? .move : .off
        case 1004: modes.focusReports = on
        case 1006: modes.sgrMouse = on
        case 1007: modes.alternateScroll = on
        case 2004: modes.bracketedPaste = on
        case 2026: isSynchronizing = on
        default: break
        }
    }

    private mutating func reportMode(_ mode: Int) {
        let state: Bool? = switch mode {
        case 1: modes.applicationCursor
        case 7: modes.wrap
        case 25: cursorVisible
        case 1004: modes.focusReports
        case 1006: modes.sgrMouse
        case 1049: isAlternate
        case 2004: modes.bracketedPaste
        case 2026: isSynchronizing
        default: nil
        }
        reply("\u{1B}[?\(mode);\(state.map { $0 ? 1 : 2 } ?? 0)$y")
    }

    /// The second screen that editors and pagers draw on, which leaves the shell's output untouched.
    private mutating func setAlternate(_ on: Bool, savingCursor: Bool) {
        guard on != isAlternate else { return }
        if on {
            if savingCursor { saveCursor() }
            savedMain = saved
            mainScreen = screen
            screen = Array(repeating: TerminalLine(), count: rows)
        } else {
            screen = mainScreen
            mainScreen = []
            saved = savedMain
            if savingCursor { restoreCursor() }
        }
        isAlternate = on
        (scrollTop, scrollBottom) = (0, rows - 1)
        cursorRow = min(cursorRow, rows - 1)
        pendingWrap = false
    }

    private mutating func softReset() {
        modes = Modes()
        style = TerminalStyle()
        charsets = [false, false]
        activeCharset = 0
        cursorVisible = true
        cursorShape = .block
        (scrollTop, scrollBottom) = (0, rows - 1)
        saved = SavedCursor()
        isSynchronizing = false
    }

    private mutating func reset() {
        if isAlternate { setAlternate(false, savingCursor: false) }
        softReset()
        eraseDisplay(2)
        place(row: 0, column: 0)
        tabStops = Set(stride(from: 8, to: 1000, by: 8))
    }

    // MARK: - Colours and styles

    private mutating func setStyle(_ parameters: [[Int]]) {
        var index = 0
        func take(after start: Int) -> (TerminalColor?, Int) {
            // `38;5;n` and `38;2;r;g;b`, with either separator.
            let own = parameters[start]
            if own.count > 1 {
                if own[1] == 5, own.count > 2 { return (.palette(own[2]), start) }
                if own[1] == 2, own.count >= 5 {
                    let rgb = own.suffix(3)
                    return (.rgb(rgb[rgb.startIndex], rgb[rgb.startIndex + 1], rgb[rgb.startIndex + 2]), start)
                }
                return (nil, start)
            }
            func at(_ offset: Int) -> Int { start + offset < parameters.count ? parameters[start + offset].first ?? 0 : 0 }
            if at(1) == 5 { return (.palette(at(2)), start + 2) }
            if at(1) == 2 { return (.rgb(at(2), at(3), at(4)), start + 4) }
            return (nil, start)
        }
        if parameters.isEmpty { style = TerminalStyle() }
        while index < parameters.count {
            let code = parameters[index].first ?? 0
            switch code {
            case 0: style = TerminalStyle()
            case 1: style.flags.insert(.bold)
            case 2: style.flags.insert(.faint)
            case 3: style.flags.insert(.italic)
            case 4:
                if parameters[index].count > 1, parameters[index][1] == 0 { style.flags.remove(.underline) } else { style.flags.insert(.underline) }
            case 7: style.flags.insert(.inverse)
            case 8: style.flags.insert(.hidden)
            case 9: style.flags.insert(.strike)
            case 21: style.flags.insert(.underline)
            case 22: style.flags.subtract([.bold, .faint])
            case 23: style.flags.remove(.italic)
            case 24: style.flags.remove(.underline)
            case 27: style.flags.remove(.inverse)
            case 28: style.flags.remove(.hidden)
            case 29: style.flags.remove(.strike)
            case 30...37: style.foreground = .palette(code - 30)
            case 38, 48:
                let (color, last) = take(after: index)
                if let color { if code == 38 { style.foreground = color } else { style.background = color } }
                index = last
            case 39: style.foreground = .standard
            case 40...47: style.background = .palette(code - 40)
            case 49: style.background = .standard
            case 58: index = take(after: index).1
            case 90...97: style.foreground = .palette(code - 90 + 8)
            case 100...107: style.background = .palette(code - 100 + 8)
            default: break
            }
            index += 1
        }
    }

    // MARK: - Resizing

    mutating func resize(columns newColumns: Int, rows newRows: Int) {
        let newColumns = max(2, newColumns), newRows = max(1, newRows)
        guard newColumns != columns || newRows != rows else { return }
        if isAlternate {
            // The program redraws its own screen. Only the shell's output underneath needs to flow again.
            let alternate = screen, row = cursorRow, column = cursorColumn
            screen = mainScreen
            cursorRow = min(savedMain.row, rows - 1)
            cursorColumn = min(savedMain.column, columns - 1)
            reflow(columns: newColumns, rows: newRows)
            savedMain.row = cursorRow
            savedMain.column = cursorColumn
            mainScreen = screen
            screen = alternate.prefix(newRows).map { line in
                var line = line
                if line.cells.count > newColumns { line.cells.removeLast(line.cells.count - newColumns) }
                return line
            }
            screen += repeatElement(TerminalLine(), count: newRows - screen.count)
            cursorRow = min(row, newRows - 1)
            cursorColumn = min(column, newColumns - 1)
        } else {
            reflow(columns: newColumns, rows: newRows)
        }
        (columns, rows) = (newColumns, newRows)
        (scrollTop, scrollBottom) = (0, rows - 1)
        pendingWrap = false
    }

    private mutating func reflow(columns newColumns: Int, rows newRows: Int) {
        var used = cursorRow + 1
        for row in stride(from: rows - 1, to: cursorRow, by: -1) where screen[row].contentLength > 0 {
            used = row + 1
            break
        }
        let old = scrollback + screen.prefix(used)
        let cursorLine = scrollback.count + cursorRow
        var cursor = (line: 0, column: cursorColumn)
        var lines: [TerminalLine] = []
        if newColumns == columns {
            lines = old
            cursor.line = cursorLine
        } else {
            lines.reserveCapacity(old.count)
            var index = 0
            while index < old.count {
                var cells: [TerminalCell] = []
                var cursorOffset: Int?
                while true {
                    var line = old[index]
                    let hasGap = line.wraps && line.cells.count == columns && line.cells.last == .gap
                    if hasGap { line.cells.removeLast() }
                    if index == cursorLine { cursorOffset = cells.count + cursorColumn }
                    let continues = line.wraps && index + 1 < old.count
                    cells += continues ? line.cells + repeatElement(TerminalCell(), count: hasGap ? 0 : max(0, columns - line.cells.count)) : Array(line.cells.prefix(line.contentLength))
                    index += 1
                    if !continues { break }
                }
                var start = 0
                repeat {
                    var end = min(start + newColumns, cells.count)
                    // Never split a wide character.
                    let hasGap = end < cells.count && cells[end].width == 0 && end - start > 1
                    if hasGap { end -= 1 }
                    let isLast = end >= cells.count
                    if let offset = cursorOffset, offset >= start, offset < end || isLast {
                        cursor = (lines.count, min(offset - start, newColumns - 1))
                    }
                    lines.append(TerminalLine(cells: cells[start..<end] + (hasGap ? [.gap] : []), wraps: !isLast))
                    start = end
                } while start < cells.count
            }
        }
        // The cursor stays on the screen even when there is text below it.
        let top = max(0, min(lines.count - newRows, cursor.line))
        let visible = lines[top..<min(lines.count, top + newRows)]
        scrollback = Array(lines[..<top])
        screen = Array(visible) + repeatElement(TerminalLine(), count: newRows - visible.count)
        cursorRow = cursor.line - top
        cursorColumn = min(cursor.column, newColumns - 1)
        trimScrollback()
    }

    private static let lineDrawing: [UInt32: Unicode.Scalar] = {
        let from = "`afgjklmnopqrstuvwxyz{|}~"
        let to = "◆▒°±┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·"
        return Dictionary(uniqueKeysWithValues: zip(from.unicodeScalars.map(\.value), to.unicodeScalars))
    }()
}
