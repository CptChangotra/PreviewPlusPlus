import AppKit
import Foundation

public enum MarkdownTableAlignment: Sendable, Equatable {
    case left
    case center
    case right

    var nsTextAlignment: NSTextAlignment {
        switch self {
        case .left: .left
        case .center: .center
        case .right: .right
        }
    }
}

public struct MarkdownParsedTable: Sendable, Equatable {
    /// UTF-16 range covering the header row through the end of the last body row (excluding trailing newline).
    public let range: NSRange
    /// Line ranges (including trailing newline when present) for every line in the table.
    public let lineRanges: [NSRange]
    public let headers: [String]
    public let alignments: [MarkdownTableAlignment]
    public let rows: [[String]]
    /// UTF-16 offset where the first header cell content starts (for click-to-edit placement).
    public let headerContentLocation: Int

    public init(
        range: NSRange,
        lineRanges: [NSRange],
        headers: [String],
        alignments: [MarkdownTableAlignment],
        rows: [[String]],
        headerContentLocation: Int
    ) {
        self.range = range
        self.lineRanges = lineRanges
        self.headers = headers
        self.alignments = alignments
        self.rows = rows
        self.headerContentLocation = headerContentLocation
    }

    /// Parses GFM pipe tables in `markdown`, skipping any line intersecting `ignoredRanges` (e.g. code blocks).
    public static func parse(markdown: String, ignoring ignoredRanges: [NSRange] = []) -> [MarkdownParsedTable] {
        let ns = markdown as NSString
        let totalLength = ns.length
        guard totalLength > 0 else { return [] }

        var lineRanges: [NSRange] = []
        var lineContents: [String] = []
        var offset = 0
        while offset < totalLength {
            let lineRange = ns.lineRange(for: NSRange(location: offset, length: 0))
            var contentRange = lineRange
            while contentRange.length > 0 {
                let last = ns.character(at: contentRange.location + contentRange.length - 1)
                if last == 10 || last == 13 { contentRange.length -= 1 } else { break }
            }
            lineRanges.append(lineRange)
            lineContents.append(ns.substring(with: contentRange))
            offset = lineRange.upperBound
        }

        var tables: [MarkdownParsedTable] = []
        var lineInCodeBlock = Array(repeating: false, count: lineContents.count)
        var fenceChar: Character?
        var fenceLen = 0
        for idx in 0..<lineContents.count {
            let line = lineContents[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let active = fenceChar {
                lineInCodeBlock[idx] = true
                let run = trimmed.prefix { $0 == active }.count
                if run >= fenceLen && trimmed.dropFirst(run).allSatisfy(\.isWhitespace) {
                    fenceChar = nil
                    fenceLen = 0
                }
            } else if let first = trimmed.first, first == "`" || first == "~",
                      case let run = trimmed.prefix(while: { $0 == first }).count,
                      run >= 3,
                      first != "`" || !trimmed.dropFirst(run).contains("`") {
                lineInCodeBlock[idx] = true
                fenceChar = first
                fenceLen = run
            } else if line.hasPrefix("    ") || line.hasPrefix("\t") {
                lineInCodeBlock[idx] = true
            }
        }

        var i = 0
        while i + 1 < lineContents.count {
            let headerLineRange = lineRanges[i]
            let sepLineRange = lineRanges[i + 1]
            if lineInCodeBlock[i] || lineInCodeBlock[i + 1]
                || isIgnored(headerLineRange, ignoredRanges) || isIgnored(sepLineRange, ignoredRanges) {
                i += 1
                continue
            }

            let headerRaw = lineContents[i]
            let headerTrimmed = headerRaw.trimmingCharacters(in: .whitespaces)
            let sepTrimmed = lineContents[i + 1].trimmingCharacters(in: .whitespaces)

            guard headerTrimmed.contains("|"),
                  isSeparatorLine(sepTrimmed) else {
                i += 1
                continue
            }

            let headers = splitRow(headerTrimmed)
            let sepCells = splitRow(sepTrimmed)
            guard !headers.isEmpty, headers.count == sepCells.count else {
                i += 1
                continue
            }

            let alignments = sepCells.map(parseAlignment)
            var bodyRows: [[String]] = []
            var tableLineRanges: [NSRange] = [headerLineRange, sepLineRange]
            var lastRowEnd = contentUpperBound(of: sepLineRange, in: ns)

            var j = i + 2
            while j < lineContents.count {
                let rowRange = lineRanges[j]
                if lineInCodeBlock[j] || isIgnored(rowRange, ignoredRanges) { break }
                let rowTrimmed = lineContents[j].trimmingCharacters(in: .whitespaces)
                guard !rowTrimmed.isEmpty, rowTrimmed.contains("|") else { break }
                let rawCells = splitRow(rowTrimmed)
                var normalized = Array(rawCells.prefix(headers.count))
                if normalized.count < headers.count {
                    normalized.append(contentsOf: Array(repeating: "", count: headers.count - normalized.count))
                }
                bodyRows.append(normalized)
                tableLineRanges.append(rowRange)
                lastRowEnd = contentUpperBound(of: rowRange, in: ns)
                j += 1
            }

            let headerContentLocation = firstCellContentLocation(in: headerRaw, lineStart: headerLineRange.location)
            let tableRange = NSRange(location: headerLineRange.location, length: max(0, lastRowEnd - headerLineRange.location))
            tables.append(MarkdownParsedTable(
                range: tableRange,
                lineRanges: tableLineRanges,
                headers: headers,
                alignments: alignments,
                rows: bodyRows,
                headerContentLocation: headerContentLocation
            ))
            i = j
        }

        return tables
    }

    private static func isIgnored(_ range: NSRange, _ ignored: [NSRange]) -> Bool {
        ignored.contains { NSIntersectionRange($0, range).length > 0 }
    }

    private static func contentUpperBound(of lineRange: NSRange, in ns: NSString) -> Int {
        var end = lineRange.upperBound
        while end > lineRange.location {
            let ch = ns.character(at: end - 1)
            if ch == 10 || ch == 13 { end -= 1 } else { break }
        }
        return end
    }

    private static func firstCellContentLocation(in headerLine: String, lineStart: Int) -> Int {
        let chars = Array(headerLine.utf16)
        var idx = 0
        while idx < chars.count && (chars[idx] == 32 || chars[idx] == 9) { idx += 1 }
        if idx < chars.count && chars[idx] == 124 { // '|'
            idx += 1
            while idx < chars.count && (chars[idx] == 32 || chars[idx] == 9) { idx += 1 }
        }
        return lineStart + idx
    }

    private static func isSeparatorLine(_ line: String) -> Bool {
        guard line.contains("|"), line.contains("-") else { return false }
        let cells = splitRow(line)
        return !cells.isEmpty && cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty, c.contains("-") else { return false }
            let core = c.dropFirst(c.hasPrefix(":") ? 1 : 0)
            let inner = core.dropLast(core.hasSuffix(":") ? 1 : 0)
            return !inner.isEmpty && inner.allSatisfy { $0 == "-" }
        }
    }

