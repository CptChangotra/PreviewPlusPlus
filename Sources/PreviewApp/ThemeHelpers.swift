import AppKit
import PreviewCore
import SwiftUI

enum AppSurfaceColors {
    // MARK: - Tunable Surface Shades (Light & Dark Mode RGB: 0.0 ... 1.0)
    // Tabs panel empty space + middle PDF/workspace canvas share the exact same shade.
    // Side panels sit just one subtle step lighter (~ +0.025 to +0.03) above them.
    // VS Code Dark 2026 (Dark Modern) inspired shades:
    // Tabs panel empty space + middle PDF/workspace canvas = #181818 (0.094)
    // Side panels = #1F1F1F (0.122), one subtle step lighter
    static let lightMiddleCanvasRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.880, 0.880, 0.886)
    static let lightSidePanelRGB:    (r: CGFloat, g: CGFloat, b: CGFloat) = (0.908, 0.908, 0.913)

    static let darkMiddleCanvasRGB:  (r: CGFloat, g: CGFloat, b: CGFloat) = (0.094, 0.094, 0.096)
    static let darkSidePanelRGB:     (r: CGFloat, g: CGFloat, b: CGFloat) = (0.122, 0.122, 0.126)

    static let middleCanvasBackground = NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkMiddleCanvasRGB
            : lightMiddleCanvasRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }

    static let sidePanelBackground = NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? darkSidePanelRGB
            : lightSidePanelRGB
        return NSColor(calibratedRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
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

/// VS Code-inspired distinct file-type icon and accent color per file extension / DocumentKind.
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

    init(kind: DocumentKind, fileName: String, size: CGFloat = 12, isDimmed: Bool = false) {
        self.kind = kind
        self.fileExtension = (fileName as NSString).pathExtension.lowercased()
        self.size = size
        self.isDimmed = isDimmed
    }

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(iconColor.opacity(isDimmed ? 0.72 : 1.0))
    }

    private var symbolName: String {
        switch kind {
        case .pdf:
            return "doc.richtext.fill"
        case .markdown:
            return "doc.text.fill"
        case .epub:
            return "book.closed.fill"
        case .image:
            switch fileExtension {
            case "svg": return "scribble.variable"
            case "gif": return "play.square.fill"
            default: return "photo.fill"
            }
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

    private var iconColor: Color {
        switch kind {
        case .pdf:
            return Color(red: 0.89, green: 0.32, blue: 0.28)
        case .markdown:
            return Color(red: 0.25, green: 0.62, blue: 0.96)
        case .epub:
            return Color(red: 0.62, green: 0.42, blue: 0.88)
        case .image:
            return Color(red: 0.24, green: 0.70, blue: 0.44)
        case .unsupported:
            switch fileExtension {
            case "swift": return Color(red: 0.94, green: 0.42, blue: 0.22)
            case "json", "yaml", "yml": return Color(red: 0.86, green: 0.68, blue: 0.20)
            case "csv", "tsv": return Color(red: 0.25, green: 0.72, blue: 0.56)
            default: return .secondary
            }
        }
    }
}

/// Renders compact Apple SF Symbol keycap tokens for modifier keys and single-character triggers.
struct KeycapShortcutView: View {
    let shortcut: String
    var isActive: Bool = false

    private var tokens: [String] {
        shortcut.map { String($0) }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tokens.indices, id: \.self) { idx in
                KeycapTokenChip(token: tokens[idx], isActive: isActive)
            }
        }
    }
}

private struct KeycapTokenChip: View {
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
            .padding(.horizontal, 2)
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
        default:
            Text(token)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
        }
    }
}
