import CoreGraphics
import Foundation

/// Options controlling paginated local PDF export for Markdown documents.
public struct MarkdownPDFExportOptions: Codable, Equatable, Sendable {
    public enum PaperSize: String, Codable, CaseIterable, Identifiable, Sendable {
        case letter
        case a4
        case legal
        case a5
        case tabloid

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .letter: "Letter"
            case .a4: "A4"
            case .legal: "Legal"
            case .a5: "A5"
            case .tabloid: "Tabloid"
            }
        }

        /// Page size in PostScript points (72 pt/in) in portrait orientation.
        public var portraitSize: CGSize {
            switch self {
            case .letter: CGSize(width: 612, height: 792)
            case .a4: CGSize(width: 595.28, height: 841.89)
            case .legal: CGSize(width: 612, height: 1008)
            case .a5: CGSize(width: 419.53, height: 595.28)
            case .tabloid: CGSize(width: 792, height: 1224)
            }
        }
    }

    public enum Orientation: String, Codable, CaseIterable, Identifiable, Sendable {
        case portrait
        case landscape

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .portrait: "Portrait"
            case .landscape: "Landscape"
            }
        }
    }

    public enum MarginPreset: String, Codable, CaseIterable, Identifiable, Sendable {
        case narrow
        case normal
        case wide
        case custom

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .narrow: "Narrow (0.5 in)"
            case .normal: "Normal (1 in)"
            case .wide: "Wide (1.5 in)"
            case .custom: "Custom"
            }
        }

        var uniformInches: Double? {
            switch self {
            case .narrow: 0.5
            case .normal: 1.0
            case .wide: 1.5
            case .custom: nil
            }
        }
    }

    public enum TitleSource: String, Codable, CaseIterable, Identifiable, Sendable {
        case fileName
        case firstHeading

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .fileName: "File name"
            case .firstHeading: "First heading"
            }
        }
    }

    public enum FontSize: String, Codable, CaseIterable, Identifiable, Sendable {
        case small
        case normal
        case large

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .small: "Small"
            case .normal: "Normal"
            case .large: "Large"
            }
        }

        public var bodyPointSize: Double {
            switch self {
            case .small: 10.0
            case .normal: 11.5
            case .large: 14.0
            }
        }
    }

    public enum Theme: String, Codable, CaseIterable, Identifiable, Sendable {
        case light
        case matchApp
        case printFriendly

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .light: "Light"
            case .matchApp: "Match app"
            case .printFriendly: "Print-friendly"
            }
        }
    }

    public static let `default` = MarkdownPDFExportOptions()

    public var paperSize: PaperSize
    public var orientation: Orientation
    public var marginPreset: MarginPreset
    public var customMarginTopInches: Double
    public var customMarginBottomInches: Double
    public var customMarginLeftInches: Double
    public var customMarginRightInches: Double
    public var includeTitle: Bool
    public var titleSource: TitleSource
    public var scaleTablesToFit: Bool
    public var tableScalePercent: Double
    public var wrapCodeLines: Bool
    public var fontSize: FontSize
    public var theme: Theme
    public var showPageNumbers: Bool
    public var showHeaderWithTitle: Bool
    public var metadataTitle: String
    public var metadataAuthor: String
    public var showURLsAsFootnotes: Bool

    public init(
        paperSize: PaperSize = .letter,
        orientation: Orientation = .portrait,
        marginPreset: MarginPreset = .normal,
        customMarginTopInches: Double = 1.0,
        customMarginBottomInches: Double = 1.0,
        customMarginLeftInches: Double = 1.0,
        customMarginRightInches: Double = 1.0,
        includeTitle: Bool = true,
        titleSource: TitleSource = .fileName,
        scaleTablesToFit: Bool = true,
        tableScalePercent: Double = 100,
        wrapCodeLines: Bool = true,
        fontSize: FontSize = .normal,
        theme: Theme = .light,
        showPageNumbers: Bool = true,
        showHeaderWithTitle: Bool = false,
        metadataTitle: String = "",
        metadataAuthor: String = "",
        showURLsAsFootnotes: Bool = false
    ) {
        self.paperSize = paperSize
        self.orientation = orientation
        self.marginPreset = marginPreset
        self.customMarginTopInches = customMarginTopInches
        self.customMarginBottomInches = customMarginBottomInches
        self.customMarginLeftInches = customMarginLeftInches
        self.customMarginRightInches = customMarginRightInches
        self.includeTitle = includeTitle
        self.titleSource = titleSource
        self.scaleTablesToFit = scaleTablesToFit
        self.tableScalePercent = min(max(tableScalePercent, 50), 100)
        self.wrapCodeLines = wrapCodeLines
        self.fontSize = fontSize
        self.theme = theme
        self.showPageNumbers = showPageNumbers
        self.showHeaderWithTitle = showHeaderWithTitle
        self.metadataTitle = metadataTitle
        self.metadataAuthor = metadataAuthor
        self.showURLsAsFootnotes = showURLsAsFootnotes
    }

    public var resolvedPaperSize: CGSize {
        let portrait = paperSize.portraitSize
        switch orientation {
        case .portrait: return portrait
        case .landscape: return CGSize(width: portrait.height, height: portrait.width)
        }
    }

    public var resolvedMarginsPoints: (top: CGFloat, bottom: CGFloat, left: CGFloat, right: CGFloat) {
        func clampInchesToPoints(_ inches: Double) -> CGFloat {
            let safe = inches.isFinite ? inches : 1.0
            return CGFloat(min(max(safe * 72.0, 18.0), 216.0))
        }
        if let uniform = marginPreset.uniformInches {
            let pts = clampInchesToPoints(uniform)
            return (pts, pts, pts, pts)
        }
        return (
            clampInchesToPoints(customMarginTopInches),
            clampInchesToPoints(customMarginBottomInches),
            clampInchesToPoints(customMarginLeftInches),
            clampInchesToPoints(customMarginRightInches)
        )
    }
}
