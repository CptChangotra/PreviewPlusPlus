import AppKit
import PreviewCore
import SwiftUI

/// Draws a terminal's grid and turns keys, clicks and scrolling into what its program expects.
///
/// `NSTextView` lays text out by paragraph and cannot hold a grid that programs repaint cell by cell.
public final class TerminalView: NSView {
    private static let fontSizeKey = "terminal.fontSize"
    private static let inset = NSEdgeInsets(top: 4, left: 12, bottom: 8, right: 4)

    public private(set) var session: TerminalSession
    /// A file name in the output was ⌘-clicked.
    public var onOpenFile: ((URL) -> Void)?
    public var onFocus: (() -> Void)?
    public var onCloseRequest: (() -> Void)?
    /// Choices the owner adds to the right-click menu, such as where the terminal is docked.
    public var menuChoices: (() -> [MenuChoice])?

    public struct MenuChoice {
        let title: String
        let symbol: String
        let isOn: Bool
        let action: () -> Void

        public init(title: String, symbol: String, isOn: Bool, action: @escaping () -> Void) {
            self.title = title
            self.symbol = symbol
            self.isOn = isOn
            self.action = action
        }
    }

    private var fontSize: CGFloat
    private var fonts: [NSFont] = []
    private(set) var cell = CGSize(width: 8, height: 16)
    private var baseline: CGFloat = 12
    private let scroller = ThinScroller(frame: NSRect(x: 0, y: 0, width: ThinScroller.width, height: 60))
    private var resizeTask: Task<Void, Never>?
    private var hasSized = false
    private var selection: (start: TerminalPosition, end: TerminalPosition)?
    private var dragAnchor: (start: TerminalPosition, end: TerminalPosition)?
    private var dragUnit = 1
    private var autoscroll: Timer?
    private var wheelRemainder: CGFloat = 0
    private var markedText = NSMutableAttributedString()
    private var reportedFocus = false
    /// Lines above the newest output. 0 follows it.
    private var scrollOffset: Int {
        get { session.scrollOffset }
        set { session.scrollOffset = newValue }
    }

    public init(session: TerminalSession) {
        self.session = session
        let stored = UserDefaults.standard.double(forKey: Self.fontSizeKey)
        fontSize = stored >= 8 ? min(stored, 32) : 12
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        scroller.scrollerStyle = .legacy
        scroller.target = self
        scroller.action = #selector(scrollerMoved)
        addSubview(scroller)
        registerForDraggedTypes([.fileURL, .string])
        setAccessibilityRole(.textArea)
        setAccessibilityLabel("Terminal")
        loadFonts()
        attach()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit { autoscroll?.invalidate() }

    public func show(_ next: TerminalSession) {
        guard next !== session else { return }
        session.onUpdate = nil
        session = next
        selection = nil
        markedText = NSMutableAttributedString()
        attach()
        applySize()
    }

    private func attach() {
        session.onUpdate = { [weak self] in self?.contentChanged() }
        reportColors()
        contentChanged()
    }

    private func contentChanged() {
        if let selection, selection.start.line < session.read({ $0.firstLine }) { self.selection = nil }
        updateScroller()
        needsDisplay = true
    }

    // MARK: - Size

    private func loadFonts() {
        let regular = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let bold = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        let manager = NSFontManager.shared
        fonts = [regular, bold, manager.convert(regular, toHaveTrait: .italicFontMask), manager.convert(bold, toHaveTrait: .italicFontMask)]
        let scale = window?.backingScaleFactor ?? 2
        let advance = ("M" as NSString).size(withAttributes: [.font: regular]).width
        cell.width = max(1, (max(advance, 1) * scale).rounded() / scale)
        cell.height = ceil(regular.ascender - regular.descender + regular.leading) + 2
        baseline = ceil(regular.ascender) + 1
        needsDisplay = true
    }

    private var gridSize: (columns: Int, rows: Int) {
        let width = bounds.width - Self.inset.left - Self.inset.right - ThinScroller.width
        let height = bounds.height - Self.inset.top - Self.inset.bottom
        return (max(2, Int(width / cell.width)), max(1, Int(height / cell.height)))
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        scroller.frame = NSRect(x: newSize.width - ThinScroller.width, y: 0, width: ThinScroller.width, height: newSize.height)
        // Nothing to lay out for while the panel slides in or out.
        guard newSize.width > 80, newSize.height > 40 else { return }
        guard hasSized else {
            hasSized = true
            applySize()
            return
        }
        // A program repaints its whole screen at every new size, so wait until the drag pauses.
        resizeTask?.cancel()
        resizeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            if !Task.isCancelled { self?.applySize() }
        }
    }

