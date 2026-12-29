import AppKit
import PreviewCore

/// A text on screen, with the passages it has in common with its translation.
@MainActor
struct PassageText {
    let view: NSTextView
    let count: Int
    /// The character a passage starts at.
    let start: (Int) -> Int

    init(view: NSTextView, count: Int, start: @escaping (Int) -> Int) {
        self.view = view
        self.count = count
        self.start = start
        // Until then the places further down are only a guess. It takes 16 ms for 100,000 characters, and nothing after that.
        if let layout = view.layoutManager, let container = view.textContainer { layout.ensureLayout(for: container) }
    }

    private var scroll: NSScrollView? { view.enclosingScrollView }
    var height: CGFloat { scroll?.contentView.bounds.height ?? 0 }
    var inset: CGFloat { scroll?.contentInsets.top ?? 0 }
    var y: CGFloat { scroll?.contentView.bounds.minY ?? 0 }

    /// The least and the most it can be scrolled.
    var limits: ClosedRange<CGFloat> {
        guard let clip = scroll?.contentView else { return 0...0 }
        let ends = [-1_000_000, 1_000_000].map {
            clip.constrainBoundsRect(CGRect(origin: CGPoint(x: clip.bounds.minX, y: $0), size: clip.bounds.size)).minY
        }
        return ends[0]...max(ends[0], ends[1])
    }

    /// The view is still about to grow to the height of its text.
    var isGrowing: Bool {
        guard let layout = view.layoutManager, let container = view.textContainer else { return true }
        return layout.usedRect(for: container).height > limits.upperBound + height + 1
    }

    func scroll(to y: CGFloat) {
        let limits = limits
        guard let scroll, abs(min(max(y, limits.lowerBound), limits.upperBound) - self.y) >= 0.5 else { return }
        scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX, y: min(max(y, limits.lowerBound), limits.upperBound)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: - Places

    /// How far down a passage starts. The one before the first is the top, and the one after the last is the end.
    func top(of passage: Int) -> CGFloat {
        guard passage >= 0 else { return 0 }
        let length = view.string.utf16.count
        guard passage < count, start(passage) < length, let layout = view.layoutManager else { return limits.upperBound + height }
        let glyph = layout.glyphIndexForCharacter(at: start(passage))
        return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + view.textContainerOrigin.y
    }

    /// The last passage that starts at or above a line, or -1 above them all.
    func passage(at y: CGFloat) -> Int {
        guard let layout = view.layoutManager, let container = view.textContainer, layout.numberOfGlyphs > 0 else { return -1 }
        let point = CGPoint(x: 0, y: max(0, y - view.textContainerOrigin.y))
        var passage = last(startingBefore: layout.characterIndexForGlyph(at: layout.glyphIndex(for: point, in: container)))
        // The cells of a table's row all start on its line.
        while passage + 1 < count, top(of: passage + 1) <= y + 1 { passage += 1 }
        while passage >= 0, top(of: passage) > y + 1 { passage -= 1 }
        return passage
    }

    func last(startingBefore character: Int) -> Int {
        var range = 0..<count
        while !range.isEmpty {
            let middle = (range.lowerBound + range.upperBound) / 2
            range = start(middle) <= character ? middle + 1..<range.upperBound : range.lowerBound..<middle
        }
        return range.lowerBound - 1
    }

    var visiblePassages: Range<Int> {
        let first = max(0, passage(at: y + inset))
        return first..<max(first + 1, passage(at: y + height) + 1)
    }
}

/// Keeps a document and its translation at the same passage while either one scrolls.
@MainActor
final class LinkedTexts {
    enum Side { case original, translation }

    private struct Rest: Equatable {
        var y: CGFloat
        let size: CGSize, inset: CGFloat, length: Int

        @MainActor init(_ text: PassageText) {
            y = text.y
            size = text.view.enclosingScrollView?.contentView.bounds.size ?? .zero
            inset = text.inset
            length = text.view.string.utf16.count
        }
    }

    /// The side the reader moved last. The other one follows it.
    private(set) var leader = Side.original
    /// How far the follower is from its place. It closes little by little, so a new leader never makes it jump.
    private var lag: CGFloat = 0
    private var rests: [Side: Rest] = [:]
    private var isMoving = false

    func forget(_ side: Side) { rests[side] = nil }

    /// How far someone scrolled a side since the last call. `nil` if it moved for another reason, such as new text.
    func distanceScrolled(_ side: Side, _ text: PassageText) -> CGFloat? {
        guard !isMoving else { return nil }
        let now = Rest(text)
        let before = rests.updateValue(now, forKey: side)
        guard var before, abs(now.y - before.y) >= 0.5 else { return nil }
        let distance = now.y - before.y
        before.y = now.y
        return before == now ? distance : nil
    }

    /// Moves without counting as the reader's scrolling.
    func move(_ side: Side, _ text: PassageText, by action: () -> Void) {
        isMoving = true
        action()
        rests[side] = Rest(text)
        isMoving = false
    }

    /// Makes a side the leader even when there is nothing beside it to follow.
    func lead(with side: Side) {
        if side != leader { lag = 0 }
        leader = side
    }

    /// Lines up the side that follows. The line that matches moves from the top of the pane to its bottom on the way
    /// through the text, so both sides reach both ends together.
    func follow(original: PassageText, translation: PassageText, scrolled: (side: Side, distance: CGFloat)? = nil) {
        let isNewLeader = scrolled.map { $0.side != leader } ?? false
        if let scrolled { leader = scrolled.side }
        let (lead, other) = leader == .original ? (original, translation) : (translation, original)
        move(leader == .original ? .translation : .original, other) {
            let limits = lead.limits
            let place = min(max(lead.y, limits.lowerBound), limits.upperBound)
            let part = limits.upperBound > limits.lowerBound ? (place - limits.lowerBound) / (limits.upperBound - limits.lowerBound) : 0
            let line = place + lead.inset + part * (lead.height - lead.inset)
            let passage = lead.passage(at: line)
            let from = lead.top(of: passage), to = lead.top(of: passage + 1)
            let between = to > from ? min(max((line - from) / (to - from), 0), 1) : 0
            let start = other.top(of: passage), end = other.top(of: passage + 1)
            let target = start + between * (end - start) - other.inset - part * (other.height - other.inset)

            if isNewLeader {
                lag = other.y - target
                if abs(lag) > other.height { lag = 0 }
            } else if scrolled != nil {
                lag *= 0.9
            }
            // Nothing is left of it at either end.
            let room = min(place - limits.lowerBound, limits.upperBound - place)
            lag = min(max(lag, -room), room)
            var next = target + lag
            // A passage much shorter than its original would otherwise pull this side back for a moment.
            if let distance = scrolled?.distance { next = distance > 0 ? max(next, other.y) : min(next, other.y) }
            other.scroll(to: next)
        }
    }
}
