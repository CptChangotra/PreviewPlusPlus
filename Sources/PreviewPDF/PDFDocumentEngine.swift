import AppKit
import Foundation
import PDFKit
import PreviewCore

public enum PDFEngineError: Error, LocalizedError, Sendable {
    case unreadableDocument(URL)
    case invalidPageIndex(Int)
    case failedToRenderPage
    case failedToWriteDocument(URL)
    case encryptedWriteUnsupported

    public var errorDescription: String? {
        switch self {
        case .unreadableDocument(let url): "Could not open PDF at \(url.lastPathComponent)."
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

public enum PDFFontFamily: String, CaseIterable, Codable, Sendable, Identifiable {
    case sans
    case serif
    case mono
    case rounded

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sans: "Sans"
        case .serif: "Serif"
        case .mono: "Mono"
        case .rounded: "Rounded"
        }
    }
}

public enum PDFTextColorOption: String, CaseIterable, Codable, Sendable, Identifiable {
    case black
    case gray
    case blue
    case green
    case red
    case purple
    case orange

    public var id: String { rawValue }

    public var displayName: String { rawValue.capitalized }

    public var nsColor: NSColor {
        switch self {
        case .black: NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.15, alpha: 1.0)
        case .gray: NSColor(calibratedRed: 0.40, green: 0.43, blue: 0.48, alpha: 1.0)
        case .blue: NSColor(calibratedRed: 0.16, green: 0.42, blue: 0.78, alpha: 1.0)
        case .green: NSColor(calibratedRed: 0.16, green: 0.52, blue: 0.32, alpha: 1.0)
        case .red: NSColor(calibratedRed: 0.76, green: 0.22, blue: 0.26, alpha: 1.0)
        case .purple: NSColor(calibratedRed: 0.48, green: 0.28, blue: 0.72, alpha: 1.0)
        case .orange: NSColor(calibratedRed: 0.80, green: 0.42, blue: 0.14, alpha: 1.0)
        }
    }
}

public struct PDFFreeTextStyle: Equatable, Codable, Sendable {
    public static let textContainerInsetX: CGFloat = 7
    public static let textContainerInsetY: CGFloat = 3
    public static let lineFragmentPadding: CGFloat = 2
    public static let horizontalTextPadding = 2 * textContainerInsetX + 2 * lineFragmentPadding
    public static let verticalTextPadding = 2 * textContainerInsetY

    public var fontFamily: PDFFontFamily
    public var fontSize: CGFloat
    public var isBold: Bool
    public var isItalic: Bool
    private var alignmentValue: Int
    public var alignment: NSTextAlignment {
        get { NSTextAlignment(rawValue: alignmentValue) ?? .left }
        set { alignmentValue = newValue.rawValue }
    }
    public var textColor: PDFTextColorOption
    public var hasBackgroundFill: Bool
    public var backgroundColor: PDFTextColorOption?
    public var borderWidth: CGFloat

    public init(
        fontFamily: PDFFontFamily = .sans,
        fontSize: CGFloat = 15,
        isBold: Bool = false,
        isItalic: Bool = false,
        alignment: NSTextAlignment = .left,
        textColor: PDFTextColorOption = .black,
        hasBackgroundFill: Bool = false,
        backgroundColor: PDFTextColorOption? = nil,
        borderWidth: CGFloat = 0
    ) {
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.alignmentValue = alignment.rawValue
        self.textColor = textColor
        self.hasBackgroundFill = hasBackgroundFill
        self.backgroundColor = backgroundColor
        self.borderWidth = borderWidth
    }

