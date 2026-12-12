import PDFKit
import PreviewCore

public struct PDFZoomFitMetrics: Equatable, Sendable {
    public let fitWidthScale: Double
    public let fitHeightScale: Double

    public init(fitWidthScale: Double, fitHeightScale: Double) {
        self.fitWidthScale = fitWidthScale
        self.fitHeightScale = fitHeightScale
    }
}

public enum PDFZoomSnapTarget: String, Equatable, Sendable {
    case fitWidth = "Fit Width"
    case fitHeight = "Fit Height"
}

public extension PDFDisplayMode {
    var isContinuous: Bool {
        self == .singlePageContinuous || self == .twoUpContinuous
    }

    func readingLayout(for zoomMode: TabZoomMode) -> PDFDisplayMode {
        switch (zoomMode, self) {
        case (.fitPage, .singlePageContinuous): .singlePage
        case (.fitPage, .twoUpContinuous): .twoUp
        default: self
        }
    }
}

public enum PDFZoomSnapCalculator {
    public static func nextScale(
        currentScale: Double,
        delta: Double,
        fitMetrics: PDFZoomFitMetrics?,
        minScale: Double = AutoFitCalculator.minScale,
        maxScale: Double = AutoFitCalculator.maxScale
    ) -> (scale: Double, snappedTo: PDFZoomSnapTarget?) {
        let clampedCurrent = min(maxScale, max(minScale, currentScale))
        let rawNext = min(maxScale, max(minScale, clampedCurrent + delta))
        guard let fitMetrics, abs(delta) > 0.0001 else {
            return (rawNext, nil)
        }

        let eps = 0.004
        let candidates: [(target: PDFZoomSnapTarget, scale: Double)] = [
            (.fitWidth, min(maxScale, max(minScale, fitMetrics.fitWidthScale))),
            (.fitHeight, min(maxScale, max(minScale, fitMetrics.fitHeightScale)))
        ]

        if delta > 0 {
            let crossed = candidates
                .filter { $0.scale > clampedCurrent + eps && $0.scale <= rawNext + eps }
                .min { $0.scale < $1.scale }
            if let hit = crossed {
                return (hit.scale, hit.target)
            }
        } else {
            let crossed = candidates
                .filter { $0.scale < clampedCurrent - eps && $0.scale >= rawNext - eps }
                .max { $0.scale < $1.scale }
            if let hit = crossed {
                return (hit.scale, hit.target)
            }
        }
        return (rawNext, nil)
    }
}
