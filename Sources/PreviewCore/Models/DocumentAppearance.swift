import Foundation

/// Settings' choice for one kind of document: light, as macOS is, or dark. The raw values are
/// the ones `PDFPageAppearance` saves, so the PDF row in Settings can use this type too.
public enum DocumentAppearance: String, CaseIterable, Identifiable, Sendable {
    case alwaysLight
    case followSystem
    case alwaysDark

    public static let markdownKey = "markdownAppearance"
    public static let textKey = "textAppearance"
    public static let imageKey = "imageAppearance"

    public var id: Self { self }

    public var title: String {
        switch self {
        case .alwaysLight: "Light"
        case .followSystem: "System"
        case .alwaysDark: "Dark"
        }
    }

    /// What choosing this for EPUB books sets the default theme to.
    public var epubTheme: EPUBTheme {
        switch self {
        case .alwaysLight: .original
        case .followSystem: .auto
        case .alwaysDark: .night
        }
    }

    /// The choice a book theme amounts to.
    public init(epubTheme: EPUBTheme) {
        self = epubTheme == .auto ? .followSystem : epubTheme.palette().isDark ? .alwaysDark : .alwaysLight
    }
}