    public func buildNSFont(scale: CGFloat = 1.0) -> NSFont {
        let effectiveSize = max(6, fontSize * scale)
        switch fontFamily {
        case .sans:
            let name = switch (isBold, isItalic) {
            case (false, false): "HelveticaNeue"
            case (true, false): "HelveticaNeue-Bold"
            case (false, true): "HelveticaNeue-Italic"
            case (true, true): "HelveticaNeue-BoldItalic"
            }
            if let font = NSFont(name: name, size: effectiveSize) {
                return font
            }
            return NSFont.systemFont(ofSize: effectiveSize, weight: isBold ? .bold : .regular)

        case .serif:
            let name = switch (isBold, isItalic) {
            case (false, false): "Georgia"
            case (true, false): "Georgia-Bold"
            case (false, true): "Georgia-Italic"
            case (true, true): "Georgia-BoldItalic"
            }
            if let font = NSFont(name: name, size: effectiveSize) {
                return font
            }
            return NSFont.systemFont(ofSize: effectiveSize, weight: isBold ? .bold : .regular)

        case .mono:
            let name = switch (isBold, isItalic) {
            case (false, false): "Menlo-Regular"
            case (true, false): "Menlo-Bold"
            case (false, true): "Menlo-Italic"
            case (true, true): "Menlo-BoldItalic"
            }
            if let font = NSFont(name: name, size: effectiveSize) {
                return font
            }
            return NSFont.monospacedSystemFont(ofSize: effectiveSize, weight: isBold ? .bold : .regular)

        case .rounded:
            let base = NSFont.systemFont(ofSize: effectiveSize, weight: isBold ? .bold : .regular)
            var descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
            if isItalic {
                descriptor = descriptor.withMatrix(AffineTransform(m11: 1, m12: 0, m21: 0.21, m22: 1, tX: 0, tY: 0))
            }
            return NSFont(descriptor: descriptor, size: effectiveSize) ?? base
        }
    }

    private static let manualTextSizeKey = PDFAnnotationKey(rawValue: "/PreviewPPManualTextSize")

    public static func isManuallySized(_ annotation: PDFAnnotation) -> Bool {
        (annotation.value(forAnnotationKey: manualTextSizeKey) as? NSNumber)?.boolValue == true
    }

    public static func setManuallySized(_ isManual: Bool, for annotation: PDFAnnotation) {
        if isManual {
            annotation.setValue(NSNumber(value: true), forAnnotationKey: manualTextSizeKey)
        } else {
            annotation.removeValue(forAnnotationKey: manualTextSizeKey)
        }
    }

    public var fillColor: NSColor {
        guard hasBackgroundFill else { return .clear }
        return backgroundColor?.nsColor.blended(withFraction: 0.83, of: .white)
            ?? NSColor(calibratedRed: 0.99, green: 0.98, blue: 0.93, alpha: 0.94)
    }

    public func apply(to annotation: PDFAnnotation, text: String, pageBounds: CGRect? = nil) {
        let font = buildNSFont()
        annotation.removeValue(forAnnotationKey: .appearanceDictionary)
        annotation.contents = text
        annotation.font = font
        annotation.fontColor = textColor.nsColor
        annotation.alignment = alignment
        annotation.color = fillColor
        let border = PDFBorder()
        border.lineWidth = borderWidth
        annotation.border = border

        Self.sizeAnnotation(annotation, text: text, font: font, pageBounds: pageBounds)
    }

    public static func sizeAnnotation(
        _ annotation: PDFAnnotation, text: String, font: NSFont, pageBounds explicitBounds: CGRect? = nil
    ) {
        annotation.bounds = Self.sizedBounds(
            text: text,
            font: font,
            alignment: annotation.alignment,
            baseBounds: annotation.bounds,
            isManuallySized: isManuallySized(annotation),
            pageBounds: explicitBounds ?? annotation.page?.bounds(for: .cropBox)
        )
    }

    public static func sizedBounds(
        text: String,
        font: NSFont,
        alignment: NSTextAlignment,
        baseBounds: CGRect,
        isManuallySized: Bool,
        pageBounds: CGRect?
    ) -> CGRect {
        let content = text.isEmpty ? " " : text
        let availableWidth = max(1, (pageBounds?.maxX ?? 650) - baseBounds.minX)
        let naturalSize = measuredTextSize(content, font: font, alignment: alignment, textContainerWidth: 100_000)
        let preferredWidth = isManuallySized
            ? baseBounds.width
            : max(50, naturalSize.width + horizontalTextPadding)
        let width = min(availableWidth, preferredWidth)
        let containerWidth = max(1, width - 2 * textContainerInsetX)
        let wrappedSize = measuredTextSize(
            content,
            font: font,
            alignment: alignment,
            textContainerWidth: containerWidth
        )
        let requiredHeight = ceil(wrappedSize.height) + verticalTextPadding
        let height = isManuallySized
            ? max(baseBounds.height, requiredHeight)
            : max(24, requiredHeight)
        let origin = CGPoint(x: baseBounds.minX, y: baseBounds.maxY - height)
        let size = CGSize(width: width, height: height)
        guard let pageBounds else { return CGRect(origin: origin, size: size) }
        return PDFDocumentEngine.clampedBounds(for: size, origin: origin, inside: pageBounds)
    }