    private func applySize() {
        guard bounds.width > 80, bounds.height > 40 else { return }
        let size = gridSize
        session.resize(columns: size.columns, rows: size.rows)
        selection = nil
        contentChanged()
    }

    private func setFontSize(_ size: CGFloat) {
        fontSize = min(max(size, 8), 32)
        UserDefaults.standard.set(fontSize, forKey: Self.fontSizeKey)
        loadFonts()
        applySize()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        loadFonts()
        applySize()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        reportColors()
        needsDisplay = true
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    private func reportColors() {
        session.reportColors(
            foreground: TerminalTheme.foreground(isDark: isDark).components8,
            background: TerminalTheme.background(isDark: isDark).components8
        )
    }

    // MARK: - Scrolling

    private func updateScroller() {
        let (rows, history) = session.read { ($0.rows, $0.isAlternate ? 0 : $0.scrollback.count) }
        scrollOffset = min(max(0, scrollOffset), history)
        scroller.isHidden = history == 0
        guard history > 0 else { return }
        scroller.knobProportion = CGFloat(rows) / CGFloat(rows + history)
        scroller.doubleValue = Double(history - scrollOffset) / Double(history)
        scroller.isEnabled = true
    }

    private func scroll(lines: Int) {
        guard lines != 0 else { return }
        scrollOffset += lines
        updateScroller()
        needsDisplay = true
    }

    @objc private func scrollerMoved() {
        let (rows, history) = session.read { ($0.rows, $0.scrollback.count) }
        switch scroller.hitPart {
        case .decrementPage: scroll(lines: rows - 1)
        case .incrementPage: scroll(lines: 1 - rows)
        default:
            scrollOffset = history - Int((scroller.doubleValue * Double(history)).rounded())
            needsDisplay = true
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / cell.height : event.scrollingDeltaY * 3
        if event.phase == .began { wheelRemainder = 0 }
        wheelRemainder += delta
        let lines = Int(wheelRemainder.rounded(.towardZero))
        guard lines != 0 else { return }
        wheelRemainder -= CGFloat(lines)
        let (modes, alternate) = session.read { ($0.modes, $0.isAlternate) }
        if modes.mouse != .off, !event.modifierFlags.contains(.shift) {
            let at = gridPoint(event)
            for _ in 0..<min(abs(lines), 20) {
                session.send(TerminalKeys.mouse(button: lines > 0 ? 64 : 65, action: .press, column: at.column, row: at.row, modifiers: event.modifierFlags, sgr: modes.sgrMouse))
            }
        } else if alternate, modes.alternateScroll {
            // Pagers and editors have no scrollback here, so the wheel moves them as the arrow keys do.
            let key = TerminalKeys.bytes(keyCode: lines > 0 ? 126 : 125, characters: nil, modifiers: [], modes: modes) ?? []
            for _ in 0..<min(abs(lines), 20) { session.send(key) }
        } else {
            scroll(lines: lines)
        }
    }

    // MARK: - Drawing

    public override var isFlipped: Bool { true }
    public override var isOpaque: Bool { false }

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let isDark = isDark
        let foreground = TerminalTheme.foreground(isDark: isDark), background = TerminalTheme.background(isDark: isDark)
        let selectionColor = NSColor.selectedTextBackgroundColor.withAlphaComponent(0.55)
        struct Frame {
            var rows: [TerminalLine], first: Int, columns: Int
            var cursor: (row: Int, column: Int)?, shape: TerminalEmulator.CursorShape, clusters: [String]
        }
        let frame = session.read { emulator in
            let first = emulator.screenStart - scrollOffset
            let row = emulator.cursorRow + scrollOffset
            return Frame(
                rows: (0..<emulator.rows).map { emulator.line(first + $0) }, first: first, columns: emulator.columns,
                cursor: emulator.cursorVisible && row < emulator.rows ? (row, emulator.cursorColumn) : nil,
                shape: emulator.cursorShape, clusters: emulator.clusters
            )
        }
        func colors(_ style: TerminalStyle) -> (foreground: NSColor, background: NSColor?) {
            var text = style.foreground
            // Bold text in a named colour is drawn in its bright version, as terminals always have.
            if style.flags.contains(.bold), let index = text.paletteIndex, index < 8 { text = .palette(index + 8) }
            var front = TerminalTheme.color(text, isDark: isDark, fallback: foreground)
            var back = style.background == .standard ? nil : TerminalTheme.color(style.background, isDark: isDark, fallback: background)
            if style.flags.contains(.inverse) { (front, back) = (back ?? background, front) }
            if style.flags.contains(.faint) { front = front.withAlphaComponent(0.6) }
            return (front, back)
        }
        func x(_ column: Int) -> CGFloat { Self.inset.left + CGFloat(column) * cell.width }

        for (row, line) in frame.rows.enumerated() {
            let y = Self.inset.top + CGFloat(row) * cell.height
            let rowRect = NSRect(x: 0, y: y, width: bounds.width, height: cell.height)
            guard rowRect.intersects(dirtyRect) else { continue }
            let count = min(line.cells.count, frame.columns)
            var column = 0
            while column < count {
                let style = line.cells[column].style
                var end = column + 1
                while end < count, line.cells[end].style == style { end += 1 }
                let back = colors(style).background
                let rect = NSRect(x: x(column), y: y, width: CGFloat(end - column) * cell.width, height: cell.height)
                if let back {
                    back.setFill()
                    rect.fill()
                }
                column = end
            }
            if let range = selectedColumns(onLine: frame.first + row, columns: frame.columns) {
                selectionColor.setFill()
                NSRect(x: x(range.lowerBound), y: y, width: CGFloat(range.count) * cell.width, height: cell.height).fill(using: .sourceOver)
            }
            column = 0
            while column < count {
                let style = line.cells[column].style
                var end = column + 1
                while end < count, line.cells[end].style == style { end += 1 }
                if !style.flags.contains(.hidden) {
                    let front = colors(style).foreground
                    drawText(line.cells[column..<end], at: x(column), y: y, style: style, color: front, clusters: frame.clusters, in: context)
                    if !style.flags.isDisjoint(with: [.underline, .strike]) {
                        front.setFill()
                        let width = CGFloat(end - column) * cell.width
                        if style.flags.contains(.underline) { NSRect(x: x(column), y: y + baseline + 2, width: width, height: 1).fill() }
                        if style.flags.contains(.strike) { NSRect(x: x(column), y: y + baseline - fontSize * 0.28, width: width, height: 1).fill() }
                    }
                }
                column = end
            }
        }

        if markedText.length > 0, let cursor = frame.cursor {
            drawMarkedText(atColumn: cursor.column, row: cursor.row, foreground: foreground, background: background)
        } else if let cursor = frame.cursor {
            let line = frame.rows[cursor.row]
            let target = line[cursor.column]
            var rect = NSRect(
                x: x(cursor.column), y: Self.inset.top + CGFloat(cursor.row) * cell.height,
                width: cell.width * CGFloat(max(1, target.width)), height: cell.height
            )
            let focused = window?.firstResponder === self && window?.isKeyWindow == true && session.isRunning
            foreground.setFill()
            foreground.setStroke()
            if !focused {
                let outline = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
                outline.lineWidth = 1
                foreground.withAlphaComponent(0.55).setStroke()
                outline.stroke()
            } else {
                switch frame.shape {
                case .block:
                    rect.fill()
                    if !target.isBlank {
                        drawText([target], at: rect.minX, y: rect.minY, style: target.style, color: background, clusters: frame.clusters, in: context)
                    }
                case .bar: NSRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height).fill()
                case .underline:
                    rect.origin.y = rect.maxY - 2
                    rect.size.height = 2
                    rect.fill()
                }
            }
        }
    }

