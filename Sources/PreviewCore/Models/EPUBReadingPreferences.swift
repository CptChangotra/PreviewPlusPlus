import Foundation

/// Curated EPUB reading themes inspired by Apple Books with independent palettes.
public enum EPUBTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case original
    case quiet
    case paper
    case bold
    case calm
    case focus
    case night
    case midnight
    case auto

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: "Original"
        case .quiet: "Quiet"
        case .paper: "Paper"
        case .bold: "Bold"
        case .calm: "Calm"
        case .focus: "Focus"
        case .night: "Night"
        case .midnight: "Midnight"
        case .auto: "Auto"
        }
    }

    /// Concrete theme after resolving `.auto` against macOS system appearance.
    public func resolvedTheme(isSystemDark: Bool) -> EPUBTheme {
        guard self == .auto else { return self }
        return isSystemDark ? .night : .original
    }

    public func palette(isSystemDark: Bool = false) -> EPUBThemePalette {
        let resolved = resolvedTheme(isSystemDark: isSystemDark)
        switch resolved {
        case .original, .auto:
            return EPUBThemePalette(
                backgroundHex: "#FFFFFF",
                surfaceHex: "#F5F5F7",
                cardBorderHex: "#D8D8DC",
                textHex: "#111111",
                mutedHex: "#5C5C60",
                linkHex: "#0066CC",
                highlightHex: "#FFF08A",
                highlightTextHex: "#111111",
                selectionHex: "rgba(0, 102, 204, 0.22)",
                swatchColorHex: "#FFFFFF",
                isDark: false,
                usesBoldWeight: false,
                usesFocusDimming: false,
                defaultFont: .original
            )
        case .quiet:
            return EPUBThemePalette(
                backgroundHex: "#ECEEEF",
                surfaceHex: "#E2E5E7",
                cardBorderHex: "#CFD4D8",
                textHex: "#2D3339",
                mutedHex: "#5C646C",
                linkHex: "#2F5B7A",
                highlightHex: "#D6E5C0",
                highlightTextHex: "#1C2226",
                selectionHex: "rgba(47, 91, 122, 0.22)",
                swatchColorHex: "#E6E9EB",
                isDark: false,
                usesBoldWeight: false,
                usesFocusDimming: false,
                defaultFont: .system
            )
        case .paper:
            return EPUBThemePalette(
                backgroundHex: "#FAF6EE",
                surfaceHex: "#F2ECE0",
                cardBorderHex: "#DFD6C7",
                textHex: "#2E2418",
                mutedHex: "#665745",
                linkHex: "#7A4824",
                highlightHex: "#FBE49B",
                highlightTextHex: "#261D12",
                selectionHex: "rgba(122, 72, 36, 0.20)",
                swatchColorHex: "#F7F1E3",
                isDark: false,
                usesBoldWeight: false,
                usesFocusDimming: false,
                defaultFont: .newYork
            )
        case .bold:
            return EPUBThemePalette(
                backgroundHex: "#FFFFFF",
                surfaceHex: "#F0F0F4",
                cardBorderHex: "#B8B8C2",
                textHex: "#000000",
                mutedHex: "#3A3A40",
                linkHex: "#004499",
                highlightHex: "#FFE042",
                highlightTextHex: "#000000",
                selectionHex: "rgba(0, 68, 153, 0.24)",
                swatchColorHex: "#F7F7FA",
                isDark: false,
                usesBoldWeight: true,
                usesFocusDimming: false,
                defaultFont: .system
            )
        case .calm:
            return EPUBThemePalette(
                backgroundHex: "#F3E7CE",
                surfaceHex: "#E9DAC0",
                cardBorderHex: "#D3C0A0",
                textHex: "#3C2F21",
                mutedHex: "#65533E",
                linkHex: "#754822",
                highlightHex: "#E5CA78",
                highlightTextHex: "#241A10",
                selectionHex: "rgba(117, 72, 34, 0.22)",
                swatchColorHex: "#EFE0C2",
                isDark: false,
                usesBoldWeight: false,
                usesFocusDimming: false,
                defaultFont: .georgia
            )
        case .focus:
            return EPUBThemePalette(
                backgroundHex: "#F7F8FA",
                surfaceHex: "#EEF1F5",
                cardBorderHex: "#D4DBE3",
                textHex: "#1F242B",
                mutedHex: "#55606E",
                linkHex: "#245C94",
                highlightHex: "#CCE5FF",
                highlightTextHex: "#12202E",
                selectionHex: "rgba(36, 92, 148, 0.22)",
                swatchColorHex: "#EEF2F7",
                isDark: false,
                usesBoldWeight: false,
                usesFocusDimming: true,
                defaultFont: .sfPro
            )
        case .night:
            return EPUBThemePalette(
                backgroundHex: "#1E1E1E",
                surfaceHex: "#28282A",
                cardBorderHex: "#3E3E43",
                textHex: "#E5E5EA",
                mutedHex: "#A4A4AE",
                linkHex: "#72B8FF",
                highlightHex: "#4D3D0F",
                highlightTextHex: "#FFF4C4",
                selectionHex: "rgba(114, 184, 255, 0.28)",
                swatchColorHex: "#222223",
                isDark: true,
                usesBoldWeight: false,
                usesFocusDimming: false,
                defaultFont: .system
            )
        case .midnight:
            return EPUBThemePalette(
                backgroundHex: "#0E1A2B",
                surfaceHex: "#16263D",
                cardBorderHex: "#2A4163",
                textHex: "#DCE6F5",
                mutedHex: "#96ABC9",
                linkHex: "#7DC6FF",
                highlightHex: "#4C3E14",
                highlightTextHex: "#FFF3C4",
                selectionHex: "rgba(125, 198, 255, 0.28)",
                swatchColorHex: "#13233A",
                isDark: true,
                usesBoldWeight: false,
                usesFocusDimming: false,
                defaultFont: .system
            )
        }
    }

    /// Computes WCAG 2.1 relative-luminance contrast ratio between two `#RRGGBB` hex colors.
    public static func contrastRatio(hex1: String, hex2: String) -> Double {
        let l1 = relativeLuminance(hex: hex1)
        let l2 = relativeLuminance(hex: hex2)
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private static func relativeLuminance(hex: String) -> Double {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return 0 }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        func linearize(_ c: Double) -> Double {
            c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }
}

