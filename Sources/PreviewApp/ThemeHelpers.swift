import AppKit
import PreviewCore
import PreviewMarkdown
import SwiftUI

enum AppGlassLayout {
    static let windowPadding: CGFloat = 6
    static let islandGap: CGFloat = 6
    static let headerHeight: CGFloat = 34
    static let islandCornerRadius: CGFloat = 14
    static let workspaceIslandShape = RoundedRectangle(cornerRadius: 10, style: .circular)
    /// The pills floating over the top of the document: their margin above, height, and gap below.
    static let toolbarMargin: CGFloat = 8
    static let toolbarInset = toolbarMargin + ToolbarGlassPill.height + 6
    static let trafficLightInset = CGPoint(x: 14, y: headerHeight / 2)
}

enum AppSurfaceColors {
    // MARK: - Semantic Liquid Glass & Surface Color Tokens (Light & Dark Mode)
    // Hierarchy:
    // - windowCanvasBackground: neutral canvas behind floating islands
    // - contentIslandBackground / focusedTabFill: seamless join between focused tab & content
    // - tabStripTrackBackground: neutral grey darker than the content. Only the focused tab is filled,
    //   so it reads as one piece with the document below it
    // - sidebarButtonFill: most muted (used inside glass sidebars & inspector)
    private static let lightWindowCanvasRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.918, 0.916, 0.906)
    private static let darkWindowCanvasRGB:  (r: CGFloat, g: CGFloat, b: CGFloat) = (0.072, 0.074, 0.080)

    private static let lightTabTrackRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.838, 0.837, 0.832)
    private static let darkTabTrackRGB:  (r: CGFloat, g: CGFloat, b: CGFloat) = (0.046, 0.047, 0.051)

    static let lightSidePanelRGB:    (r: CGFloat, g: CGFloat, b: CGFloat) = (0.963, 0.956, 0.938)
    static let darkSidePanelRGB:     (r: CGFloat, g: CGFloat, b: CGFloat) = (0.112, 0.114, 0.120)

    static let sidebarLabel = Color.primary.opacity(0.68)
    static let sidebarLabelHovered = Color.primary.opacity(0.92)
    /// The small buttons beside a panel's title, as strong as the icons in the floating pills.
    static let headerIcon = Color.primary.opacity(0.8)
    static let sidebarMetadata = Color.primary.opacity(0.50)

    static let windowCanvasBackground = NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkWindowCanvasRGB
            : lightWindowCanvasRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }

    static let contentIslandBackground = middleCanvasBackground

    static let middleCanvasBackground = MarkdownStyle.background

    static let tabStripTrackBackground = NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkTabTrackRGB
            : lightTabTrackRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }

    static let focusedTabFill = Color(nsColor: contentIslandBackground)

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

    static let islandBorderStroke = ToolbarGlassPill.hairline

    /// The line along the bottom of the tab strip, which rises around the focused tab. It is opaque so it keeps the
    /// same grey over the dark strip as over the document; a translucent one fades there.
    static let tabOutlineStroke = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        return NSColor(calibratedWhite: isDark ? (highContrast ? 0.50 : 0.30) : (highContrast ? 0.50 : 0.74), alpha: 1)
    })

    /// Laid over glass, which a `Glass` tint can only lighten in dark mode. The tab strip has just enough to keep the
    /// focused tab apart; the full-screen bar lies over the document and needs more to stay readable.
    static func tabStripShade(isFullScreen: Bool, isInactive: Bool) -> Color {
        // Glass turns lighter in an inactive window, in dark mode lighter than the focused tab.
        if isFullScreen { fullScreenBarShade } else { Color(nsColor: tabStripTrackBackground).opacity(isInactive ? 0.6 : 0.25) }
    }
    static let fullScreenBarShade = Color(nsColor: tabStripTrackBackground).opacity(0.75)
}

struct SearchPaletteOverlay<Content: View>: View {
    var width = SearchPaletteSurface.width
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            content()
                .frame(maxWidth: width)
                .modifier(SearchPaletteSurface())
                .shadow(color: .black.opacity(0.24), radius: 28, y: 12)
                .padding(.horizontal, 12)
                .padding(.top, 76)
        }
    }
}

/// A key and what it does, for the bottom row of a palette.
struct PaletteHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.caption2.monospaced().weight(.medium))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .fixedSize()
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

/// File-type glyphs for compact navigation controls: monochrome unless given a tint.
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
        case .pdf, .rtf:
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
        case .translation:
            return "translate"
        case .unsupported:
            switch fileExtension {
            case "swift": return "swift"
            case "json", "yaml", "yml", "xml": return "curlybraces"
            case "csv", "tsv": return "tablecells.fill"
            case "txt": return "doc.plaintext.fill"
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
        // Keys pressed one after the other, such as Vim's "G G", get a cap each.
        let sequence = label.split(separator: " ").map(String.init)
        if sequence.count > 1, sequence.allSatisfy({ $0.count == 1 }) { return modifiers.map(String.init) + sequence }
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

    @Environment(\.chromeTint) private var chromeTint

    var body: some View {
        let fg: Color = isActive ? chromeTint.readableLabel : Color.secondary.opacity(0.85)
        let bg: Color = isActive ? chromeTint.opacity(0.16) : Color.primary.opacity(0.055)
        let border: Color = isActive ? chromeTint.opacity(0.35) : Color.primary.opacity(0.08)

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

/// The Settings choices for Markdown, text and image documents, read live by every view that shows one.
struct DocumentAppearanceChoices: DynamicProperty {
    @AppStorage(DocumentAppearance.markdownKey) private var markdown = DocumentAppearance.followSystem
    @AppStorage(DocumentAppearance.textKey) private var text = DocumentAppearance.followSystem
    @AppStorage(DocumentAppearance.imageKey) private var image = DocumentAppearance.followSystem

    /// A translation looks like the document it is of.
    func colorScheme(for tab: TabState?) -> ColorScheme? {
        guard tab?.kind == .translation else { return colorScheme(for: tab?.kind) }
        return colorScheme(for: tab?.translatedPath.map { DocumentKind.detect(for: URL(fileURLWithPath: $0)) })
    }

    /// The light or dark a document of this kind is fixed to. Nil follows macOS. PDF pages and
    /// EPUB themes are chosen elsewhere.
    func colorScheme(for kind: DocumentKind?) -> ColorScheme? {
        let choice: DocumentAppearance = switch kind {
        case .markdown: markdown
        case .text, .rtf, .json: text
        case .image: image
        default: .followSystem
        }
        return switch choice {
        case .alwaysLight: .light
        case .alwaysDark: .dark
        case .followSystem: nil
        }
    }
}

extension View {
    /// Shows a document in a fixed light or dark, on a sheet of the same. This reaches the AppKit
    /// text and web views inside, which take their colours from it. Nil leaves the view as it is.
    ///
    /// The document gets a glass container of its own: the window's container draws all the glass
    /// inside it in the window's light or dark, which would leave the pills unreadable.
    func documentColorScheme(_ fixed: ColorScheme?) -> some View {
        GlassEffectContainer(spacing: AppGlassLayout.islandGap) { self }
        .background {
            if fixed != nil {
                Color(nsColor: AppSurfaceColors.contentIslandBackground)
            }
        }
        .transformEnvironment(\.colorScheme) { scheme in
            if let fixed { scheme = fixed }
        }
    }
}
