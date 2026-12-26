import AppKit
import PDFKit
import Vision

public struct PDFParagraph: Equatable, Sendable {
    public enum Style: Hashable, Sendable {
        case body
        /// Level 1 is the larger type.
        case heading(level: Int)
        /// The marker is "•", or a number as the PDF writes it.
        case listItem(marker: String)

        public var isHeading: Bool { if case .heading = self { true } else { false } }
    }

    /// Without a list item's marker.
    public let text: String
    public let style: Style
    /// Top left of the first line as the reader sees it, in page coordinates.
    public let top: CGPoint
}

/// Finds a page's paragraphs in reading order. PDFs only store lines, so spacing, indents, and type size decide.
public enum PDFParagraphs {
    struct Line {
        var text: String
        /// Upright as displayed, whatever the page's rotation.
        var rect: CGRect
        var size: CGFloat
        var isBold = false
    }

    /// Reads one page off the main thread. A page without text of its own is recognized from its picture.
    public nonisolated(nonsending) static func find(onPage index: Int, of document: PDFDocument) async throws -> [PDFParagraph] {
        // This only reads, as PDFKit does off the main thread for its own tiles.
        nonisolated(unsafe) let source = document
        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            guard let page = source.page(at: index) else { return [PDFParagraph]() }
            let toDisplay = page.transform(for: .cropBox)
            let native = nativeLines(on: page, toDisplay: toDisplay)
            if native.reduce(0, { $0 + $1.text.count }) >= 20 {
                return paragraphs(from: native, toPage: toDisplay.inverted())
            }
            guard let raster = DocumentTextRecognition.rasterize(page) else { return [] }
            let size = CGSize(width: raster.image.width, height: raster.image.height)
            let scanned = try await recognizer.run { try await recognizedLines(in: raster.image) }
                .map { Line(text: $0.text, rect: $0.rect.applying(.init(scaleX: size.width, y: size.height)), size: $0.size * size.height) }
            return paragraphs(from: scanned, toPage: raster.pageToRaster.inverted())
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private static func paragraphs(from lines: [Line], toPage: CGAffineTransform) -> [PDFParagraph] {
        let blocks = group(lines)
        return zip(blocks, styled(blocks)).map { lines, block in
            PDFParagraph(
                text: block.text, style: block.style,
                top: CGPoint(x: lines[0].rect.minX, y: lines[0].rect.maxY).applying(toPage)
            )
        }
    }

    private static func nativeLines(on page: PDFPage, toDisplay: CGAffineTransform) -> [Line] {
        (page.selection(for: page.bounds(for: .cropBox))?.selectionsByLine() ?? []).compactMap { selection in
            guard let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            var lengths: [CGFloat: Int] = [:]
            var bold = 0
            if let styled = selection.attributedString {
                styled.enumerateAttribute(.font, in: NSRange(location: 0, length: styled.length)) { font, range, _ in
                    let font = font as? NSFont
                    lengths[font?.pointSize ?? 0, default: 0] += range.length
                    if font?.fontDescriptor.symbolicTraits.contains(.bold) == true { bold += range.length }
                }
            }
            let rect = selection.bounds(for: page).applying(toDisplay)
            let size = lengths.max { $0.value < $1.value }?.key ?? 0
            return Line(
                text: text, rect: rect, size: size > 2 ? size : rect.height,
                isBold: bold > 0 && bold >= lengths.values.reduce(0, +) * 9 / 10
            )
        }
    }

    // MARK: - Scans

    /// Vision crashes when several of these requests run at once, so every window takes turns.
    private actor Turns {
        private var last: Task<Void, Never>?

        func run<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
            let previous = last
            let task = Task {
                await previous?.value
                try Task.checkCancellation()
                return try await work()
            }
            last = Task { _ = await task.result }
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        }
    }

    private static let recognizer = Turns()

    /// Rectangles and sizes are fractions of the image.
    private static func recognizedLines(in image: CGImage) async throws -> [Line] {
        var attempt = 1
        while true {
            do {
                let found = try await RecognizeDocumentsRequest().perform(on: image).flatMap { $0.document.text.lines }
                let height = median(found.map(\.boundingBox.height))
                return found.map { line in
                    let box = line.boundingBox
                    // Recognized heights vary too much within a paragraph to tell type sizes apart.
                    return Line(
                        text: line.transcript,
                        rect: CGRect(x: box.origin.x, y: box.origin.y, width: box.width, height: box.height),
                        size: height
                    )
                }
            } catch {
                try Task.checkCancellation()
                // It fails now and then on a page it can read.
                guard attempt < 3 else { throw error }
                attempt += 1
            }
        }
    }