public struct EPUBThemePalette: Equatable, Sendable {
    public let backgroundHex: String
    public let surfaceHex: String
    public let cardBorderHex: String
    public let textHex: String
    public let mutedHex: String
    public let linkHex: String
    public let highlightHex: String
    public let highlightTextHex: String
    public let selectionHex: String
    public let swatchColorHex: String
    public let isDark: Bool
    public let usesBoldWeight: Bool
    public let usesFocusDimming: Bool
    public let defaultFont: EPUBFontFamily
}

public enum EPUBFontFamily: String, Codable, CaseIterable, Identifiable, Sendable {
    case original
    case system
    case newYork
    case sfPro
    case georgia
    case palatino
    case athelas

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: "Original"
        case .system: "System"
        case .newYork: "New York"
        case .sfPro: "SF Pro"
        case .georgia: "Georgia"
        case .palatino: "Palatino"
        case .athelas: "Athelas"
        }
    }

    public var cssFontFamily: String? {
        switch self {
        case .original: nil
        case .system: "-apple-system, BlinkMacSystemFont, sans-serif"
        case .newYork: "ui-serif, \"New York\", Georgia, serif"
        case .sfPro: "\"SF Pro Text\", -apple-system, sans-serif"
        case .georgia: "Georgia, ui-serif, serif"
        case .palatino: "Palatino, \"Palatino Linotype\", ui-serif, serif"
        case .athelas: "Athelas, Georgia, ui-serif, serif"
        }
    }
}

public enum EPUBLineSpacingPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case tight
    case normal
    case loose

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tight: "Tight"
        case .normal: "Normal"
        case .loose: "Loose"
        }
    }

    public var value: Double {
        switch self {
        case .tight: 1.3
        case .normal: 1.6
        case .loose: 1.95
        }
    }
}

public enum EPUBMarginPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case narrow
    case normal
    case wide

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .narrow: "Narrow"
        case .normal: "Normal"
        case .wide: "Wide"
        }
    }

    public var horizontalPaddingPoints: Double {
        switch self {
        case .narrow: 20
        case .normal: 36
        case .wide: 56
        }
    }
}