    private func drawText(
        _ cells: ArraySlice<TerminalCell>, at x: CGFloat, y: CGFloat, style: TerminalStyle, color: NSColor, clusters: [String], in context: CGContext
    ) {
        let font = fonts[(style.flags.contains(.bold) ? 1 : 0) + (style.flags.contains(.italic) ? 2 : 0)]
        var characters: [UniChar] = []
        var positions: [CGPoint] = []
        var others: [(text: String, x: CGFloat)] = []
        color.setFill()
        for (offset, item) in cells.enumerated() where !item.isBlank && item.width > 0 {
            let left = x + CGFloat(offset) * cell.width
            if item.code & TerminalCell.clusterBit != 0 {
                let index = Int(item.code & ~TerminalCell.clusterBit)
                if index < clusters.count { others.append((clusters[index], left)) }
            } else if (0x2500...0x259F).contains(item.code), drawBox(item.code, in: NSRect(x: left, y: y, width: cell.width, height: cell.height), color: color) {
                continue
            } else if (0xE0B0...0xE0B6).contains(item.code), drawSeparator(item.code, in: NSRect(x: left, y: y, width: cell.width, height: cell.height), color: color) {
                continue
            } else if item.code < 0x10000, item.width == 1 {
                characters.append(UniChar(item.code))
                positions.append(CGPoint(x: left, y: -(y + baseline)))
            } else if let scalar = Unicode.Scalar(item.code) {
                others.append((String(Character(scalar)), left))
            }
        }
        if !characters.isEmpty {
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            if !CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count) {
                for index in glyphs.indices.reversed() where glyphs[index] == 0 {
                    if let scalar = Unicode.Scalar(characters[index]) { others.append((String(Character(scalar)), positions[index].x)) }
                    glyphs.remove(at: index)
                    positions.remove(at: index)
                }
            }
            context.saveGState()
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.setFillColor(color.cgColor)
            CTFontDrawGlyphs(font, glyphs, positions, glyphs.count, context)
            context.restoreGState()
        }
        // Emoji, East Asian text and symbols the font lacks: let the system choose the font.
        for item in others {
            // Prompt icons live in the private area, which the system never substitutes fonts for.
            let isIcon = item.text.unicodeScalars.first?.properties.generalCategory == .privateUse
            let lineFont = isIcon ? Self.iconFont.map { NSFont(descriptor: $0, size: fontSize) ?? font } ?? font : font
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: item.text, attributes: [.font: lineFont, .foregroundColor: color]))
            context.saveGState()
            context.textMatrix = .identity
            context.translateBy(x: item.x, y: y + baseline)
            context.scaleBy(x: 1, y: -1)
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    /// An installed Nerd Font, for the icons shell prompts use.
    private static let iconFont: NSFontDescriptor? = {
        let families = NSFontManager.shared.availableFontFamilies.filter { $0.contains("Nerd Font") || $0.hasSuffix(" NF") || $0.hasSuffix(" NFM") }
        let best = families.first { $0.hasPrefix("Symbols") } ?? families.first { $0.hasSuffix("Mono") || $0.hasSuffix("NFM") } ?? families.first
        return best.map { NSFontDescriptor(fontAttributes: [.family: $0]) }
    }()

    /// The arrows and half circles between the parts of a prompt, drawn to fill their cell exactly.
    private func drawSeparator(_ code: UInt32, in rect: NSRect, color: NSColor) -> Bool {
        let path = NSBezierPath()
        let pointsRight = code == 0xE0B0 || code == 0xE0B4
        let base = pointsRight ? rect.minX : rect.maxX, tip = pointsRight ? rect.maxX : rect.minX
        path.move(to: NSPoint(x: base, y: rect.minY))
        switch code {
        case 0xE0B0, 0xE0B2: path.line(to: NSPoint(x: tip, y: rect.midY))
        case 0xE0B4, 0xE0B6:
            // Two quarter ellipses.
            let k: CGFloat = 0.5523, width = tip - base, half = rect.height / 2
            path.curve(to: NSPoint(x: tip, y: rect.midY), controlPoint1: NSPoint(x: base + width * k, y: rect.minY), controlPoint2: NSPoint(x: tip, y: rect.midY - half * k))
            path.curve(to: NSPoint(x: base, y: rect.maxY), controlPoint1: NSPoint(x: tip, y: rect.midY + half * k), controlPoint2: NSPoint(x: base + width * k, y: rect.maxY))
        default: return false
        }
        path.line(to: NSPoint(x: base, y: rect.maxY))
        path.close()
        color.setFill()
        path.fill()
        return true
    }

    /// Frames and bars are drawn as shapes so they meet from cell to cell, which glyphs do not at every size.
    private func drawBox(_ code: UInt32, in rect: NSRect, color: NSColor) -> Bool {
        if code >= 0x2580 {
            func part(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
                NSRect(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y, width: rect.width * width, height: rect.height * height).fill(using: .sourceOver)
            }
            switch code {
            case 0x2580: part(0, 0, 1, 0.5)
            case 0x2581...0x2588:
                let height = CGFloat(code - 0x2580) / 8
                part(0, 1 - height, 1, height)
            case 0x2589...0x258F: part(0, 0, CGFloat(0x2590 - code) / 8, 1)
            case 0x2590: part(0.5, 0, 0.5, 1)
            case 0x2594: part(0, 0, 1, 0.125)
            case 0x2595: part(0.875, 0, 0.125, 1)
            case 0x2596...0x259F:
                // Upper left, upper right, lower left, lower right.
                let quadrants: [UInt8] = [0b0010, 0b0001, 0b1000, 0b1011, 0b1001, 0b1110, 0b1101, 0b0100, 0b0110, 0b0111]
                let bits = quadrants[Int(code - 0x2596)]
                if bits & 8 != 0 { part(0, 0, 0.5, 0.5) }
                if bits & 4 != 0 { part(0.5, 0, 0.5, 0.5) }
                if bits & 2 != 0 { part(0, 0.5, 0.5, 0.5) }
                if bits & 1 != 0 { part(0.5, 0.5, 0.5, 0.5) }
            default: return false
            }
            return true
        }
        // Arms reaching left, right, up and down from the centre.
        let arms: (left: Bool, right: Bool, up: Bool, down: Bool)
        var thickness: CGFloat = 1
        switch code {
        case 0x2500: arms = (true, true, false, false)
        case 0x2501: (arms, thickness) = ((true, true, false, false), 2)
        case 0x2502: arms = (false, false, true, true)
        case 0x2503: (arms, thickness) = ((false, false, true, true), 2)
        case 0x250C: arms = (false, true, false, true)
        case 0x2510: arms = (true, false, false, true)
        case 0x2514: arms = (false, true, true, false)
        case 0x2518: arms = (true, false, true, false)
        case 0x251C: arms = (false, true, true, true)
        case 0x2524: arms = (true, false, true, true)
        case 0x252C: arms = (true, true, false, true)
        case 0x2534: arms = (true, true, true, false)
        case 0x253C: arms = (true, true, true, true)
        case 0x256D...0x2570:
            drawRoundedCorner(code, in: rect, color: color)
            return true
        default: return false
        }
        let centerX = (rect.midX - thickness / 2).rounded(.down), centerY = (rect.midY - thickness / 2).rounded(.down)
        if arms.left || arms.right {
            let left = arms.left ? rect.minX : centerX, right = arms.right ? rect.maxX : centerX + thickness
            NSRect(x: left, y: centerY, width: right - left, height: thickness).fill(using: .sourceOver)
        }
        if arms.up, arms.down {
            NSRect(x: centerX, y: rect.minY, width: thickness, height: rect.height).fill(using: .sourceOver)
        } else if arms.up {
            NSRect(x: centerX, y: rect.minY, width: thickness, height: centerY - rect.minY).fill(using: .sourceOver)
        } else if arms.down {
            NSRect(x: centerX, y: centerY + thickness, width: thickness, height: rect.maxY - centerY - thickness).fill(using: .sourceOver)
        }
        return true
    }

    private func drawRoundedCorner(_ code: UInt32, in rect: NSRect, color: NSColor) {
        let x = (rect.midX - 0.5).rounded(.down) + 0.5, y = (rect.midY - 0.5).rounded(.down) + 0.5
        let goesRight = code == 0x256D || code == 0x2570, goesDown = code == 0x256D || code == 0x256E
        let radius = rect.maxX - x
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: goesDown ? rect.maxY : rect.minY))
        path.line(to: NSPoint(x: x, y: goesDown ? y + radius : y - radius))
        path.curve(
            to: NSPoint(x: goesRight ? rect.maxX : rect.minX, y: y),
            controlPoint1: NSPoint(x: x, y: y + (goesDown ? radius * 0.45 : -radius * 0.45)),
            controlPoint2: NSPoint(x: x + (goesRight ? radius * 0.45 : -radius * 0.45), y: y)
        )
        path.lineWidth = 1
        color.setStroke()
        path.stroke()
    }

    // MARK: - Selection

    private func selectedColumns(onLine line: Int, columns: Int) -> Range<Int>? {
        guard let selection, line >= selection.start.line, line <= selection.end.line else { return nil }
        let from = line == selection.start.line ? selection.start.column : 0
        let to = line == selection.end.line ? selection.end.column : columns
        return from < to ? from..<to : nil
    }

    public var selectedText: String? {
        guard let selection else { return nil }
        let text = session.read { $0.text(from: selection.start, to: selection.end) }
        return text.isEmpty ? nil : text
    }

    private func gridPoint(_ event: NSEvent) -> (column: Int, row: Int) {
        let point = convert(event.locationInWindow, from: nil)
        let (columns, rows) = session.read { ($0.columns, $0.rows) }
        return (
            min(max(0, Int((point.x - Self.inset.left) / cell.width)), columns - 1),
            min(max(0, Int((point.y - Self.inset.top) / cell.height)), rows - 1)
        )
    }

    /// The boundary between two cells nearest to the pointer.
    private func position(_ event: NSEvent, rounding: Bool) -> TerminalPosition {
        position(convert(event.locationInWindow, from: nil), rounding: rounding)
    }

    private func position(_ point: NSPoint, rounding: Bool) -> TerminalPosition {
        let (columns, rows, start) = session.read { ($0.columns, $0.rows, $0.screenStart) }
        let raw = (point.x - Self.inset.left) / cell.width
        let row = min(max(0, Int(((point.y - Self.inset.top) / cell.height).rounded(.down))), rows - 1)
        return TerminalPosition(line: start - scrollOffset + row, column: min(max(0, Int((rounding ? raw.rounded() : raw.rounded(.down)))), columns))
    }

    private func unit(around position: TerminalPosition) -> (start: TerminalPosition, end: TerminalPosition) {
        if dragUnit == 1 { return (position, position) }
        let (columns, line, texts) = session.read { emulator -> (Int, TerminalLine, [String]) in
            let line = emulator.line(position.line)
            return (emulator.columns, line, (0..<emulator.columns).map { emulator.text(of: line[$0]) })
        }
        if dragUnit == 3 {
            return (TerminalPosition(line: position.line, column: 0), TerminalPosition(line: position.line, column: columns))
        }
        func isWord(_ column: Int) -> Bool {
            let text = texts[column]
            return line[column].width == 0 || text.first.map { $0.isLetter || $0.isNumber || "_-./~@+%#:".contains($0) } == true
        }
        let at = min(position.column, columns - 1)
        guard isWord(at) else { return (TerminalPosition(line: position.line, column: at), TerminalPosition(line: position.line, column: at + 1)) }
        var from = at, to = at + 1
        while from > 0, isWord(from - 1) { from -= 1 }
        while to < columns, isWord(to) { to += 1 }
        return (TerminalPosition(line: position.line, column: from), TerminalPosition(line: position.line, column: to))
    }

    private func reportsMouse(_ event: NSEvent) -> TerminalEmulator.Modes? {
        let modes = session.modes
        // ⇧ or ⌥ selects text even in a program that takes the mouse.
        return modes.mouse == .off || !event.modifierFlags.isDisjoint(with: [.shift, .option, .command]) ? nil : modes
    }

    private func sendMouse(_ event: NSEvent, button: Int, action: TerminalKeys.MouseAction, sgr: Bool) {
        let at = gridPoint(event)
        session.send(TerminalKeys.mouse(button: button, action: action, column: at.column, row: at.row, modifiers: event.modifierFlags, sgr: sgr))
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.modifierFlags.contains(.command) {
            openLink(at: position(event, rounding: false))
            return
        }
        if let modes = reportsMouse(event) {
            selection = nil
            needsDisplay = true
            sendMouse(event, button: 0, action: .press, sgr: modes.sgrMouse)
            return
        }
        dragUnit = min(event.clickCount, 3)
        let at = position(event, rounding: dragUnit == 1)
        if event.modifierFlags.contains(.shift), let selection {
            dragAnchor = at < selection.start ? (selection.end, selection.end) : (selection.start, selection.start)
            extendSelection(to: at)
        } else {
            let range = unit(around: at)
            dragAnchor = range
            selection = range.start < range.end ? range : nil
        }
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        if dragAnchor == nil {
            if let modes = reportsMouse(event), modes.mouse != .click { sendMouse(event, button: 0, action: .move, sgr: modes.sgrMouse) }
            return
        }
        extendSelection(to: position(event, rounding: dragUnit == 1))
        let point = convert(event.locationInWindow, from: nil)
        autoscroll?.invalidate()
        autoscroll = nil
        guard point.y < 0 || point.y > bounds.height else { return }
        let up = point.y < 0
        autoscroll = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scroll(lines: up ? 1 : -1)
                self.extendSelection(to: self.position(point, rounding: self.dragUnit == 1))
            }
        }
    }

    private func extendSelection(to position: TerminalPosition) {
        guard let dragAnchor else { return }
        let range = unit(around: position)
        let start = min(dragAnchor.start, range.start), end = max(dragAnchor.end, range.end)
        selection = start < end ? (start, end) : nil
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        autoscroll?.invalidate()
        autoscroll = nil
        if dragAnchor == nil, let modes = reportsMouse(event) { sendMouse(event, button: 0, action: .release, sgr: modes.sgrMouse) }
        dragAnchor = nil
    }

    public override func mouseMoved(with event: NSEvent) {
        if let modes = reportsMouse(event), modes.mouse == .move { sendMouse(event, button: 3, action: .move, sgr: modes.sgrMouse) }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    public override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [("Copy", #selector(copy(_:))), ("Paste", #selector(paste(_:))), ("Select All", #selector(selectAll(_:))), ("Clear", #selector(clearTerminal(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        let choices = menuChoices?() ?? []
        if !choices.isEmpty { menu.addItem(.separator()) }
        for choice in choices {
            let item = NSMenuItem(title: choice.title, action: #selector(runMenuChoice(_:)), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: choice.symbol, accessibilityDescription: nil)
            item.state = choice.isOn ? .on : .off
            item.representedObject = choice
            menu.addItem(item)
        }
        return menu
    }

    @objc private func runMenuChoice(_ item: NSMenuItem) { (item.representedObject as? MenuChoice)?.action() }

    /// Opens the web address or file under the pointer. File names may end in `:line`.
    private func openLink(at position: TerminalPosition) {
        let cells = session.read { emulator in
            let line = emulator.line(position.line)
            return (0..<emulator.columns).map { emulator.text(of: line[$0]) }
        }
        guard let target = Self.link(in: cells, at: position.column) else { return }
        if let url = URL(string: target), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) {
            NSWorkspace.shared.open(url)
            return
        }
        let path = (target.replacing(/(:\d+)+$/, with: "") as NSString).expandingTildeInPath
        let base = session.workingDirectory ?? startDirectory
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : base.map { URL(fileURLWithPath: $0).appendingPathComponent(path) }
        if let url, FileManager.default.fileExists(atPath: url.path) { onOpenFile?(url.standardizedFileURL) }
    }

    /// Used for relative file names until the shell reports its folder.
    public var startDirectory: String?

    static func link(in cells: [String], at column: Int) -> String? {
        func ends(_ text: String) -> Bool { text == " " || "\"'`()[]<>{}│|,".contains(text) }
        guard cells.indices.contains(column), !ends(cells[column]) else { return nil }
        var from = column, to = column + 1
        while from > 0, !ends(cells[from - 1]) { from -= 1 }
        while to < cells.count, !ends(cells[to]) { to += 1 }
        let text = cells[from..<to].joined().trimmingCharacters(in: CharacterSet(charactersIn: ".:;!?"))
        return text.isEmpty ? nil : text
    }

    // MARK: - Keyboard

    public override var acceptsFirstResponder: Bool { true }

    public override func becomeFirstResponder() -> Bool {
        reportFocus(true)
        onFocus?()
        needsDisplay = true
        return true
    }

    public override func resignFirstResponder() -> Bool {
        reportFocus(false)
        needsDisplay = true
        return true
    }

    private func reportFocus(_ focused: Bool) {
        guard focused != reportedFocus else { return }
        reportedFocus = focused
        if session.modes.focusReports { session.send(focused ? "\u{1B}[I" : "\u{1B}[O") }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyWindowChanged), name: name, object: window)
        }
    }

    @objc private func keyWindowChanged() {
        if window?.firstResponder === self { reportFocus(window?.isKeyWindow == true) }
        needsDisplay = true
    }

    public override func keyDown(with event: NSEvent) {
        NSCursor.setHiddenUntilMouseMoves(true)
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.shift), [116, 121, 115, 119].contains(event.keyCode), !session.read({ $0.isAlternate }) {
            let rows = session.read { $0.rows }
            switch event.keyCode {
            case 116: scroll(lines: rows - 1)
            case 121: scroll(lines: 1 - rows)
            case 115: scroll(lines: .max / 2)
            default: scroll(lines: -(.max / 2))
            }
            return
        }
        if !hasMarkedText(), let bytes = TerminalKeys.bytes(
            keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: modifiers, modes: session.modes
        ) {
            type(bytes)
            return
        }
        interpretKeyEvents([event])
    }

    private func type(_ bytes: [UInt8]) {
        selection = nil
        scrollOffset = 0
        session.send(bytes)
        updateScroller()
        needsDisplay = true
    }

    public override func doCommand(by selector: Selector) {}

    /// While the terminal has focus these act on it, not on the document behind it.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if modifiers == .command, [51, 123, 124].contains(event.keyCode) {
            keyDown(with: event)
            return true
        }
        // Control with a letter is for the shell, such as ⌃E and ⌃G, before any menu item with the same keys.
        if modifiers == .control, let key = event.charactersIgnoringModifiers?.first, key.isLetter {
            keyDown(with: event)
            return true
        }
        guard modifiers == .command || modifiers == [.command, .shift] else { return false }
        switch (event.charactersIgnoringModifiers?.lowercased(), modifiers) {
        case ("c", .command): copy(nil)
        case ("v", .command): paste(nil)
        case ("a", .command): selectAll(nil)
        case ("k", .command): clearTerminal(nil)
        case ("w", .command): onCloseRequest?()
        // Undo would change the document, which is not what has the focus.
        case ("z", _): break
        case ("+", _), ("=", _): setFontSize(fontSize + 1)
        case ("-", .command): setFontSize(fontSize - 1)
        case ("0", .command): setFontSize(12)
        default: return false
        }
        return true
    }

    @objc public func copy(_ sender: Any?) {
        guard let selectedText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selectedText, forType: .string)
    }

    @objc public func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            insert(files)
        } else if let text = board.string(forType: .string) {
            type(TerminalKeys.paste(text, bracketed: session.modes.bracketedPaste))
        }
    }

    private func insert(_ files: [URL]) {
        let text = files.map { TerminalKeys.quoted($0.path) }.joined(separator: " ") + " "
        type(TerminalKeys.paste(text, bracketed: session.modes.bracketedPaste))
    }

    public override func selectAll(_ sender: Any?) {
        selection = session.read {
            (TerminalPosition(line: $0.firstLine, column: 0), TerminalPosition(line: $0.firstLine + $0.lineCount - 1, column: $0.columns))
        }
        needsDisplay = true
    }

    @objc func clearTerminal(_ sender: Any?) {
        selection = nil
        scrollOffset = 0
        session.clear()
    }

    // MARK: - Dropping files

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            insert(files)
        } else if let text = board.string(forType: .string) {
            type(TerminalKeys.paste(text, bracketed: session.modes.bracketedPaste))
        } else {
            return false
        }
        window?.makeFirstResponder(self)
        return true
    }

    // MARK: - Accessibility

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityValue() -> Any? { session.visibleText }
    public override func accessibilitySelectedText() -> String? { selectedText }
}