    private static func measuredTextSize(
        _ text: String,
        font: NSFont,
        alignment: NSTextAlignment,
        textContainerWidth: CGFloat
    ) -> CGSize {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = alignment
        paragraphStyle.lineBreakMode = .byCharWrapping

        let storage = NSTextStorage(attributedString: NSAttributedString(
            string: text,
            attributes: [.font: font, .paragraphStyle: paragraphStyle]
        ))
        let layoutManager = NSLayoutManager()
        let textContainer = NSTextContainer(
            containerSize: CGSize(width: textContainerWidth, height: 1_000_000)
        )
        textContainer.lineFragmentPadding = lineFragmentPadding
        textContainer.lineBreakMode = .byCharWrapping
        layoutManager.addTextContainer(textContainer)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: textContainer)
        return layoutManager.usedRect(for: textContainer).size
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

/// Pure PDFKit + CoreGraphics engine for viewing, annotating, and editing PDFs.
public final class PDFDocumentEngine: @unchecked Sendable {
    private let thumbnailCache = NSCache<NSString, NSImage>()

    public init() {
        thumbnailCache.countLimit = 120
    }

    public func openDocument(at url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url), document.isLocked || document.pageCount > 0 else {
            throw PDFEngineError.unreadableDocument(url)
        }
        return document
    }

