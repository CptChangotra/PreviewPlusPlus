import PDFKit

public enum PDFInteractionMode: String, Sendable {
    case browse
    case highlight
    case underline
    case strikeOut
    case ink
    case rectangle
    case ellipse
    case line
    case arrow
    case eraseInk
    case redact
    case stickyNote
    case freeText
    case placeSignature
    case placeImage

    public var markupSubtype: PDFAnnotationSubtype? {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strikeOut: .strikeOut
        default: nil
        }
    }

    public var shape: PDFShape? { self == .redact ? .rectangle : PDFShape(rawValue: rawValue) }

    public var displayLabel: String {
        switch self {
        case .browse: "Browse"
        case .highlight: "Highlight Armed — select text"
        case .underline: "Underline Armed — select text"
        case .strikeOut: "Strikethrough Armed — select text"
        case .ink: "Freehand Ink"
        case .rectangle, .ellipse, .line, .arrow: shape?.title ?? rawValue
        case .eraseInk: "Annotation Eraser"
        case .redact: "Mark Redaction"
        case .stickyNote: "Sticky Note — click page"
        case .freeText: "Text Box — click page"
        case .placeSignature: "Signature — click page"
        case .placeImage: "Insert Image — click page"
        }
    }
}
