import AppKit
import Foundation
import PDFKit
import PreviewCore

extension PDFDocumentEngine {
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
                case "Stamp" where PDFImageStampStore.isPreviewPlusPlusImage(annotation):
                    kindLabel = "Image"
                    symbolName = "photo"
                    fallbackText = "Image"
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
        let markupColor: NSColor = switch subtype {
        case .underline, .strikeOut: .black
        case .highlight: color.nsColor
        default: color.nsColor.withAlphaComponent(0.95)
        }

        var added: [PDFAnnotation] = []
        for lineSelection in selection.selectionsByLine() {
            for page in lineSelection.pages {
                let bounds = lineSelection.bounds(for: page)
                guard !bounds.isEmpty else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                annotation.color = markupColor
                if subtype == .strikeOut {
                    let strikeoutLift = min(3.0, bounds.height * 0.12)
                    let quadBottom = strikeoutLift
                    let quadTop = bounds.height
                    annotation.quadrilateralPoints = [
                        NSValue(point: NSPoint(x: 0, y: quadTop)),
                        NSValue(point: NSPoint(x: bounds.width, y: quadTop)),
                        NSValue(point: NSPoint(x: 0, y: quadBottom)),
                        NSValue(point: NSPoint(x: bounds.width, y: quadBottom))
                    ]
                }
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
        style: TextBoxStyle? = nil
    ) throws -> PDFAnnotation {
        guard (0..<document.pageCount).contains(pageIndex), let page = document.page(at: pageIndex) else {
            throw PDFEngineError.invalidPageIndex(pageIndex)
        }
        var format = style ?? TextBoxStyle()
        if style == nil {
            format.font = .systemFont(ofSize: fontSize)
            format.textColor = textColor
        }
        var draft = TextBoxDraft(text: text, style: format, bounds: bounds)
        draft.bounds = draft.fitted(to: page.bounds(for: .cropBox))
        let annotation = PDFAnnotation(bounds: draft.bounds, forType: .freeText, withProperties: nil)
        draft.applyChanges(from: nil, to: annotation)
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
            if PDFImageStampStore.isPreviewPlusPlusImage(annotation) { return false }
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
}
