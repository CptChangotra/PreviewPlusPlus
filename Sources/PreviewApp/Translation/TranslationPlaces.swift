import AppKit

/// Where a translation's pages and paragraphs are drawn, measured down from the start of the list.
/// Kept outside the view's state, since it changes while scrolling.
@MainActor
final class TranslationPlaces {
    /// The empty space between two pages.
    static let gap: CGFloat = 12

    /// Lies behind the whole list, so it turns a place in the list into a place on screen.
    let anchor = Anchor()
    /// Where a page's top rests, below the floating controls.
    var topLine: CGFloat = 0
    /// The least height of a page. Only pages near the visible ones are drawn, so others have to be guessed.
    var pageHeight: (Int) -> CGFloat = { _ in 0 }

    private var frames: [Int: ClosedRange<CGFloat>] = [:]
    private var drawn: Set<Int> = []
    /// A page off screen keeps its last frame, because one that comes back to the same place doesn't report it again.
    private var sheets: [Int: ClosedRange<CGFloat>] { frames.filter { drawn.contains($0.key) } }
    private var paragraphs: [Int: [Int: CGFloat]] = [:]
    private var isReporting = false

    init() { anchor.places = self }

    var scrollView: NSScrollView? { anchor.enclosingScrollView }

    func set(_ range: ClosedRange<CGFloat>, forPage page: Int) { frames[page] = range }
    func set(_ top: CGFloat, forParagraph index: Int, onPage page: Int) { paragraphs[page, default: [:]][index] = top }

    func setDrawn(_ isDrawn: Bool, page: Int) {
        if isDrawn { drawn.insert(page) } else { drawn.remove(page) }
    }

    /// Everything on screen moves together, so one report covers it all.
    func reportOnce(_ report: @escaping @MainActor () -> Void) {
        guard !isReporting else { return }
        isReporting = true
        Task {
            isReporting = false
            report()
        }
    }

    /// The page at the top line. The space after a page belongs to it.
    var pageAtTop: Int? {
        let sheets = sheets
        guard let first = sheets.keys.min(), let offset else { return nil }
        let reached = sheets.filter { $0.value.lowerBound + offset <= 0.5 }.keys.max()
        return reached ?? max(0, first - 1)
    }

    var visiblePages: Set<Int> {
        guard let scrollView, let offset else { return [] }
        let bottom = scrollView.bounds.height - topLine
        return Set(sheets.filter { $0.value.upperBound + offset > 4 && $0.value.lowerBound + offset < bottom }.keys)
    }

    /// How far below the top line the page starts, then each of these paragraphs, then the next page.
    /// Leaves the paragraphs out when they aren't drawn yet. `nil` means the page is too far away to tell.
    func distances(ofPage page: Int, paragraphs indices: [Int]) -> [CGFloat]? {
        guard let offset else { return nil }
        let sheets = sheets
        if let sheet = sheets[page] {
            let tops = indices.compactMap { paragraphs[page]?[$0] }
            return ([sheet.lowerBound] + (tops.count == indices.count ? tops : []) + [sheet.upperBound + Self.gap]).map { $0 + offset }
        }
        if let next = sheets[page + 1] {
            return [next.lowerBound - Self.gap - pageHeight(page), next.lowerBound].map { $0 + offset }
        }
        if let previous = sheets[page - 1] {
            let top = previous.upperBound + Self.gap
            return [top, top + pageHeight(page) + Self.gap].map { $0 + offset }
        }
        return nil
    }

    /// What to add to a place in the list to get its distance below the top line.
    private var offset: CGFloat? {
        scrollView.map { $0.convert(CGPoint.zero, from: anchor).y - topLine }
    }

    final class Anchor: NSView {
        weak var places: TranslationPlaces?
        override var isFlipped: Bool { true }
    }
}