// MARK: - Input methods

extension TerminalView: @preconcurrency NSTextInputClient, NSMenuItemValidation {
    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)): selectedText != nil
        case #selector(paste(_:)): NSPasteboard.general.canReadObject(forClasses: [NSString.self, NSURL.self])
        default: true
        }
    }

    public func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        markedText = NSMutableAttributedString()
        if !text.isEmpty { type(Array(text.utf8)) }
    }

    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        markedText = NSMutableAttributedString(string: text)
        needsDisplay = true
    }

    public func unmarkText() {
        markedText = NSMutableAttributedString()
        needsDisplay = true
    }

    public func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    public func markedRange() -> NSRange {
        markedText.length > 0 ? NSRange(location: 0, length: markedText.length) : NSRange(location: NSNotFound, length: 0)
    }
    public func hasMarkedText() -> Bool { markedText.length > 0 }
    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    public func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    public func characterIndex(for point: NSPoint) -> Int { 0 }

    public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let (row, column) = session.read { ($0.cursorRow, $0.cursorColumn) }
        let rect = NSRect(
            x: Self.inset.left + CGFloat(column) * cell.width, y: Self.inset.top + CGFloat(row + scrollOffset) * cell.height,
            width: cell.width, height: cell.height
        )
        return window?.convertToScreen(convert(rect, to: nil)) ?? .zero
    }

    private func drawMarkedText(atColumn column: Int, row: Int, foreground: NSColor, background: NSColor) {
        let text = NSAttributedString(string: markedText.string, attributes: [
            .font: fonts[0], .foregroundColor: foreground, .underlineStyle: NSUnderlineStyle.single.rawValue
        ])
        let origin = NSPoint(x: Self.inset.left + CGFloat(column) * cell.width, y: Self.inset.top + CGFloat(row) * cell.height)
        background.setFill()
        NSRect(origin: origin, size: NSSize(width: text.size().width, height: cell.height)).fill()
        text.draw(at: origin)
    }
}

/// Hosts the terminal in SwiftUI. The view belongs to the caller, so hiding the panel keeps its state.
public struct TerminalSurface: NSViewRepresentable {
    let view: TerminalView
    let isCurrent: Bool

    /// - Parameter isCurrent: Whether the terminal belongs here now. While it moves, the place it left is
    ///   still on screen sliding out, and must not take the one view back.
    public init(view: TerminalView, isCurrent: Bool = true) {
        self.view = view
        self.isCurrent = isCurrent
    }

    public func makeNSView(context: Context) -> NSView { NSView() }

    public func updateNSView(_ host: NSView, context: Context) {
        guard isCurrent, view.superview !== host else { return }
        view.frame = host.bounds
        view.autoresizingMask = [.width, .height]
        host.addSubview(view)
    }
}
