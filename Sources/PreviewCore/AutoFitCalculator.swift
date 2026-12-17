import CoreGraphics
import Foundation

/// Per-tab zoom behavior governing how a document responds to viewport resizes.
public enum TabZoomMode: String, Codable, Hashable, Sendable {
    case fitWidth
    /// Fits the page height while keeping the selected PDF layout.
    case fitHeight
    /// Fits the full page or spread in a paginated PDF layout.
    case fitPage
    case custom

    public var isFitMode: Bool {
        self != .custom
    }
}

/// Pure fit-scale and hysteresis math for live viewport refitting.
public enum AutoFitCalculator {
    public static let minScale: Double = 0.10
    public static let maxScale: Double = 8.0

    public static func clampScale(_ scale: Double) -> Double {
        guard scale.isFinite, scale > 0 else { return 1.0 }
        return min(maxScale, max(minScale, scale))
    }

    public static func fitWidthScale(
        viewportSize: CGSize,
        pageSize: CGSize,
        twoUp: Bool = false,
        horizontalPadding: CGFloat = 16,
        scrollbarReserve: CGFloat = 0
    ) -> Double? {
        guard viewportSize.width.isFinite, viewportSize.height.isFinite,
              pageSize.width.isFinite, pageSize.height.isFinite,
              pageSize.width > 1, pageSize.height > 1 else {
            return nil
        }
        let usableWidth = Double(viewportSize.width - horizontalPadding - scrollbarReserve)
        guard usableWidth > 40, viewportSize.height > 40 else { return nil }
        let effectivePageWidth = twoUp ? (Double(pageSize.width) * 2.0 + 12.0) : Double(pageSize.width)
        return clampScale(usableWidth / effectivePageWidth)
    }

    public static func fitPageScale(
        viewportSize: CGSize,
        pageSize: CGSize,
        twoUp: Bool = false,
        horizontalPadding: CGFloat = 16,
        verticalPadding: CGFloat = 16,
        scrollbarReserve: CGFloat = 0
    ) -> Double? {
        guard let widthFit = fitWidthScale(
            viewportSize: viewportSize,
            pageSize: pageSize,
            twoUp: twoUp,
            horizontalPadding: horizontalPadding,
            scrollbarReserve: scrollbarReserve
        ) else {
            return nil
        }
        let usableHeight = Double(viewportSize.height - verticalPadding)
        guard usableHeight > 40 else { return nil }
        let heightFit = clampScale(usableHeight / Double(pageSize.height))
        return clampScale(min(widthFit, heightFit))
    }

    public static func targetScale(
        for mode: TabZoomMode,
        customScale: Double,
        viewportSize: CGSize,
        pageSize: CGSize,
        twoUp: Bool = false,
        scrollbarReserve: CGFloat = 0
    ) -> Double? {
        switch mode {
        case .fitWidth:
            return fitWidthScale(
                viewportSize: viewportSize,
                pageSize: pageSize,
                twoUp: twoUp,
                scrollbarReserve: scrollbarReserve
            )
        case .fitHeight, .fitPage:
            return fitPageScale(
                viewportSize: viewportSize,
                pageSize: pageSize,
                twoUp: twoUp,
                scrollbarReserve: scrollbarReserve
            )
        case .custom:
            return clampScale(customScale)
        }
    }

    public static func shouldUpdateScale(current: Double, target: Double, epsilon: Double = 0.002) -> Bool {
        guard current.isFinite, target.isFinite else { return false }
        return abs(current - target) > epsilon
    }
}
