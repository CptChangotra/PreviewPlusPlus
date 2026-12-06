import CoreGraphics
import Foundation

public struct ResolvedSplitPane: Identifiable, Equatable, Sendable {
    public let pane: SplitPaneState
    public let width: CGFloat
    /// Normalized width ratio (0...1) computed dynamically for the current container width.
    public let effectiveRatio: Double

    public var id: UUID { pane.id }

    public init(pane: SplitPaneState, width: CGFloat, effectiveRatio: Double) {
        self.pane = pane
        self.width = width
        self.effectiveRatio = effectiveRatio
    }
}

public struct SplitPaneLayoutResult: Equatable, Sendable {
    public let visiblePanes: [ResolvedSplitPane]
    public let hiddenPanes: [SplitPaneState]
    public let maxPossiblePanes: Int
    public let minimumPaneWidth: CGFloat

    public init(
        visiblePanes: [ResolvedSplitPane],
        hiddenPanes: [SplitPaneState],
        maxPossiblePanes: Int,
        minimumPaneWidth: CGFloat
    ) {
        self.visiblePanes = visiblePanes
        self.hiddenPanes = hiddenPanes
        self.maxPossiblePanes = maxPossiblePanes
        self.minimumPaneWidth = minimumPaneWidth
    }
}

/// Computes how many split panes fit inside the available width while respecting `minimumPaneWidth`
/// and dynamically preserving user-adjusted pane ratios.
public struct SplitPaneLayoutCalculator: Sendable {
    public static let defaultMinimumPaneWidth: CGFloat = 340
    public static let defaultDividerWidth: CGFloat = 1

    public init() {}

    /// Maximum number of panes that can fit simultaneously without dropping below `minimumPaneWidth`.
    public func maxVisiblePanes(
        for availableWidth: CGFloat,
        minimumPaneWidth: CGFloat = SplitPaneLayoutCalculator.defaultMinimumPaneWidth,
        dividerWidth: CGFloat = SplitPaneLayoutCalculator.defaultDividerWidth
    ) -> Int {
        guard availableWidth > 0, minimumPaneWidth > 0 else { return 1 }
        let stride = minimumPaneWidth + max(0, dividerWidth)
        let count = Int(floor((availableWidth + max(0, dividerWidth)) / stride))
        return max(1, count)
    }

    public func canFitAdditionalPane(
        currentPaneCount: Int,
        availableWidth: CGFloat,
        minimumPaneWidth: CGFloat = SplitPaneLayoutCalculator.defaultMinimumPaneWidth,
        dividerWidth: CGFloat = SplitPaneLayoutCalculator.defaultDividerWidth
    ) -> Bool {
        currentPaneCount < maxVisiblePanes(
            for: availableWidth,
            minimumPaneWidth: minimumPaneWidth,
            dividerWidth: dividerWidth
        )
    }

    /// Dynamically selects the panes that fit in `availableWidth`, clamps any narrow panes
    /// to `minimumPaneWidth`, and distributes remaining width according to each pane's weight ratio.
    public func resolveLayout(
        panes: [SplitPaneState],
        focusedPaneID: UUID?,
        availableWidth: CGFloat,
        minimumPaneWidth: CGFloat = SplitPaneLayoutCalculator.defaultMinimumPaneWidth,
        dividerWidth: CGFloat = SplitPaneLayoutCalculator.defaultDividerWidth,
        preferredLeadingPaneID: UUID? = nil
    ) -> SplitPaneLayoutResult {
        let sorted = panes.sorted { $0.orderIndex < $1.orderIndex }
        let maxCount = maxVisiblePanes(
            for: availableWidth,
            minimumPaneWidth: minimumPaneWidth,
            dividerWidth: dividerWidth
        )

        guard !sorted.isEmpty else {
            return SplitPaneLayoutResult(
                visiblePanes: [],
                hiddenPanes: [],
                maxPossiblePanes: maxCount,
                minimumPaneWidth: minimumPaneWidth
            )
        }

        let (selected, hidden) = selectVisiblePanes(
            from: sorted,
            focusedPaneID: focusedPaneID,
            maxVisibleCount: maxCount,
            preferredLeadingPaneID: preferredLeadingPaneID
        )

        let totalDividerWidth = CGFloat(max(0, selected.count - 1)) * max(0, dividerWidth)
        let usableWidth = max(0, availableWidth - totalDividerWidth)
        let widths = distributeWidths(
            for: selected,
            usableWidth: usableWidth,
            minimumPaneWidth: minimumPaneWidth
        )
        let widthSum = max(1, widths.reduce(0, +))

        let resolved = zip(selected, widths).map { pane, width in
            ResolvedSplitPane(
                pane: pane,
                width: width,
                effectiveRatio: Double(width / widthSum)
            )
        }

        return SplitPaneLayoutResult(
            visiblePanes: resolved,
            hiddenPanes: hidden,
            maxPossiblePanes: maxCount,
            minimumPaneWidth: minimumPaneWidth
        )
    }