    // MARK: - Grouping

    private static func median(_ values: [CGFloat]) -> CGFloat {
        values.isEmpty ? 0 : values.sorted()[values.count / 2]
    }

    private static func startsListItem(_ text: String) -> Bool {
        text.firstMatch(of: #/^(\(?\d{1,3}([.．]\d{1,3})*[.)．、]\s|\d{1,3}([.．]\d{1,3})+\s|\(?[a-zA-Z][.)]\s|[•●·]\s*|[–\-*]\s|\[\d+\]\s|第[一二三四五六七八九十百]+[章条节]|\d+[．.、])/#) != nil
    }

    private static let sentenceEnds: Set<Character> = [".", "!", "?", "。", "！", "？", ":", "：", "”", "\"", ")", "）"]
    private static let bullets: Set<Character> = ["•", "●", "·"]
    private static let unnumbered: Set<Character> = ["•", "●", "·", "["]

    /// The thresholds come from a trial on books, papers in one and two columns, scans, and Chinese pages.
    static func group(_ lines: [Line]) -> [[Line]] {
        var gaps: [CGFloat] = []
        for (above, below) in zip(lines, lines.dropFirst()) {
            let gap = above.rect.midY - below.rect.midY
            if gap > 0.6 * below.size, gap < 4 * below.size, abs(above.size - below.size) < 0.6 { gaps.append(gap) }
        }
        let usualGap = median(gaps)
        let height = median(lines.map(\.size))
        let rightEdge = lines.map(\.rect.maxX).max() ?? 0
        var result: [[Line]] = []
        var inList = false
        /// First line of the current paragraph, and the row just read. A row can hold several PDF lines.
        var first = CGRect.zero
        var row = CGRect.zero

        for (index, line) in lines.enumerated() {
            let rect = line.rect
            let isItem = startsListItem(line.text)
            var isNew = true
            if index > 0, let current = result.last {
                let previous = lines[index - 1]
                let endedSentence = previous.text.last.map(sentenceEnds.contains) ?? false
                let isOneLine = current.count == 1
                let startsUnnumbered = current[0].text.first.map(unnumbered.contains) ?? false
                let isShort = row.maxX < rect.maxX - 3 * height
                let overlap = min(row.maxX, rect.maxX) - max(row.minX, rect.minX)

                if abs(row.midY - rect.midY) < 0.4 * height {
                    isNew = rect.minX - row.maxX > 3 * height
                    if !isNew { inList = false }
                } else if rect.minY > row.minY + 2 || overlap <= 0 {
                    // The next column carries on a sentence that did not end.
                    let next = index + 1 < lines.count ? lines[index + 1].rect : rect
                    isNew = endedSentence || rect.minX - next.minX > 6
                        || (isOneLine && row.width < 0.85 * rect.width)
                        || abs(previous.size - line.size) > 0.12 * line.size || rect.minY < row.minY
                } else {
                    let gap = row.midY - rect.midY
                    let indent = rect.minX - row.minX
                    let isMarker = isItem && (
                        inList || endedSentence || indent > 3 || (isOneLine && isShort)
                            || gap > usualGap + 0.2 * height || line.text.first.map(bullets.contains) ?? false
                    )
                    isNew = gap > usualGap + 0.5 * height
                        || abs(previous.size - line.size) > 0.12 * max(previous.size, line.size) || isMarker
                    if isNew {
                        if !isMarker { inList = false }
                    } else if inList {
                        if isOneLine, isShort, !startsUnnumbered {
                            isNew = true
                        } else if isOneLine, indent < -3, indent > -28,
                                  row.maxX > rect.maxX - 3 * height || line.text.last.map(sentenceEnds.contains) ?? false {
                            inList = false
                        } else if isOneLine, indent > 0, !startsUnnumbered, row.maxX < rightEdge - 4 * height {
                            isNew = true
                        } else {
                            isNew = rect.minX < first.minX - 3 || (!isOneLine && indent > 6)
                        }
                    } else {
                        isNew = indent > 6 || (isOneLine && indent < -28)
                    }
                }
            }
            let continuesRow = index > 0 && !isNew && abs(row.midY - rect.midY) < 0.6 * height && lines[index - 1].text.count > 1
            row = continuesRow ? row.union(rect) : rect
            if isNew {
                result.append([line])
                inList = isItem
                first = rect
            } else {
                result[result.count - 1].append(line)
            }
        }
        return result
    }

    // MARK: - Headings and lists

    /// A wrong heading looks worse than a plain one, so whatever is not clear stays body text.
    static func styled(_ blocks: [[Line]]) -> [(text: String, style: PDFParagraph.Style)] {
        let texts = blocks.map { join($0.map(\.text)) }
        let headings = headingLevels(of: blocks, texts: texts)
        let dashes: Set<Substring> = ["- ", "– ", "* "]
        // Headings are left out, so "1. Introduction" does not start a list.
        let numbers = zip(texts, headings).map { text, level in level == nil ? listNumber(of: text) : nil }

        return texts.indices.map { index in
            let text = texts[index]
            if let level = headings[index] { return (text, .heading(level: level)) }
            var item: (marker: String, text: Substring)?
            if let first = text.first, bullets.contains(first) {
                item = ("•", text.dropFirst())
            } else if dashes.contains(text.prefix(2)), [index - 1, index + 1].contains(where: {
                texts.indices.contains($0) && texts[$0].prefix(2) == text.prefix(2)
            }) {
                item = ("•", text.dropFirst(2))
            } else if let number = numbers[index], [
                numbers[..<index].last { $0 != nil }, numbers[(index + 1)...].first { $0 != nil }
            ].contains(where: { other in
                guard let other = other ?? nil else { return false }
                return abs(other.value - number.value) == 1 && other.marker.last == number.marker.last
            }) {
                item = (number.marker, text.dropFirst(number.marker.count))
            }
            let rest = item?.text.trimmingCharacters(in: .whitespaces) ?? ""
            return item.map { rest.isEmpty ? (text, .body) : (rest, .listItem(marker: $0.marker)) } ?? (text, .body)
        }
    }

    private static func listNumber(of text: String) -> (value: Int, marker: String)? {
        guard let match = text.firstMatch(of: #/^\(?(\d{1,3})[.)．、](?!\d)/#), let value = Int(match.1) else { return nil }
        return (value, String(match.0))
    }

    /// Larger type than the page's usual text, or a bold or section-numbered line right above a longer paragraph.
    /// PDFKit only reports bold for fonts that this Mac has, so the numbers help with the rest.
    private static func headingLevels(of blocks: [[Line]], texts: [String]) -> [Int?] {
        var lengths: [CGFloat: Int] = [:]
        for line in blocks.joined() { lengths[(line.size * 2).rounded() / 2, default: 0] += line.text.count }
        guard let body = lengths.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }), body.key > 0 else {
            return blocks.map { _ in nil }
        }
        let total = lengths.values.reduce(0, +)
        let boldIsRare = blocks.joined().reduce(0) { $0 + ($1.isBold ? $1.text.count : 0) } * 3 < total

        return blocks.indices.map { index in
            let block = blocks[index], text = texts[index]
            let letters = text.count(where: \.isLetter)
            guard block.count <= 2, text.count <= 120, letters >= 2, letters * 2 >= text.count,
                  let last = text.last, !".,;:。，；：、".contains(last),
                  let first = text.first, !bullets.contains(first) else { return nil }
            let size = block.map(\.size).min() ?? 0
            if size >= 1.15 * body.key {
                // Small print can outweigh the real text on a page, so large type has to be the exception.
                let large = lengths.reduce(0) { $0 + ($1.key >= 1.15 * body.key ? $1.value : 0) }
                return large * 3 < total ? (size >= 1.5 * body.key ? 1 : 2) : nil
            }
            guard size >= 0.95 * body.key, blocks.indices.contains(index + 1), blocks[index + 1].count > 1 else { return nil }
            if boldIsRare, block.allSatisfy(\.isBold), !blocks[index + 1].contains(where: \.isBold) { return 2 }
            // "2.1 Soil", or "2 Soil" when the type is a little larger as well.
            let isSection = text.contains(#/^\d{1,2}(\.\d{1,2}){1,3}\.?\s+\p{Lu}/#)
                || size >= 1.05 * body.key && text.contains(#/^\d{1,2}\.?\s+\p{Lu}/#)
            return block.count == 1 && isSection ? 2 : nil
        }
    }

    /// Chinese and Japanese lines join without a space, and a word split by a hyphen is put back together.
    static func join(_ lines: [String]) -> String {
        func isEastAsian(_ character: Character?) -> Bool {
            (character?.unicodeScalars.first?.value ?? 0) > 0x2E80
        }
        return lines.dropFirst().reduce(into: lines.first ?? "") { text, line in
            if text.hasSuffix("-"), line.first?.isLowercase == true {
                text.removeLast()
            } else if !isEastAsian(text.last), !isEastAsian(line.first) {
                text += " "
            }
            text += line
        }
    }
}