    public func save(
        _ document: PDFDocument, to url: URL, flattenAnnotations: Bool = false, beforeCommit: () throws -> Void = {}
    ) throws {
        guard !document.isEncrypted else { throw PDFEngineError.encryptedWriteUnsupported }
        let dir = url.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(UUID().uuidString).pdf.tmp")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let options: [PDFDocumentWriteOption: Any]? = flattenAnnotations ? [.burnInAnnotationsOption: true] : nil
        guard document.write(to: tempURL, withOptions: options) else {
            throw PDFEngineError.failedToWriteDocument(url)
        }
        try beforeCommit()
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
        } catch {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url, NSUnderlyingErrorKey: error])
        }
    }

    // MARK: - Thumbnails

    public func thumbnail(for document: PDFDocument, pageIndex: Int, size: CGSize = CGSize(width: 140, height: 180)) -> NSImage? {
        guard pageIndex >= 0, pageIndex < document.pageCount,
              let page = document.page(at: pageIndex) else {
            return nil
        }
        let docID = document.documentURL?.path ?? "mem"
        let key = "\(docID)#\(pageIndex)#\(Int(size.width))x\(Int(size.height))" as NSString
        if let cached = thumbnailCache.object(forKey: key) {
            return cached
        }
        let image = page.thumbnail(of: size, for: .cropBox)
        thumbnailCache.setObject(image, forKey: key)
        return image
    }

    // MARK: - Annotation Inspection

    public func collectAnnotations(in document: PDFDocument) -> [PDFAnnotationEntry] {
        var entries: [PDFAnnotationEntry] = []
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            for annotation in page.annotations {
                let rawType = annotation.type ?? ""
                if rawType == "Popup" { continue }

                let (kindLabel, symbolName, fallbackText): (String, String, String)
                switch rawType {
                case "Highlight":
                    kindLabel = "Highlight"
                    symbolName = "highlighter"
                    fallbackText = page.selection(for: annotation.bounds)?.string?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Highlighted text"
                case "Underline":
                    kindLabel = "Underline"
                    symbolName = "underline"
                    fallbackText = page.selection(for: annotation.bounds)?.string?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Underlined text"
                case "StrikeOut":
                    kindLabel = "Strikethrough"
                    symbolName = "strikethrough"
                    fallbackText = page.selection(for: annotation.bounds)?.string?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Struck text"
                case "Text":
                    kindLabel = "Sticky Note"
                    symbolName = "note.text"
                    fallbackText = annotation.contents?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Note"
                case "FreeText":
                    kindLabel = "Text Box"
                    symbolName = "textbox"
                    fallbackText = annotation.contents?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Text box"
                case "Ink":
                    kindLabel = "Ink Stroke"
                    symbolName = "pencil.tip"
                    fallbackText = "Freehand drawing"
                default:
                    kindLabel = rawType.isEmpty ? "Annotation" : rawType
                    symbolName = "bookmark"
                    fallbackText = annotation.contents?.trimmingCharacters(in: .whitespacesAndNewlines) ?? kindLabel
                }

                let excerpt = fallbackText.isEmpty ? kindLabel : fallbackText
                entries.append(
                    PDFAnnotationEntry(
                        pageIndex: pageIndex,
                        kindLabel: kindLabel,
                        symbolName: symbolName,
                        excerpt: excerpt,
                        color: annotation.color,
                        annotation: annotation
                    )
                )
            }
        }
        return entries
    }

    public func clearThumbnailCache() {
        thumbnailCache.removeAllObjects()
    }

    // MARK: - Annotations (Preview Parity)

    public func highlights(overlapping selection: PDFSelection) -> [(PDFPage, PDFAnnotation)] {
        var seen = Set<ObjectIdentifier>()
        return selection.selectionsByLine().flatMap { line in
            line.pages.flatMap { page in
                let bounds = line.bounds(for: page)
                return page.annotations.compactMap { annotation -> (PDFPage, PDFAnnotation)? in
                    guard annotation.type == "Highlight",
                          annotation.bounds.intersects(bounds),
                          seen.insert(ObjectIdentifier(annotation)).inserted else { return nil }
                    return (page, annotation)
                }
            }
        }
    }

    @discardableResult
    public func addMarkup(
        subtype: PDFAnnotationSubtype,
        for selection: PDFSelection,
        color: PDFHighlightColor = .yellow,
        in document: PDFDocument
    ) -> [PDFAnnotation] {
        var added: [PDFAnnotation] = []
        for lineSelection in selection.selectionsByLine() {
            for page in lineSelection.pages {
                let bounds = lineSelection.bounds(for: page)
                guard !bounds.isEmpty else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                annotation.color = subtype == .highlight ? color.nsColor : color.nsColor.withAlphaComponent(0.95)
                page.addAnnotation(annotation)
                added.append(annotation)
            }
        }
        return added
    }

    @discardableResult
    public func addStickyNote(
        text: String,
        at point: CGPoint,
        onPageAt pageIndex: Int,
        in document: PDFDocument,
        color: NSColor = NSColor(calibratedRed: 0.99, green: 0.87, blue: 0.42, alpha: 1.0)
    ) throws -> PDFAnnotation {
        guard let page = document.page(at: pageIndex) else {
            throw PDFEngineError.invalidPageIndex(pageIndex)
        }
        let bounds = CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)
        let annotation = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
        annotation.contents = text
        annotation.color = color
        page.addAnnotation(annotation)
        return annotation
    }

    @discardableResult
    public func addFreeText(
        _ text: String,
        bounds: CGRect,
        onPageAt pageIndex: Int,
        in document: PDFDocument,
        fontSize: CGFloat = 14,
        textColor: NSColor = .labelColor,
        style: PDFFreeTextStyle? = nil,
        initiallyVisible: Bool = true
    ) throws -> PDFAnnotation {
        guard let page = document.page(at: pageIndex) else {
            throw PDFEngineError.invalidPageIndex(pageIndex)
        }
        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = text
        annotation.font = NSFont.systemFont(ofSize: fontSize)
        annotation.fontColor = textColor
        annotation.color = NSColor.clear
        style?.apply(to: annotation, text: text, pageBounds: page.bounds(for: .cropBox))
        annotation.shouldDisplay = initiallyVisible
        page.addAnnotation(annotation)
        return annotation
    }

    @discardableResult
    public func addInkStroke(
        points: [CGPoint],
        onPageAt pageIndex: Int,
        in document: PDFDocument,
        color: NSColor = .systemBlue,
        lineWidth: CGFloat = 2.5
    ) throws -> PDFAnnotation {
        guard let page = document.page(at: pageIndex) else {
            throw PDFEngineError.invalidPageIndex(pageIndex)
        }
        guard points.count >= 2 else {
            throw PDFEngineError.failedToRenderPage
        }

        var minX = points[0].x, maxX = points[0].x
        var minY = points[0].y, maxY = points[0].y
        for p in points {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        let padding = lineWidth * 2
        let bounds = CGRect(
            x: minX - padding,
            y: minY - padding,
            width: max(4, (maxX - minX) + padding * 2),
            height: max(4, (maxY - minY) + padding * 2)
        )

        let path = NSBezierPath()
        path.move(to: CGPoint(x: points[0].x - bounds.minX, y: points[0].y - bounds.minY))
        for p in points.dropFirst() {
            path.line(to: CGPoint(x: p.x - bounds.minX, y: p.y - bounds.minY))
        }

        let border = PDFBorder()
        border.lineWidth = lineWidth

        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.color = color
        annotation.border = border
        annotation.add(path)
        page.addAnnotation(annotation)
        return annotation
    }

    @discardableResult
    public func addShape(
        _ shape: PDFShape, from start: CGPoint, to end: CGPoint, on page: PDFPage, color: NSColor
    ) -> PDFAnnotation {
        let area = CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)
        )
        let border = PDFBorder()
        border.lineWidth = 2.5
        let bounds = shape.subtype == .line ? area.insetBy(dx: -10, dy: -10) : area
        let annotation = PDFAnnotation(bounds: bounds, forType: shape.subtype, withProperties: nil)
        annotation.border = border
        annotation.color = color
        if shape.subtype == .line {
            annotation.startPoint = CGPoint(x: start.x - bounds.minX, y: start.y - bounds.minY)
            annotation.endPoint = CGPoint(x: end.x - bounds.minX, y: end.y - bounds.minY)
            if shape == .arrow { annotation.endLineStyle = .openArrow }
        }
        page.addAnnotation(annotation)
        return annotation
    }

    public func inkAnnotation(at point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        page.annotations.reversed().first { annotation in
            guard annotation.type == "Ink", annotation.bounds.contains(point) else { return false }
            let local = CGPoint(x: point.x - annotation.bounds.minX, y: point.y - annotation.bounds.minY)
            let hitWidth = max(8, (annotation.border?.lineWidth ?? 1) + 4)
            return annotation.paths?.contains {
                $0.cgPath.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 2)
                    .contains(local)
            } == true
        }
    }

    public static let movableAnnotationTypes: Set<String> = [
        "Text", "FreeText", "Stamp", "Ink", "Square", "Circle", "Line"
    ]

    public static func isMovableAnnotation(_ annotation: PDFAnnotation) -> Bool {
        guard let type = annotation.type else { return false }
        return movableAnnotationTypes.contains(type)
    }

    /// Finds the topmost movable annotation (sticky note, text box, stamp, ink, or shape) at `point`.
    public static func movableAnnotation(at point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        page.annotations.reversed().first { annotation in
            guard let type = annotation.type, movableAnnotationTypes.contains(type) else { return false }
            switch type {
            case "Text", "FreeText", "Stamp":
                return annotation.bounds.insetBy(dx: -4, dy: -4).contains(point)
            case "Ink":
                guard annotation.bounds.insetBy(dx: -6, dy: -6).contains(point) else { return false }
                let local = CGPoint(x: point.x - annotation.bounds.minX, y: point.y - annotation.bounds.minY)
                let hitWidth = max(10, (annotation.border?.lineWidth ?? 2) + 6)
                return annotation.paths?.contains {
                    $0.cgPath.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 2)
                        .contains(local)
                } == true
            case "Line":
                guard annotation.bounds.insetBy(dx: -8, dy: -8).contains(point) else { return false }
                let local = CGPoint(x: point.x - annotation.bounds.minX, y: point.y - annotation.bounds.minY)
                let start = annotation.startPoint
                let end = annotation.endPoint
                let tolerance = max(8, (annotation.border?.lineWidth ?? 2) + 5)
                return distanceFromPoint(local, toSegmentFrom: start, to: end) <= tolerance
            case "Square", "Circle":
                let outer = annotation.bounds.insetBy(dx: -7, dy: -7)
                guard outer.contains(point) else { return false }
                if min(annotation.bounds.width, annotation.bounds.height) <= 44 {
                    return true
                }
                let inner = annotation.bounds.insetBy(dx: 8, dy: 8)
                return !inner.contains(point)
            default:
                return false
            }
        }
    }

    public static func clampedBounds(for size: CGSize, origin: CGPoint, inside pageBounds: CGRect) -> CGRect {
        let clampedW = min(size.width, max(8, pageBounds.width))
        let clampedH = min(size.height, max(8, pageBounds.height))
        let minX = pageBounds.minX
        let maxX = max(minX, pageBounds.maxX - clampedW)
        let minY = pageBounds.minY
        let maxY = max(minY, pageBounds.maxY - clampedH)
        return CGRect(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY),
            width: size.width,
            height: size.height
        )
    }

    public func moveAnnotation(
        _ annotation: PDFAnnotation,
        from sourcePage: PDFPage,
        to targetPage: PDFPage,
        newBounds: CGRect
    ) {
        if sourcePage !== targetPage {
            sourcePage.removeAnnotation(annotation)
            targetPage.addAnnotation(annotation)
        }
        annotation.bounds = newBounds
    }

    private static func distanceFromPoint(_ p: CGPoint, toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0.0001 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }

    // MARK: - Page Editing (Add, Rotate, Delete, Reorder)

    @discardableResult
    public func addPage(
        style: PDFBlankPageStyle = .blank,
        size: CGSize? = nil,
        at index: Int? = nil,
        in document: PDFDocument
    ) throws -> PDFPage {
        let targetSize = size ?? document.page(at: max(0, document.pageCount - 1))?.bounds(for: .mediaBox).size ?? CGSize(width: 612, height: 792)
        let page = try createStyledPage(size: targetSize, style: style)
        let insertionIndex = min(max(0, index ?? document.pageCount), document.pageCount)
        document.insert(page, at: insertionIndex)
        return page
    }

    public func rotatePage(at index: Int, by deltaDegrees: Int, in document: PDFDocument) throws {
        guard let page = document.page(at: index) else {
            throw PDFEngineError.invalidPageIndex(index)
        }
        let next = ((page.rotation + deltaDegrees) % 360 + 360) % 360
        page.rotation = next
    }

    public func deletePage(at index: Int, in document: PDFDocument) throws {
        guard index >= 0, index < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(index)
        }
        document.removePage(at: index)
    }

    public func movePage(from sourceIndex: Int, to destinationIndex: Int, in document: PDFDocument) throws {
        guard sourceIndex >= 0, sourceIndex < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(sourceIndex)
        }
        guard destinationIndex >= 0, destinationIndex < document.pageCount else {
            throw PDFEngineError.invalidPageIndex(destinationIndex)
        }
        guard sourceIndex != destinationIndex, let page = document.page(at: sourceIndex) else { return }
        document.removePage(at: sourceIndex)
        document.insert(page, at: destinationIndex)
    }

    // MARK: - Merge & Slide-In Pages

    /// Appends all pages from `source` to the end of `target`. Returns number of pages inserted.
    @discardableResult
    public func merge(document source: PDFDocument, into target: PDFDocument) -> Int {
        let indices = IndexSet(integersIn: 0..<source.pageCount)
        return slideInPages(from: source, pageIndices: indices, into: target, at: target.pageCount)
    }

    /// Slides selected pages from `source` into `target` at `insertionIndex`.
    @discardableResult
    public func slideInPages(
        from source: PDFDocument,
        pageIndices: IndexSet,
        into target: PDFDocument,
        at insertionIndex: Int
    ) -> Int {
        var cursor = min(max(0, insertionIndex), target.pageCount)
        var inserted = 0
        for index in pageIndices.sorted() {
            guard index >= 0, index < source.pageCount, let page = source.page(at: index) else {
                continue
            }
            if let copied = page.copy() as? PDFPage {
                target.insert(copied, at: cursor)
            } else {
                target.insert(page, at: cursor)
            }
            cursor += 1
            inserted += 1
        }
        return inserted
    }

    /// Merges multiple PDF files on disk into a single PDF file at `outputURL`.
    public func mergeFiles(urls: [URL], outputURL: URL) throws {
        let merged = PDFDocument()
        for url in urls {
            let source = try openDocument(at: url)
            merge(document: source, into: merged)
        }
        try save(merged, to: outputURL)
    }

    // MARK: - Image & Signature Embedding (Standard PDF Page Compositing)

    /// Embeds an image onto the specified PDF page at `pageRect` (in PDF page coordinates),
    /// preserving existing page content and annotations cleanly so all PDF viewers render it.
    @discardableResult
    public func embedImage(
        _ image: NSImage,
        onPageAt pageIndex: Int,
        pageRect: CGRect,
        in document: PDFDocument
    ) throws -> PDFPage {
        guard let existingPage = document.page(at: pageIndex) else {
            throw PDFEngineError.invalidPageIndex(pageIndex)
        }
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw PDFEngineError.failedToRenderPage
        }

        var mediaBox = existingPage.bounds(for: .mediaBox)
        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw PDFEngineError.failedToRenderPage
        }

        let existingAnnotations = existingPage.annotations

        ctx.beginPDFPage(nil)
        if let pageRef = existingPage.pageRef {
            ctx.saveGState()
            ctx.drawPDFPage(pageRef)
            ctx.restoreGState()
        }
        ctx.draw(cgImage, in: pageRect)
        ctx.endPDFPage()
        ctx.closePDF()

        guard let tempDoc = PDFDocument(data: pdfData as Data),
              let newPage = tempDoc.page(at: 0) else {
            throw PDFEngineError.failedToRenderPage
        }

        for annotation in existingAnnotations {
            newPage.addAnnotation(annotation)
        }
        newPage.rotation = existingPage.rotation

        document.removePage(at: pageIndex)
        document.insert(newPage, at: pageIndex)
        return newPage
    }

    /// Embeds a saved signature PNG onto a PDF page at the requested rectangle.
    @discardableResult
    public func embedSignature(
        _ signature: SavedSignature,
        onPageAt pageIndex: Int,
        pageRect: CGRect,
        in document: PDFDocument
    ) throws -> PDFPage {
        guard let image = NSImage(data: signature.pngData) else {
            throw PDFEngineError.failedToRenderPage
        }
        return try embedImage(image, onPageAt: pageIndex, pageRect: pageRect, in: document)
    }

    // MARK: - Private Vector Page Generators

    private func createStyledPage(size: CGSize, style: PDFBlankPageStyle) throws -> PDFPage {
        var mediaBox = CGRect(origin: .zero, size: size)
        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw PDFEngineError.failedToRenderPage
        }

        ctx.beginPDFPage(nil)
        // Warm paper-white background soothing on the eyes
        ctx.setFillColor(CGColor(red: 0.99, green: 0.988, blue: 0.975, alpha: 1.0))
        ctx.fill(mediaBox)

        switch style {
        case .blank:
            break
        case .ruled:
            ctx.setStrokeColor(CGColor(red: 0.80, green: 0.84, blue: 0.89, alpha: 0.85))
            ctx.setLineWidth(0.6)
            let spacing: CGFloat = 26
            var y = size.height - 64
            while y > 44 {
                ctx.move(to: CGPoint(x: 44, y: y))
                ctx.addLine(to: CGPoint(x: size.width - 44, y: y))
                y -= spacing
            }
            ctx.strokePath()

            // Subtle margin rule
            ctx.setStrokeColor(CGColor(red: 0.88, green: 0.65, blue: 0.65, alpha: 0.65))
            ctx.move(to: CGPoint(x: 72, y: 36))
            ctx.addLine(to: CGPoint(x: 72, y: size.height - 36))
            ctx.strokePath()
        case .grid:
            ctx.setStrokeColor(CGColor(red: 0.83, green: 0.86, blue: 0.89, alpha: 0.7))
            ctx.setLineWidth(0.5)
            let step: CGFloat = 22
            var x: CGFloat = 36
            while x <= size.width - 36 {
                ctx.move(to: CGPoint(x: x, y: 36))
                ctx.addLine(to: CGPoint(x: x, y: size.height - 36))
                x += step
            }
            var y: CGFloat = 36
            while y <= size.height - 36 {
                ctx.move(to: CGPoint(x: 36, y: y))
                ctx.addLine(to: CGPoint(x: size.width - 36, y: y))
                y += step
            }
            ctx.strokePath()
        }

        ctx.endPDFPage()
        ctx.closePDF()

        guard let doc = PDFDocument(data: pdfData as Data), let page = doc.page(at: 0) else {
            throw PDFEngineError.failedToRenderPage
        }
        return page
    }
}