    /// Recomputes normalized pane ratio weights after dragging the divider at `leftIndex`.
    public func updatedWeightsAfterDrag(
        visiblePanes: [ResolvedSplitPane],
        leftIndex: Int,
        deltaX: CGFloat,
        minimumPaneWidth: CGFloat = SplitPaneLayoutCalculator.defaultMinimumPaneWidth
    ) -> [UUID: Double] {
        guard leftIndex >= 0, leftIndex + 1 < visiblePanes.count else { return [:] }

        var widths = visiblePanes.map(\.width)
        let combinedPair = widths[leftIndex] + widths[leftIndex + 1]
        guard combinedPair >= minimumPaneWidth * 2 else { return [:] }

        let minLeft = minimumPaneWidth
        let maxLeft = combinedPair - minimumPaneWidth
        let newLeft = min(maxLeft, max(minLeft, widths[leftIndex] + deltaX))
        let newRight = combinedPair - newLeft

        widths[leftIndex] = newLeft
        widths[leftIndex + 1] = newRight

        let totalWidth = max(1, widths.reduce(0, +))
        var updated: [UUID: Double] = [:]
        for (resolved, width) in zip(visiblePanes, widths) {
            updated[resolved.id] = max(0.05, Double(width / totalWidth))
        }
        return updated
    }

    // MARK: - Private Helpers

    private func selectVisiblePanes(
        from sorted: [SplitPaneState],
        focusedPaneID: UUID?,
        maxVisibleCount: Int,
        preferredLeadingPaneID: UUID?
    ) -> (visible: [SplitPaneState], hidden: [SplitPaneState]) {
        guard sorted.count > maxVisibleCount else {
            return (sorted, [])
        }

        let focusIdx = sorted.firstIndex(where: { $0.id == focusedPaneID }) ?? 0
        let leadingIdx = sorted.firstIndex(where: { $0.id == preferredLeadingPaneID }) ?? focusIdx
        var start = min(focusIdx, max(leadingIdx, focusIdx - maxVisibleCount + 1))
        var end = start

        while (end - start + 1) < maxVisibleCount {
            if end + 1 < sorted.count {
                end += 1
            } else if start - 1 >= 0 {
                start -= 1
            } else {
                break
            }
        }

        let visible = Array(sorted[start...end])
        let visibleIDs = Set(visible.map(\.id))
        let hidden = sorted.filter { !visibleIDs.contains($0.id) }
        return (visible, hidden)
    }

    private func distributeWidths(
        for panes: [SplitPaneState],
        usableWidth: CGFloat,
        minimumPaneWidth: CGFloat
    ) -> [CGFloat] {
        guard !panes.isEmpty else { return [] }
        if panes.count == 1 { return [usableWidth] }

        var widths = Array(repeating: CGFloat(0), count: panes.count)
        var unclamped = Set(0..<panes.count)
        var remainingWidth = usableWidth

        while !unclamped.isEmpty {
            let weightSum = unclamped.reduce(0.0) { $0 + max(0.05, panes[$1].weight) }
            var newlyClamped: [Int] = []

            for idx in unclamped {
                let ratio = weightSum > 0 ? max(0.05, panes[idx].weight) / weightSum : (1.0 / Double(unclamped.count))
                let proposed = remainingWidth * CGFloat(ratio)
                if proposed < minimumPaneWidth {
                    newlyClamped.append(idx)
                } else {
                    widths[idx] = proposed
                }
            }

            if newlyClamped.isEmpty {
                break
            }

            for idx in newlyClamped {
                let clampedValue = min(minimumPaneWidth, max(0, remainingWidth))
                widths[idx] = clampedValue
                remainingWidth = max(0, remainingWidth - clampedValue)
                unclamped.remove(idx)
            }
        }

        return widths
    }
}
