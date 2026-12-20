import AppKit

public struct MarkdownStyle: Equatable, Sendable {
    /// The sheet behind every document. The toolbar row and the focused tab share it, so the three read as one piece.
    public static let background = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // #1E1E1E, the same as dark PDF paper, so pages and what surrounds them are one shade.
            ? NSColor(srgbRed: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1)
            : NSColor(srgbRed: 0.970, green: 0.964, blue: 0.949, alpha: 1)
    }
    public static let sizeKey = "markdown.size"
    public static let defaultSize = 16.0
    public static let sizeRange = 12.0...24.0

    public static func zoomPercent(forSize size: Double) -> Int {
        Int((min(sizeRange.upperBound, max(sizeRange.lowerBound, size)) / defaultSize * 100).rounded())
    }

    static let headingScale = [2.0, 1.6, 1.37, 1.25, 1.12, 1.12]
    let size: CGFloat
    let readableWidth: CGFloat
    let family: String
    let strictBreaks: Bool
    let spelling: Bool
    let lineNumbers: MarkdownLineNumbers
    let vim: Bool

    init(defaults: UserDefaults = .standard) {
        size = min(Self.sizeRange.upperBound, max(Self.sizeRange.lowerBound, defaults.object(forKey: Self.sizeKey) as? Double ?? Self.defaultSize))
        readableWidth = min(1100, max(480, defaults.object(forKey: "markdown.width") as? Double ?? 700))
        family = defaults.string(forKey: "markdown.family") ?? "System"
        strictBreaks = defaults.bool(forKey: "markdown.strictBreaks")
        spelling = defaults.bool(forKey: "markdown.spelling")
        lineNumbers = MarkdownLineNumbers(defaults: defaults)
        vim = defaults.bool(forKey: "markdown.vim")
    }

    var font: NSFont {
        let system = NSFont.systemFont(ofSize: size)
        switch family {
        case "Monospace": return .monospacedSystemFont(ofSize: size, weight: .regular)
        case "New York": return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        default: return system
        }
    }

    // WebKit can resolve the CSS accent keyword to blue even when the
    // window uses a different system accent. Capture both appearances in AppKit,
    // using the same softened accent as the editor's links.
    @MainActor static var webAccent: String {
        func rgb(_ name: NSAppearance.Name) -> String {
            var result = "-apple-system-control-accent"
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                guard let color = MarkdownPalette.link.usingColorSpace(.sRGB) else { return }
                let values = [color.redComponent, color.greenComponent, color.blueComponent]
                    .map { String(Int(($0 * 255).rounded())) }
                result = "rgb(" + values.joined(separator: ",") + ")"
            }
            return result
        }
        return "light-dark(\(rgb(.aqua)), \(rgb(.darkAqua)))"
    }

    var cssFamily: String {
        switch family {
        case "Monospace": "ui-monospace, monospace"
        case "New York": "ui-serif, serif"
        default: "-apple-system, system-ui, sans-serif"
        }
    }
}