    private static func parseAlignment(_ cell: String) -> MarkdownTableAlignment {
        let c = cell.trimmingCharacters(in: .whitespaces)
        switch (c.hasPrefix(":"), c.hasSuffix(":")) {
        case (true, true): return .center
        case (false, true): return .right
        default: return .left
        }
    }

    /// Splits a GFM pipe row while respecting escaped `\|` pipes inside cells.
    static func splitRow(_ line: String) -> [String] {
        var working = line.trimmingCharacters(in: .whitespaces)
        if working.hasPrefix("|") {
            working.removeFirst()
        }
        if working.hasSuffix("|") && !hasUnescapedTrailingBackslash(beforeLastCharIn: working) {
            working.removeLast()
        }

        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in working {
            if escaped {
                current.append(ch == "|" ? "|" : "\\\(ch)")
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func hasUnescapedTrailingBackslash(beforeLastCharIn string: String) -> Bool {
        guard string.count >= 2 else { return false }
        var backslashes = 0
        var idx = string.index(before: string.endIndex)
        while idx > string.startIndex {
            idx = string.index(before: idx)
            if string[idx] == "\\" {
                backslashes += 1
            } else {
                break
            }
        }
        return backslashes % 2 == 1
    }
}

/// Lightweight inline formatter for rendered table cells (zero WebKit overhead).
@MainActor
enum MarkdownTableCellFormatter {
    private static let highlighter = MarkdownSyntaxHighlighter()

    static func attributedCell(
        _ raw: String, isHeader: Bool, alignment: MarkdownTableAlignment, isDark: Bool,
        style: MarkdownStyle = MarkdownStyle(), math: (String) -> NSImage? = { _ in nil }
    ) -> NSAttributedString {
        let font = style.font
        let base = isHeader ? NSFont(descriptor: font.fontDescriptor.addingAttributes([
            .traits: [NSFontDescriptor.TraitKey.weight: NSFont.Weight.semibold]
        ]), size: style.size) ?? font : font
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment.nsTextAlignment
        paragraph.minimumLineHeight = style.size * 1.5
        paragraph.lineBreakMode = .byWordWrapping
        let text = NSTextStorage(string: raw.isEmpty ? "\u{200B}" : raw, attributes: [
            .font: base, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.87)
        ])
        // A cell has no layout manager. Strip only the editor's hidden runs
        // from this display copy, preserving literal Markdown inside code.
        if raw.rangeOfCharacter(from: Self.inlineMarkers) != nil || raw.contains("://") {
            let tokens = highlighter.tokenize(raw).filter {
                switch $0.kind {
                case .bold, .italic, .boldItalic, .strikethrough, .highlight, .link, .wikilink,
                     .inlineCode, .math, .footnote, .escape, .htmlElement, .address: true
                case .htmlTag: MarkdownInlineHTML.isLineBreak((raw as NSString).substring(with: $0.range))
                default: false
                }
            }
            highlighter.applyHighlighting(to: text, baseFont: base, cursorLocation: -1,
                                           isDarkAppearance: isDark, parsedTokens: tokens)
            for token in tokens where token.kind == .math {
                text.addAttribute(.markdownCellMath, value: (raw as NSString).substring(with: token.range), range: token.range)
            }
            for token in tokens.filter({ $0.kind == .htmlTag }).sorted(by: { $0.range.location > $1.range.location }) {
                text.replaceCharacters(in: token.range, with: NSAttributedString(string: "\n", attributes: [.font: base]))
            }
            var hidden: [NSRange] = []
            text.enumerateAttribute(.markdownHidden, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                if value != nil { hidden.append(range) }
            }
            for range in hidden.reversed() { text.deleteCharacters(in: range) }
            var formulas: [(NSRange, NSImage)] = []
            text.enumerateAttribute(.markdownCellMath, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                if let source = value as? String, let image = math(source) { formulas.append((range, image)) }
            }
            for (range, image) in formulas.reversed() {
                let attachment = NSTextAttachment()
                attachment.image = image
                // The alignment rectangle's origin is the depth below the baseline.
                attachment.bounds = CGRect(origin: CGPoint(x: 0, y: -image.alignmentRect.minY), size: image.size)
                text.replaceCharacters(in: range, with: NSAttributedString(attachment: attachment))
            }
        }
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        return NSAttributedString(attributedString: text)
    }

    /// Shrinks formulas that are wider than their column; text wraps, but an image cannot.
    static func fit(_ cell: NSAttributedString, to width: CGFloat) -> NSAttributedString {
        let whole = NSRange(location: 0, length: cell.length)
        guard cell.containsAttachments(in: whole) else { return cell }
        let fitted = NSMutableAttributedString(attributedString: cell)
        cell.enumerateAttribute(.attachment, in: whole) { value, range, _ in
            guard let original = value as? NSTextAttachment, original.bounds.width > width else { return }
            let scale = width / original.bounds.width
            let attachment = NSTextAttachment()
            attachment.image = original.image
            attachment.bounds = original.bounds.applying(CGAffineTransform(scaleX: scale, y: scale))
            fitted.addAttribute(.attachment, value: attachment, range: range)
        }
        return fitted
    }

    private static let inlineMarkers = CharacterSet(charactersIn: "*_~=[$`\\<")
}

private extension NSAttributedString.Key {
    static let markdownCellMath = Self("PreviewPlusPlus.CellMath")
}

/// Precomputed layout metrics for a rendered in-place Markdown table.
struct MarkdownTableLayout {
    let columnWidths: [CGFloat]
    let rowHeights: [CGFloat]
    let headerCells: [NSAttributedString]
    let bodyCells: [[NSAttributedString]]
    let totalSize: CGSize
    /// Formulas still showing their source because they have not been rendered yet.
    var pendingMath: [MarkdownLiveRenderer.Element] = []

    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 6
    static let minColumnWidth: CGFloat = 52
    static let maxWrappedColumnWidth: CGFloat = 320

    @MainActor
    static func measure(table: MarkdownParsedTable, availableWidth: CGFloat, isDark: Bool, style: MarkdownStyle = MarkdownStyle(), renderer: MarkdownLiveRenderer? = nil) -> MarkdownTableLayout {
        let colCount = table.headers.count
        var pendingMath: [MarkdownLiveRenderer.Element] = []
        func math(_ source: String) -> NSImage? {
            // A row has no room for a display formula on a line of its own.
            let inline = source.hasPrefix("$$") && source.count > 4 ? String(source.dropFirst().dropLast()) : source
            guard let renderer, source.count <= 5000 else { return nil }
            let key = MarkdownLiveRenderer.Element(source: inline, kind: .math, width: 0, size: style.size, dark: isDark, expanded: nil)
            switch renderer.value(for: key) {
            case .image(let image): return image
            case .invalid: return nil
            case nil: pendingMath.append(key); return nil
            }
        }
        var headerCells = table.headers.enumerated().map { idx, text in
            MarkdownTableCellFormatter.attributedCell(text, isHeader: true, alignment: table.alignments[idx], isDark: isDark, style: style, math: math)
        }
        var bodyCells = table.rows.map { row in
            row.enumerated().map { idx, text in
                MarkdownTableCellFormatter.attributedCell(text, isHeader: false, alignment: table.alignments[idx], isDark: isDark, style: style, math: math)
            }
        }

        var naturalWidths = Array(repeating: minColumnWidth, count: colCount)
        for col in 0..<colCount {
            var widest = headerCells[col].size().width
            for row in bodyCells {
                widest = max(widest, row[col].size().width)
            }
            naturalWidths[col] = max(minColumnWidth, ceil(widest) + horizontalPadding * 2)
        }

        let safeAvailable = max(120, floor(availableWidth))
        let naturalTotal = naturalWidths.reduce(0, +)
        var columnWidths = naturalWidths

        if naturalTotal < safeAvailable && colCount > 0 {
            let extra = safeAvailable - naturalTotal
            let perCol = extra / CGFloat(colCount)
            for col in 0..<colCount {
                columnWidths[col] = floor(naturalWidths[col] + perCol)
            }
            columnWidths[colCount - 1] += safeAvailable - columnWidths.reduce(0, +)
        } else if naturalTotal > safeAvailable && colCount > 0 {
            let minTotal = CGFloat(colCount) * 80
            if safeAvailable >= minTotal {
                // Auto table layout: keep compact columns at their exact natural width and
                // give all remaining horizontal space proportionally to columns that need wrapping.
                var fixed = Array(repeating: false, count: colCount)
                var remainingWidth = safeAvailable
                var changed = true
                while changed {
                    changed = false
                    let unfixedIndices = (0..<colCount).filter { !fixed[$0] }
                    guard !unfixedIndices.isEmpty else { break }
                    let fairShare = remainingWidth / CGFloat(unfixedIndices.count)
                    for col in unfixedIndices where naturalWidths[col] <= fairShare {
                        fixed[col] = true
                        columnWidths[col] = naturalWidths[col]
                        remainingWidth -= naturalWidths[col]
                        changed = true
                    }
                }
                let flexIndices = (0..<colCount).filter { !fixed[$0] }
                if !flexIndices.isEmpty {
                    let flexNaturalSum = flexIndices.reduce(CGFloat(0)) { $0 + naturalWidths[$1] }
                    var allocated: CGFloat = 0
                    for col in flexIndices {
                        let share = flexNaturalSum > 0
                            ? remainingWidth * (naturalWidths[col] / flexNaturalSum)
                            : remainingWidth / CGFloat(flexIndices.count)
                        let w = max(80, floor(share))
                        columnWidths[col] = w
                        allocated += w
                    }
                    let diff = remainingWidth - allocated
                    if let lastFlex = flexIndices.last, diff != 0 {
                        columnWidths[lastFlex] = max(80, columnWidths[lastFlex] + diff)
                    }
                }
            } else {
                // Too many columns to fit comfortably: cap very wide columns and scroll horizontally.
                for col in 0..<colCount {
                    columnWidths[col] = min(maxWrappedColumnWidth, naturalWidths[col])
                }
            }
        }

        func fit(_ cells: [NSAttributedString]) -> [NSAttributedString] {
            cells.enumerated().map { col, cell in
                MarkdownTableCellFormatter.fit(cell, to: max(16, columnWidths[col] - horizontalPadding * 2))
            }
        }
        headerCells = fit(headerCells)
        bodyCells = bodyCells.map(fit)

        var rowHeights: [CGFloat] = []
        let minLineHeight: CGFloat = 18

        func measureRow(_ cells: [NSAttributedString]) -> CGFloat {
            var tallest = minLineHeight
            for (col, cell) in cells.enumerated() {
                let textWidth = max(16, columnWidths[col] - horizontalPadding * 2)
                let rect = cell.boundingRect(
                    with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]
                )
                tallest = max(tallest, ceil(rect.height))
            }
            return tallest + verticalPadding * 2
        }

        rowHeights.append(measureRow(headerCells))
        for row in bodyCells {
            rowHeights.append(measureRow(row))
        }

        let totalWidth = max(safeAvailable, columnWidths.reduce(0, +))
        let totalHeight = rowHeights.reduce(0, +)
        return MarkdownTableLayout(
            columnWidths: columnWidths,
            rowHeights: rowHeights,
            headerCells: headerCells,
            bodyCells: bodyCells,
            totalSize: CGSize(width: totalWidth, height: totalHeight),
            pendingMath: pendingMath
        )
    }
}

/// Horizontal-only scroll view inside a rounded table container; passes vertical scroll gestures
/// directly to the enclosing editor `NSScrollView`.
final class InlineTableScrollView: NSScrollView {
    var onClick: (() -> Void)?

