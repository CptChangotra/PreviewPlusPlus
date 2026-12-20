import AppKit

/// The sixteen named colours, in the same muted family as the app's code blocks. Text uses the system
/// label colour and there is no background, so the panel's glass shows through.
enum TerminalTheme {
    private static let dark: [UInt32] = [
        0x3B3F47, 0xD98A8A, 0x9DB585, 0xD1B98C, 0x8FB3CC, 0xB7A8D0, 0x8FC1BC, 0xCBCCC6,
        0x7A808A, 0xE8A3A3, 0xB5CC9C, 0xE4CFA4, 0xA9CBE2, 0xCDBFE4, 0xA8D6D1, 0xF2F2EE
    ]
    private static let light: [UInt32] = [
        0x3A3F48, 0xA84850, 0x526E35, 0x7D5F1C, 0x3A6A94, 0x72589A, 0x2F736D, 0x8A8F97,
        0x5F6670, 0xB5434D, 0x47662A, 0x8A6410, 0x2B6196, 0x6B4A9C, 0x22706A, 0x2A2D33
    ]

    static func color(_ color: TerminalColor, isDark: Bool, fallback: NSColor) -> NSColor {
        if let rgb = color.fixedRGB {
            return NSColor(srgbRed: CGFloat(rgb.r) / 255, green: CGFloat(rgb.g) / 255, blue: CGFloat(rgb.b) / 255, alpha: 1)
        }
        guard let index = color.paletteIndex, index < 16 else { return fallback }
        let hex = (isDark ? dark : light)[index]
        return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    static func foreground(isDark: Bool) -> NSColor {
        isDark ? NSColor(srgbRed: 0.86, green: 0.86, blue: 0.85, alpha: 1) : NSColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 1)
    }

    /// What the glass looks like on average, for reversed text and for programs that ask.
    static func background(isDark: Bool) -> NSColor {
        isDark ? NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1) : NSColor(srgbRed: 0.96, green: 0.96, blue: 0.95, alpha: 1)
    }
}

extension NSColor {
    var components8: (r: Int, g: Int, b: Int) {
        let color = usingColorSpace(.sRGB) ?? self
        return (Int(color.redComponent * 255 + 0.5), Int(color.greenComponent * 255 + 0.5), Int(color.blueComponent * 255 + 0.5))
    }
}