/// Appearance settings for EPUB reading (global default or per-book override).
public struct EPUBAppearanceSettings: Codable, Equatable, Sendable {
    public static let `default` = EPUBAppearanceSettings()

    public var theme: EPUBTheme
    public var fontFamily: EPUBFontFamily
    public var fontSizePoints: Double
    public var lineSpacing: Double
    public var marginPreset: EPUBMarginPreset
    public var justified: Bool
    public var hyphenation: Bool
    public var useBookStyles: Bool
    public var showCoverAlone: Bool

    public init(
        theme: EPUBTheme = .auto,
        fontFamily: EPUBFontFamily = .original,
        fontSizePoints: Double = 16,
        lineSpacing: Double = 1.6,
        marginPreset: EPUBMarginPreset = .normal,
        justified: Bool = false,
        hyphenation: Bool = true,
        useBookStyles: Bool = false,
        showCoverAlone: Bool = true
    ) {
        self.theme = theme
        self.fontFamily = fontFamily
        self.fontSizePoints = min(max(fontSizePoints, 9), 36)
        self.lineSpacing = min(max(lineSpacing, 1.15), 2.4)
        self.marginPreset = marginPreset
        self.justified = justified
        self.hyphenation = hyphenation
        self.useBookStyles = useBookStyles
        self.showCoverAlone = showCoverAlone
    }

    public mutating func selectTheme(_ theme: EPUBTheme) {
        self.theme = theme
        self.useBookStyles = (theme == .original)
    }
}

/// Per-book persisted reading state (chapter, scroll pixel/ratio, CFI position, display mode, zoom, and appearance overrides).
public struct EPUBBookState: Codable, Equatable, Sendable {
    public var displayMode: DefaultPDFDisplayMode?
    public var zoomScale: Double?
    public var chapterIndex: Int
    public var cfi: String?
    public var scrollOffsetY: Double?
    public var scrollRatio: Double?
    public var bookTitle: String?
    public var lastOpenedAt: Date?
    public var appearanceOverride: EPUBAppearanceSettings?
    public var showCoverAlone: Bool?

    public init(
        displayMode: DefaultPDFDisplayMode? = nil,
        zoomScale: Double? = nil,
        chapterIndex: Int = 0,
        cfi: String? = nil,
        scrollOffsetY: Double? = nil,
        scrollRatio: Double? = nil,
        bookTitle: String? = nil,
        lastOpenedAt: Date? = nil,
        appearanceOverride: EPUBAppearanceSettings? = nil,
        showCoverAlone: Bool? = nil
    ) {
        self.displayMode = displayMode
        self.zoomScale = zoomScale
        self.chapterIndex = chapterIndex
        self.cfi = cfi
        self.scrollOffsetY = scrollOffsetY
        self.scrollRatio = scrollRatio
        self.bookTitle = bookTitle
        self.lastOpenedAt = lastOpenedAt
        self.appearanceOverride = appearanceOverride
        self.showCoverAlone = showCoverAlone
    }
}

public struct RecentIndependentFile: Identifiable, Codable, Equatable, Sendable {
    public var id: String { filePath }
    public let filePath: String
    public let title: String
    public let kind: DocumentKind
    public var lastOpenedAt: Date

    public init(filePath: String, title: String, kind: DocumentKind, lastOpenedAt: Date = Date()) {
        self.filePath = filePath
        self.title = title
        self.kind = kind
        self.lastOpenedAt = lastOpenedAt
    }
}

public struct RecentEPUBBook: Identifiable, Codable, Equatable, Sendable {
    public var id: String { filePath }
    public let filePath: String
    public let title: String
    public let chapterIndex: Int
    public let scrollRatio: Double?
    public let lastOpenedAt: Date

    public init(
        filePath: String,
        title: String,
        chapterIndex: Int,
        scrollRatio: Double? = nil,
        lastOpenedAt: Date = Date()
    ) {
        self.filePath = filePath
        self.title = title
        self.chapterIndex = chapterIndex
        self.scrollRatio = scrollRatio
        self.lastOpenedAt = lastOpenedAt
    }
}