    override func scrollWheel(with event: NSEvent) {
        let canScrollHorizontally = (documentView?.frame.width ?? 0) > contentView.bounds.width + 0.5
        if !canScrollHorizontally || abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) {
            enclosingScrollView?.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

@MainActor
final class InlineMarkdownTableContentView: NSView {
    var layoutModel: MarkdownTableLayout?
    var isDarkAppearance = true
    var onClick: (() -> Void)?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let model = layoutModel else { return }
        let borderColor = NSColor.labelColor.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.4 : 0.12)
        let headerBG = isDarkAppearance
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.055)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.04)
        let bodyBG = NSColor.clear

        bodyBG.setFill()
        dirtyRect.fill()

        let headerHeight = model.rowHeights[0]
        headerBG.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight).fill()

        var y: CGFloat = 0
        let totalRows = 1 + model.bodyCells.count

        for rowIdx in 0..<totalRows {
            let rowHeight = model.rowHeights[rowIdx]
            let cells = rowIdx == 0 ? model.headerCells : model.bodyCells[rowIdx - 1]
            var x: CGFloat = 0

            for (colIdx, cell) in cells.enumerated() {
                let colWidth = model.columnWidths[colIdx]
                let cellRect = NSRect(
                    x: x + MarkdownTableLayout.horizontalPadding,
                    y: y + MarkdownTableLayout.verticalPadding,
                    width: max(0, colWidth - MarkdownTableLayout.horizontalPadding * 2),
                    height: max(0, rowHeight - MarkdownTableLayout.verticalPadding * 2)
                )
                cell.draw(with: cellRect, options: [.usesLineFragmentOrigin, .usesFontLeading])

                // Vertical divider between columns (skip last column so outer border is crisp).
                if colIdx < cells.count - 1 {
                    let dividerX = floor(x + colWidth) + 0.5
                    borderColor.setStroke()
                    let path = NSBezierPath()
                    path.lineWidth = 1
                    path.move(to: NSPoint(x: dividerX, y: y))
                    path.line(to: NSPoint(x: dividerX, y: y + rowHeight))
                    path.stroke()
                }
                x += colWidth
            }

            // Horizontal divider between rows (skip bottom of last row).
            if rowIdx < totalRows - 1 {
                let dividerY = floor(y + rowHeight) + 0.5
                borderColor.setStroke()
                let path = NSBezierPath()
                path.lineWidth = 1
                path.move(to: NSPoint(x: 0, y: dividerY))
                path.line(to: NSPoint(x: bounds.width, y: dividerY))
                path.stroke()
            }
            y += rowHeight
        }
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

