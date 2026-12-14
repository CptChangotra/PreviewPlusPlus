import AppKit
import Foundation
import PDFKit
import PreviewCore

public enum PDFEngineError: Error, LocalizedError, Sendable {
    case unreadableDocument(URL)
    case lockedDocument(URL)
    case invalidPageIndex(Int)
    case failedToRenderPage
    case failedToWriteDocument(URL)
    case encryptedWriteUnsupported

    public var errorDescription: String? {
        switch self {
        case .unreadableDocument(let url): "Could not open PDF at \(url.lastPathComponent)."
        case .lockedDocument(let url): "Could not open \(url.lastPathComponent) because it is password-protected."
        case .invalidPageIndex(let index): "Invalid PDF page index: \(index)."
        case .failedToRenderPage: "Failed to render PDF page."
        case .failedToWriteDocument(let url): "Failed to save PDF to \(url.lastPathComponent)."
        case .encryptedWriteUnsupported: "Saving this PDF would remove its encryption."
        }
    }
}

public enum PDFBlankPageStyle: String, CaseIterable, Sendable, Identifiable {
    case blank
    case ruled
    case grid

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .blank: "Blank Page"
        case .ruled: "Ruled Notes"
        case .grid: "Grid Paper"
        }
    }
}

public enum PDFShape: String, CaseIterable, Sendable {
    case rectangle, ellipse, line, arrow

    public var title: String { rawValue.capitalized }

    func constrainedEnd(from start: CGPoint, to end: CGPoint, constrain: Bool) -> CGPoint {
        guard constrain else { return end }
        let dx = end.x - start.x, dy = end.y - start.y
        switch self {
        case .rectangle, .ellipse:
            let size = min(abs(dx), abs(dy))
            return CGPoint(x: start.x + (dx < 0 ? -size : size), y: start.y + (dy < 0 ? -size : size))
        case .line, .arrow:
            let radians = CGFloat.pi / 4
            let angle = (atan2(dy, dx) / radians).rounded() * radians
            let length = hypot(dx, dy)
            return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        }
    }

    var subtype: PDFAnnotationSubtype {
        switch self {
        case .rectangle: .square
        case .ellipse: .circle
        case .line, .arrow: .line
        }
    }
}

public enum PDFHighlightColor: String, CaseIterable, Sendable, Identifiable {
    case yellow
    case green
    case blue
    case pink

    public var id: String { rawValue }

    public var displayName: String { rawValue.capitalized }

    public var nsColor: NSColor {
        switch self {
        case .yellow: NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.35, alpha: 0.55)
        case .green: NSColor(calibratedRed: 0.52, green: 0.87, blue: 0.58, alpha: 0.45)
        case .blue: NSColor(calibratedRed: 0.45, green: 0.74, blue: 0.98, alpha: 0.45)
        case .pink: NSColor(calibratedRed: 0.96, green: 0.55, blue: 0.68, alpha: 0.45)
        }
    }

    /// Vivid opaque color used for cursor badges, ink strokes, sticky notes, underlines, and strikethroughs.
    public var solidNSColor: NSColor {
        switch self {
        case .yellow: NSColor(calibratedRed: 0.96, green: 0.82, blue: 0.16, alpha: 0.96)
        case .green: NSColor(calibratedRed: 0.25, green: 0.76, blue: 0.40, alpha: 0.96)
        case .blue: NSColor(calibratedRed: 0.22, green: 0.58, blue: 0.96, alpha: 0.96)
        case .pink: NSColor(calibratedRed: 0.92, green: 0.34, blue: 0.56, alpha: 0.96)
        }
    }

    public func stepped(by delta: Int) -> PDFHighlightColor {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .yellow }
        let count = all.count
        let next = ((idx + delta) % count + count) % count
        return all[next]
    }
}

public struct PDFAnnotationEntry: Identifiable {
    public let id: ObjectIdentifier
    public let pageIndex: Int
    public let kindLabel: String
    public let symbolName: String
    public let excerpt: String
    public let color: NSColor
    public let annotation: PDFAnnotation

    public init(
        pageIndex: Int,
        kindLabel: String,
        symbolName: String,
        excerpt: String,
        color: NSColor,
        annotation: PDFAnnotation
    ) {
        self.id = ObjectIdentifier(annotation)
        self.pageIndex = pageIndex
        self.kindLabel = kindLabel
        self.symbolName = symbolName
        self.excerpt = excerpt
        self.color = color
        self.annotation = annotation
    }
}
