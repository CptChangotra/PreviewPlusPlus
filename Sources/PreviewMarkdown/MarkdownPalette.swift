import AppKit

/// Softened Ayu Mirage colors shared by the editor, rendered blocks and PDF export.
/// Each tone keeps at least 4.5:1 contrast on the surface where it carries text.
enum MarkdownPalette {
    struct Tone: Sendable {
        let light: UInt32
        let dark: UInt32
        let color: NSColor

        init(_ light: UInt32, _ dark: UInt32) {
            self.light = light
            self.dark = dark
            color = NSColor(name: nil) { appearance in
                Self.rgb(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
            }
        }

        func resolved(isDark: Bool) -> NSColor { Self.rgb(isDark ? dark : light) }

        var css: String { String(format: "light-dark(#%06X, #%06X)", light, dark) }

        private static func rgb(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    private static let codeText = Tone(0x3A3F48, 0xCBCCC6)
    private static let codeTones: [CodeTokenKind: Tone] = [
        .comment: Tone(0x646D76, 0x959DA8),
        .string: Tone(0x526E35, 0x9DB585),
        .keyword: Tone(0x9A5526, 0xD0A07C),
        .function: Tone(0x7D5F1C, 0xD1B98C),
        .type: Tone(0x3A6A94, 0x8FB3CC),
        .number: Tone(0x72589A, 0xB7A8D0),
        .property: Tone(0x9C4B53, 0xC99A9C),
        .operatorToken: Tone(0x8F5A3E, 0xC2A08E),
        .punctuation: Tone(0x5F6670, 0x949AA3)
    ]

    static func code(_ kind: CodeTokenKind?) -> Tone {
        kind.flatMap { codeTones[$0] } ?? codeText
    }

    /// The neutral surface behind code and every other block whose source is showing.
    static let surface = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return CodeSyntaxHighlighter.codeBlockBackgroundNSColor(isDarkAppearance: dark)
    }

    static let quoteBar = NSColor(name: nil) { _ in
        NSColor.labelColor.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.6 : 0.26)
    }

    /// The system accent at about half its saturation, adjusted until it reads as body text.
    static let link = NSColor(name: nil) { appearance in
        var accent = NSColor.controlAccentColor
        appearance.performAsCurrentDrawingAppearance {
            accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? accent
        }
        return softened(accent, isDark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    static func softened(_ accent: NSColor, isDark: Bool) -> NSColor {
        guard let rgb = accent.usingColorSpace(.sRGB) else { return accent }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        rgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        let background: CGFloat = isDark ? 0.0130 : 0.925 // Luminance of MarkdownStyle.background.
        saturation *= isDark ? 0.45 : 0.6
        brightness = isDark ? max(0.78, brightness * 0.9) : min(0.72, brightness)
        var result = NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
        for _ in 0..<24 {
            let value = luminance(result)
            if (max(value, background) + 0.05) / (min(value, background) + 0.05) >= 5 { break }
            brightness = isDark ? min(1, brightness + 0.03) : max(0.1, brightness - 0.03)
            if isDark, brightness == 1 { saturation = max(0, saturation - 0.04) }
            result = NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
        }
        return result
    }

    static func luminance(_ color: NSColor) -> CGFloat {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }
}

/// Callout types grouped by signature color. Unknown types read as plain notes.
enum MarkdownCallout: CaseIterable {
    case note, tip, success, question, warning, danger, important, abstract, quote

    init(kind: String) {
        switch kind.lowercased() {
        case "tip", "hint": self = .tip
        case "success", "check", "done": self = .success
        case "question", "help", "faq": self = .question
        case "warning", "attention": self = .warning
        case "danger", "error", "caution", "bug", "failure", "fail", "missing": self = .danger
        case "important", "example": self = .important
        case "abstract", "summary", "tldr": self = .abstract
        case "quote", "cite": self = .quote
        default: self = .note
        }
    }

    var tone: MarkdownPalette.Tone {
        switch self {
        case .note: .init(0x35648E, 0x8FB6D6)
        case .tip, .success: .init(0x4A6A30, 0xA3BF87)
        case .question: .init(0x755812, 0xDCC08A)
        case .warning: .init(0x95501F, 0xDDA67C)
        case .danger: .init(0x9C4148, 0xDB9A9D)
        case .important: .init(0x6D5199, 0xBDAEDB)
        case .abstract: .init(0x2B6C70, 0x8CC3BE)
        case .quote: .init(0x575E68, 0xA7ADB5)
        }
    }

    /// 16 × 16 outline, stroked in the callout color.
    private var outline: String {
        switch self {
        case .note: "M8 14.5A6.5 6.5 0 1 0 8 1.5A6.5 6.5 0 0 0 8 14.5ZM8 7.4V11.2M8 4.8V4.9"
        case .tip: "M5.8 11.2C5.8 9.6 3.6 8.8 3.6 5.9A4.4 4.4 0 0 1 12.4 5.9C12.4 8.8 10.2 9.6 10.2 11.2ZM6.2 13.2H9.8M7 15H9"
        case .success: "M8 14.5A6.5 6.5 0 1 0 8 1.5A6.5 6.5 0 0 0 8 14.5ZM5.2 8.2L7.2 10.2L10.9 6"
        case .question: "M8 14.5A6.5 6.5 0 1 0 8 1.5A6.5 6.5 0 0 0 8 14.5ZM6.2 6.3A1.85 1.85 0 1 1 8 8.3V9.1M8 11.4V11.5"
        case .warning: "M8 2L14.8 13.8H1.2ZM8 6.4V9.6M8 11.7V11.8"
        case .danger: "M5.3 1.5H10.7L14.5 5.3V10.7L10.7 14.5H5.3L1.5 10.7V5.3ZM8 4.8V8.7M8 11.1V11.2"
        case .important: "M2 2.5H14V11.2H8.6L5.4 14V11.2H2ZM8 4.6V7.2M8 9.1V9.2"
        case .abstract: "M3 2H13V14H3ZM5.5 5.2H10.5M5.5 8H10.5M5.5 10.8H8.5"
        case .quote: "M6.4 4.2C4.2 4.8 3 6.4 3 8.8V11.4H6.4V8.2H4.6M13 4.2C10.8 4.8 9.6 6.4 9.6 8.8V11.4H13V8.2H11.2"
        }
    }

    var icon: String { Self.svg(outline, css: "callout-icon") }
    static let foldIcon = svg("M6 3.5L10.5 8L6 12.5", css: "callout-fold")

    private static func svg(_ path: String, css: String) -> String {
        "<svg class=\"\(css)\" viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"\(path)\"/></svg>"
    }
}