/// Rounded, native AppKit table rendered in place of raw Markdown pipe tables in Editor-only mode.
@MainActor
final class InlineMarkdownTableView: NSView {
    private let scrollView = InlineTableScrollView()
    private let contentView = InlineMarkdownTableContentView()
    private(set) var table: MarkdownParsedTable?
    private(set) var layoutModel: MarkdownTableLayout?
    var onEditSource: ((MarkdownParsedTable) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.borderWidth = 1

        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = contentView
        scrollView.onClick = { [weak self] in
            guard let self, let table = self.table else { return }
            self.onEditSource?(table)
        }
        contentView.onClick = { [weak self] in
            guard let self, let table = self.table else { return }
            self.onEditSource?(table)
        }
        addSubview(scrollView)
    }

    required init?(coder: NSCoder) { nil }

    func configure(table: MarkdownParsedTable, layout: MarkdownTableLayout, isDark: Bool) {
        self.table = table
        self.layoutModel = layout
        contentView.layoutModel = layout
        contentView.isDarkAppearance = isDark
        updateBorder()

        let docWidth = max(bounds.width, layout.totalSize.width)
        scrollView.frame = bounds
        scrollView.hasHorizontalScroller = layout.totalSize.width > bounds.width + 0.5
        contentView.frame = NSRect(origin: .zero, size: NSSize(width: docWidth, height: layout.totalSize.height))
        contentView.needsDisplay = true
    }

    /// Layer colors don't follow the view's appearance on their own.
    private func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let alpha = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.4 : 0.12
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(alpha).cgColor
        }
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        if let layoutModel {
            scrollView.hasHorizontalScroller = layoutModel.totalSize.width > bounds.width + 0.5
            let docWidth = max(bounds.width, layoutModel.totalSize.width)
            contentView.frame = NSRect(origin: .zero, size: NSSize(width: docWidth, height: layoutModel.totalSize.height))
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        contentView.isDarkAppearance = isDark
        updateBorder()
        contentView.needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard let table else { return }
        onEditSource?(table)
    }
}
