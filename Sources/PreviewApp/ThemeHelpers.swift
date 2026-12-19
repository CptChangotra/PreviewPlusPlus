import AppKit
import PreviewCore
import SwiftUI

enum AppGlassLayout {
    static let windowPadding: CGFloat = 8
    static let islandGap: CGFloat = 8
    static let headerHeight: CGFloat = 42
    static let islandCornerRadius: CGFloat = 14
    static let workspaceIslandShape = RoundedRectangle(cornerRadius: 10, style: .circular)
    static let trafficLightInset = CGPoint(x: 14, y: headerHeight / 2)
}

enum AppSurfaceColors {
    // MARK: - Semantic Liquid Glass & Surface Color Tokens (Light & Dark Mode)
    // Hierarchy:
    // - windowCanvasBackground: neutral canvas behind floating islands
    // - contentIslandBackground / focusedTabFill: seamless join between focused tab & content
    // - unfocusedTabFill: muted, midway between focusedTabFill and sidebarButtonFill
    // - sidebarButtonFill: most muted (used inside glass sidebars & inspector)
    private static let lightWindowCanvasRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.918, 0.916, 0.906)
    private static let darkWindowCanvasRGB:  (r: CGFloat, g: CGFloat, b: CGFloat) = (0.072, 0.074, 0.080)

    static let lightMiddleCanvasRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.992, 0.985, 0.968)
    static let darkMiddleCanvasRGB:  (r: CGFloat, g: CGFloat, b: CGFloat) = (0.132, 0.134, 0.140)

    private static let lightTabTrackRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.886, 0.888, 0.878)
    private static let darkTabTrackRGB:  (r: CGFloat, g: CGFloat, b: CGFloat) = (0.088, 0.090, 0.096)

    private static let lightUnfocusedTabRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.951, 0.948, 0.931)
    private static let darkUnfocusedTabRGB:  (r: CGFloat, g: CGFloat, b: CGFloat) = (0.110, 0.112, 0.118)

    private static let lightUnfocusedTabHoverRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.969, 0.967, 0.951)
    private static let darkUnfocusedTabHoverRGB:  (r: CGFloat, g: CGFloat, b: CGFloat) = (0.121, 0.123, 0.130)

    static let lightSidePanelRGB:    (r: CGFloat, g: CGFloat, b: CGFloat) = (0.963, 0.956, 0.938)
    static let darkSidePanelRGB:     (r: CGFloat, g: CGFloat, b: CGFloat) = (0.112, 0.114, 0.120)

    static let sidebarLabel = Color.primary.opacity(0.68)
    static let sidebarLabelHovered = Color.primary.opacity(0.92)
    static let sidebarMetadata = Color.primary.opacity(0.50)

    static let windowCanvasBackground = NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkWindowCanvasRGB
            : lightWindowCanvasRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }

    static let contentIslandBackground = middleCanvasBackground

    static let middleCanvasBackground = NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkMiddleCanvasRGB
            : lightMiddleCanvasRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }

    static let tabStripTrackBackground = NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkTabTrackRGB
            : lightTabTrackRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }

    static let focusedTabFill = Color(nsColor: contentIslandBackground)

    static let unfocusedTabFill = Color(nsColor: NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkUnfocusedTabRGB
            : lightUnfocusedTabRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    })

    static let unfocusedTabHoverFill = Color(nsColor: NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkUnfocusedTabHoverRGB
            : lightUnfocusedTabHoverRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    })

    static let sidebarButtonFill = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            return isDark
                ? NSColor(calibratedWhite: 0.16, alpha: 1.0)
                : NSColor(calibratedWhite: 0.87, alpha: 1.0)
        }
        return isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.055)
            : NSColor(calibratedWhite: 0.0, alpha: 0.050)
    })

    static let sidebarButtonHoverFill = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.095)
            : NSColor(calibratedWhite: 0.0, alpha: 0.085)
    })

    static let sidePanelBackground = NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkSidePanelRGB
            : lightSidePanelRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }

    static let islandBorderStroke = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let alpha: CGFloat = highContrast ? 0.30 : (isDark ? 0.12 : 0.10)
        return isDark
            ? NSColor(calibratedWhite: 1.0, alpha: alpha)
            : NSColor(calibratedWhite: 0.0, alpha: alpha)
    })

    static let tabOutlineStroke = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let alpha: CGFloat = highContrast ? 0.32 : (isDark ? 0.14 : 0.12)
        return isDark
            ? NSColor(calibratedWhite: 1.0, alpha: alpha)
            : NSColor(calibratedWhite: 0.0, alpha: alpha)
    })
}

struct SearchPaletteOverlay<Content: View>: View {
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            content()
                .frame(maxWidth: SearchPaletteSurface.width)
                .modifier(SearchPaletteSurface())
                .shadow(color: .black.opacity(0.24), radius: 28, y: 12)
                .padding(.horizontal, 12)
                .padding(.top, 76)
        }
    }
}

struct SearchPaletteSurface: ViewModifier {
    static let width: CGFloat = 560
    static let resultsHeight: CGFloat = 320

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Group {
            if reduceTransparency {
                content.background(Color(nsColor: AppSurfaceColors.sidePanelBackground), in: shape)
            } else {
                content.clipShape(shape).glassEffect(.regular, in: shape)
            }
        }
        .overlay {
            shape.strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

extension WorkspaceColor {
    public var swiftUIColor: Color {
        let c = rgb
        return Color(red: c.red, green: c.green, blue: c.blue)
    }
}

extension DocumentTag {
    public var swiftUIColor: Color {
        switch self {
        case .none: .secondary
        case .todo: Color(red: 0.84, green: 0.58, blue: 0.25)
        case .doing: Color(red: 0.30, green: 0.58, blue: 0.82)
        case .done: Color(red: 0.34, green: 0.65, blue: 0.46)
        }
    }
}

/// Monochrome file-type glyphs for compact navigation controls.
struct FileTypeIconView: View {
    let kind: DocumentKind
    let fileExtension: String
    var size: CGFloat = 12
    var isDimmed: Bool = false

    init(kind: DocumentKind, url: URL, size: CGFloat = 12, isDimmed: Bool = false) {
        self.kind = kind
        self.fileExtension = url.pathExtension.lowercased()
        self.size = size
        self.isDimmed = isDimmed
    }

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(Color.primary.opacity(isDimmed ? 0.48 : 0.72))
    }

    private var symbolName: String {
        switch kind {
        case .pdf:
            return "doc.richtext.fill"
        case .markdown:
            return "doc.text.fill"
        case .text:
            return "doc.plaintext.fill"
        case .json:
            return "curlybraces"
        case .epub:
            return "book.closed.fill"
        case .image:
            switch fileExtension {
            case "svg": return "scribble.variable"
            case "gif": return "play.square.fill"
            default: return "photo.fill"
            }
        case .graph:
            return "point.3.connected.trianglepath.dotted"
        case .unsupported:
            switch fileExtension {
            case "swift": return "swift"
            case "json", "yaml", "yml", "xml": return "curlybraces"
            case "csv", "tsv": return "tablecells.fill"
            case "txt", "rtf": return "doc.plaintext.fill"
            default: return "doc.fill"
            }
        }
    }
}

struct FileExtensionBadgeView: View {
    let url: URL

    var body: some View {
        let fileExtension = url.pathExtension.lowercased()
        if !fileExtension.isEmpty {
            Text(fileExtension)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
        }
    }
}

/// Renders compact Apple SF Symbol keycap tokens for modifier keys and single-character triggers.
struct KeycapShortcutView: View {
    let shortcut: String
    var isActive: Bool = false

    nonisolated static func tokens(for shortcut: String) -> [String] {
        let modifiers = shortcut.prefix { "⌘⇧⌥⌃".contains($0) }
        let key = shortcut.dropFirst(modifiers.count)
        let label = key.hasPrefix(" + ") ? key.dropFirst(3) : key
        return modifiers.map(String.init) + (label.isEmpty ? [] : [String(label)])
    }

    var body: some View {
        let tokens = Self.tokens(for: shortcut)
        HStack(spacing: 2) {
            ForEach(tokens.indices, id: \.self) { idx in
                KeycapTokenChip(token: tokens[idx], isActive: isActive)
            }
        }
    }
}

struct KeycapTokenChip: View {
    let token: String
    let isActive: Bool

    var body: some View {
        let fg: Color = isActive ? Color.accentColor : Color.secondary.opacity(0.85)
        let bg: Color = isActive ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.055)
        let border: Color = isActive ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08)

        tokenContent
            .foregroundStyle(fg)
            .frame(minWidth: 14)
            .frame(height: 15)
            .padding(.horizontal, token.count > 1 ? 4 : 2)
            .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(border, lineWidth: 0.5))
    }

    @ViewBuilder
    private var tokenContent: some View {
        switch token {
        case "⌘":
            Image(systemName: "command")
                .font(.system(size: 8.5, weight: .medium))
        case "⇧":
            Image(systemName: "shift")
                .font(.system(size: 8.5, weight: .medium))
        case "⌥":
            Image(systemName: "option")
                .font(.system(size: 8.5, weight: .medium))
        case "⌃":
            Image(systemName: "control")
                .font(.system(size: 8.5, weight: .medium))
        case "⌫":
            Image(systemName: "delete.left")
                .font(.system(size: 8.5, weight: .medium))
        case "cursor":
            Image(systemName: "cursorarrow.click")
                .font(.system(size: 8.5, weight: .medium))
        default:
            Text(token)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
        }
    }
}
