import AppKit
import Observation
import PDFKit

public struct TextBoxStyle: Equatable {
    public var font: NSFont = NSFont(name: "Helvetica", size: 15) ?? .systemFont(ofSize: 15)
    public var textColor: NSColor = .black
    public var fill: NSColor?
    public var borderWidth: CGFloat = 0
    public var borderDash: [NSNumber] = []
    public var borderColor: NSColor?
    public var alignment: NSTextAlignment = .left

    public static func scaledDashPattern(forLineWidth width: CGFloat) -> [NSNumber] {
        let clampedWidth = max(0.5, Double(width))
        let dash = max(2.0, (clampedWidth * 3.0 * 100.0).rounded() / 100.0)
        let gap = max((2.0 * 2.0 / 3.0 * 100.0).rounded() / 100.0, (dash * 2.0 / 3.0 * 100.0).rounded() / 100.0)
        return [NSNumber(value: dash), NSNumber(value: gap)]
    }

    public init() {}

    public init(annotation: PDFAnnotation) {
        if let custom = annotation as? PDFFreeTextBoxAnnotation,
           let pair = custom.preservedFont,
           annotation.font == pair.observed {
            font = pair.exact
        } else {
            font = annotation.font ?? font
        }
        textColor = annotation.fontColor ?? textColor
        fill = annotation.interiorColor
        if let border = annotation.border {
            borderWidth = border.lineWidth
            borderDash = border.dashPattern?.compactMap { $0 as? NSNumber } ?? []
            if borderWidth > 0 {
                if let custom = annotation as? PDFFreeTextBoxAnnotation, let c = custom.strokeBorderColor {
                    borderColor = c
                } else if annotation.color != .clear, annotation.color != annotation.interiorColor {
                    borderColor = annotation.color
                }
            }
        }
        let quaddingKey = PDFAnnotationKey(rawValue: "/Q")
        if let pair = (annotation as? PDFFreeTextBoxAnnotation)?.preservedAlignment,
           annotation.alignment == pair.observed {
            alignment = pair.exact
        } else if let q = annotation.value(forAnnotationKey: quaddingKey) as? Int, q == 3 {
            alignment = .justified
        } else {
            alignment = annotation.alignment
        }
        if let visible = TextBoxVisibleStyle.of(annotation) { adopt(visible) }
    }

    func applyingChanges(from original: Self, to target: Self) -> Self {
        var result = target
        if original.font != font {
            if original.font.fontName == font.fontName {
                result.font = NSFont(descriptor: target.font.fontDescriptor, size: font.pointSize) ?? font
            } else {
                result.font = font
            }
        }
        if original.textColor != textColor { result.textColor = textColor }
        if original.fill != fill { result.fill = fill }
        if original.borderWidth != borderWidth { result.borderWidth = borderWidth }
        if original.borderDash != borderDash { result.borderDash = borderDash }
        if original.borderColor != borderColor { result.borderColor = borderColor }
        if original.alignment != alignment { result.alignment = alignment }
        return result
    }

    func applyChanges(from old: Self?, to annotation: PDFAnnotation) {
        if old?.font != font {
            annotation.font = font
            (annotation as? PDFFreeTextBoxAnnotation)?.preservedFont = (observed: annotation.font, exact: font)
        }
        if old?.textColor != textColor { annotation.fontColor = textColor }
        if old == nil || old?.fill != fill {
            // PDFKit writes /IC but paints the FreeText background using /C.
            annotation.color = fill ?? .clear
            if let fill {
                annotation.interiorColor = fill
            } else {
                annotation.removeValue(forAnnotationKey: .interiorColor)
            }
        }
        if old?.borderWidth != borderWidth || old?.borderDash != borderDash || old?.borderColor != borderColor {
            let border = annotation.border ?? PDFBorder()
            border.lineWidth = borderWidth
            border.style = borderDash.isEmpty ? .solid : .dashed
            border.dashPattern = borderDash
            annotation.border = border
            (annotation as? PDFFreeTextBoxAnnotation)?.strokeBorderColor = borderColor
        }
        if old?.alignment != alignment {
            annotation.alignment = alignment
            if alignment == .justified {
                (annotation as? PDFFreeTextBoxAnnotation)?.preservedAlignment = (observed: annotation.alignment, exact: .justified)
            } else {
                (annotation as? PDFFreeTextBoxAnnotation)?.preservedAlignment = nil
            }
        }
    }
}

public struct TextBoxDraft: Equatable {
    public var text: String
    public var style: TextBoxStyle
    public var bounds: CGRect

    public init(text: String, style: TextBoxStyle, bounds: CGRect) {
        self.text = text
        self.style = style
        self.bounds = bounds
    }

    public init(annotation: PDFAnnotation) {
        self.init(text: annotation.contents ?? "", style: TextBoxStyle(annotation: annotation), bounds: annotation.bounds)
    }

    public static let textInset = CGSize(width: 4, height: 2)

    public static func clamped(_ rect: CGRect, to pageBounds: CGRect) -> CGRect {
        let width = min(max(1, rect.width), pageBounds.width)
        let height = min(max(1, rect.height), pageBounds.height)
        return CGRect(
            x: min(max(rect.minX, pageBounds.minX), pageBounds.maxX - width),
            y: min(max(rect.minY, pageBounds.minY), pageBounds.maxY - height),
            width: width,
            height: height
        )
    }

    public func fitted(to pageBounds: CGRect) -> CGRect {
        let width = max(1, bounds.width - 2 * Self.textInset.width)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = style.alignment
        paragraph.lineBreakMode = .byWordWrapping
        let textHeight = (text as NSString).boundingRect(
            with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: style.font, .paragraphStyle: paragraph]
        ).height
        let height = max(bounds.height, ceil(textHeight) + 2 * Self.textInset.height)
        return Self.clamped(CGRect(x: bounds.minX, y: bounds.maxY - height, width: bounds.width, height: height), to: pageBounds)
    }

    /// Other apps leave less room around the text. Without this, a line that fits there would wrap here.
    func widenedToKeepLines() -> Self {
        let widest = text.components(separatedBy: .newlines)
            .map { ($0 as NSString).size(withAttributes: [.font: style.font]).width }.max() ?? 0
        guard widest <= bounds.width else { return self }
        var result = self
        result.bounds.size.width = max(bounds.width, ceil(widest) + 2 * Self.textInset.width)
        return result
    }

    func applyChanges(from old: Self?, to annotation: PDFAnnotation) {
        let onlyMoves = old.map { $0.text == text && $0.style == style && $0.bounds.size == bounds.size } ?? false
        // The look on the page is about to be redrawn from the attributes, so they all have to match it first.
        let isAdopting = !onlyMoves && TextBoxVisibleStyle.of(annotation) != nil
        if old?.text != text { annotation.contents = text }
        if old?.bounds != bounds { annotation.bounds = bounds }
        guard !onlyMoves else { return }
        style.applyChanges(from: isAdopting ? nil : old?.style, to: annotation)
        annotation.removeValue(forAnnotationKey: .appearanceDictionary)
        TextBoxVisibleStyle.forget(annotation)
    }
}

@MainActor
@Observable
public final class TextBoxController {
    public enum Phase: Equatable {
        case idle, armed, editing, committing
    }

    public struct EditingSession: Identifiable {
        public let id = UUID()
        public let tabID: UUID
        public let pageIndex: Int
        public let page: PDFPage
        public let annotation: PDFAnnotation?
        public internal(set) var draft: TextBoxDraft
        public let initial: TextBoxDraft?
        /// What the editor started with. Leaving it like this changes nothing.
        let opened: TextBoxDraft
        let displayBox: PDFDisplayBox
    }

    public struct Selection {
        public let tabID: UUID
        public fileprivate(set) var annotations: [PDFAnnotation]
    }

    public private(set) var selection: Selection?

    public private(set) var phase: Phase = .idle
    public private(set) var editing: EditingSession?
    private var holdSnapshots: [(annotation: PDFAnnotation, page: PDFPage, initial: TextBoxDraft)] = []

    public init() {}

    public func beginCoalescedFormatHold(in document: PDFDocument) {
        guard holdSnapshots.isEmpty, let selection else { return }
        holdSnapshots = selection.annotations.compactMap { ann in
            guard let page = ann.page, page.document === document else { return nil }
            return (ann, page, TextBoxDraft(annotation: ann))
        }
    }

    public func stepCoalescedFormatHold(
        in document: PDFDocument,
        displayBox: PDFDisplayBox,
        apply: (inout TextBoxStyle) -> Void,
        onPreviewChange: () -> Void
    ) {
        if holdSnapshots.isEmpty {
            beginCoalescedFormatHold(in: document)
        }
        guard !holdSnapshots.isEmpty, document.canBeAnnotated else { return }
        for item in holdSnapshots {
            var draft = TextBoxDraft(annotation: item.annotation)
            let prev = draft
            apply(&draft.style)
            guard draft != prev else { continue }
            if draft.style.font != prev.style.font {
                draft.bounds = draft.fitted(to: item.page.bounds(for: displayBox))
            }
            draft.applyChanges(from: prev, to: item.annotation)
        }
        onPreviewChange()
    }

    public func endCoalescedFormatHold(
        in document: PDFDocument,
        undoManager: UndoManager,
        actionName: String = "Format Text Boxes",
        onChange: @escaping () -> Void
    ) {
        guard !holdSnapshots.isEmpty else { return }
        let items = holdSnapshots
        holdSnapshots = []
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        for item in items {
            let current = TextBoxDraft(annotation: item.annotation)
            guard current != item.initial else { continue }
            Self.perform(
                item.annotation,
                from: Snapshot(page: item.page, draft: item.initial),
                to: Snapshot(page: item.page, draft: current),
                in: document,
                undoManager: undoManager,
                action: actionName,
                onChange: onChange
            )
        }
    }

    public func clearSelection() {
        if selection != nil { selection = nil }
    }

    public func select(_ annotation: PDFAnnotation?, in tabID: UUID, extending: Bool = false) {
        guard let annotation, annotation.page?.document != nil, annotation.type == "FreeText" else {
            if selection?.tabID == tabID { clearSelection() }
            return
        }
        var annotations = extending && selection?.tabID == tabID ? selection?.annotations ?? [] : []
        annotations.removeAll { $0.page == nil }
        if let index = annotations.firstIndex(where: { $0 === annotation }) {
            annotations.remove(at: index)
        } else {
            annotations.append(annotation)
        }
        selection = annotations.isEmpty ? nil : Selection(tabID: tabID, annotations: annotations)
    }

    public func updateSelectionStyle(
        _ style: TextBoxStyle, in document: PDFDocument, displayBox: PDFDisplayBox, undoManager: UndoManager,
        onChange: @escaping () -> Void
    ) {
        guard let primary = selection?.annotations.last(where: { $0.page?.document === document }) else { return }
        let original = TextBoxStyle(annotation: primary)
        guard style != original else { return }
        formatSelection(in: document, displayBox: displayBox, undoManager: undoManager, apply: {
            $0 = style.applyingChanges(from: original, to: $0)
        }, onChange: onChange)
    }

    /// Applies an explicit formatting choice to each box's own style.
    public func formatSelection(
        in document: PDFDocument, displayBox: PDFDisplayBox, undoManager: UndoManager,
        apply: (inout TextBoxStyle) -> Void, onChange: @escaping () -> Void
    ) {
        guard let selection, document.canBeAnnotated else { return }
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        for annotation in selection.annotations {
            guard let page = annotation.page, page.document === document else { continue }
            let initial = TextBoxDraft(annotation: annotation)
            var draft = initial
            apply(&draft.style)
            guard draft != initial else { continue }
            if draft.style.font != initial.style.font {
                draft.bounds = draft.fitted(to: page.bounds(for: displayBox))
            }
            Self.perform(annotation, from: Snapshot(page: page, draft: initial), to: Snapshot(page: page, draft: draft),
                    in: document, undoManager: undoManager, action: "Format Text Boxes", onChange: onChange)
        }
    }

    public func setArmed(_ armed: Bool) {
        guard editing == nil, phase != .committing else { return }
        phase = armed ? .armed : .idle
    }

    @discardableResult
    public func begin(
        tabID: UUID, document: PDFDocument, pageIndex: Int, displayBox: PDFDisplayBox,
        annotation: PDFAnnotation? = nil, bounds: CGRect = .zero, style: TextBoxStyle = TextBoxStyle()
    ) -> Bool {
        guard phase != .committing, editing == nil, document.canBeAnnotated, (0..<document.pageCount).contains(pageIndex),
              let page = document.page(at: pageIndex) else { return false }
        if let annotation, annotation.page !== page || annotation.type != "FreeText" { return false }
        let initial = annotation.map(TextBoxDraft.init(annotation:))
        var draft = initial ?? TextBoxDraft(
            text: "", style: style, bounds: TextBoxDraft.clamped(bounds, to: page.bounds(for: displayBox))
        )
        if let annotation, TextBoxVisibleStyle.of(annotation) != nil { draft = draft.widenedToKeepLines() }
        editing = EditingSession(
            tabID: tabID, pageIndex: pageIndex, page: page, annotation: annotation,
            draft: draft, initial: initial, opened: draft, displayBox: displayBox
        )
        phase = .editing
        return true
    }

    public func update(text: String? = nil, style: TextBoxStyle? = nil, bounds: CGRect? = nil) {
        guard var editing else { return }
        if let text { editing.draft.text = text }
        if let style { editing.draft.style = style }
        if let bounds { editing.draft.bounds = bounds }
        self.editing = editing
    }

    public func cancelEditing() {
        guard phase == .editing else { return }
        editing = nil
        phase = .idle
    }

    @discardableResult
    public func commit(
        document: PDFDocument, undoManager: UndoManager, onChange: @escaping () -> Void
    ) -> PDFAnnotation? {
        guard let session = editing else { return nil }
        phase = .committing
        editing = nil
        defer { phase = .idle }
        guard session.page.document === document else { return nil }
        if let annotation = session.annotation, annotation.page !== session.page { return nil }

        let action: String
        let annotation: PDFAnnotation
        let before = session.initial.map { Snapshot(page: session.page, draft: $0) }
        let after: Snapshot?
        if session.draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let existing = session.annotation else { return nil }
            annotation = existing
            after = nil
            action = "Delete Text Box"
        } else {
            var draft = session.draft
            if let existing = session.annotation, draft == session.opened { return existing }
            // A text-only change keeps the original bounds when its new text still fits.
            if let initial = session.initial, draft.bounds == initial.bounds,
               draft.fitted(to: session.page.bounds(for: session.displayBox)).height
                    <= initial.fitted(to: session.page.bounds(for: session.displayBox)).height {
                draft.bounds = initial.bounds
            } else {
                draft.bounds = draft.fitted(to: session.page.bounds(for: session.displayBox))
            }
            annotation = session.annotation ?? PDFFreeTextBoxAnnotation(bounds: draft.bounds, forType: .freeText, withProperties: nil)
            after = Snapshot(page: session.page, draft: draft)
            action = session.annotation == nil ? "Add Text Box" : "Edit Text Box"
        }

        Self.perform(annotation, from: before, to: after, in: document, undoManager: undoManager, action: action, onChange: onChange)
        return after == nil ? nil : annotation
    }

    public func change(
        _ annotation: PDFAnnotation, bounds: CGRect?, on targetPage: PDFPage, displayBox: PDFDisplayBox,
        undoManager: UndoManager, onChange: @escaping () -> Void
    ) {
        guard let sourcePage = annotation.page, let document = sourcePage.document,
              targetPage.document === document, document.canBeAnnotated, annotation.type == "FreeText" else { return }
        let initial = TextBoxDraft(annotation: annotation)
        let before = Snapshot(page: sourcePage, draft: initial)
        let after = bounds.map { bounds in
            var draft = initial
            draft.bounds = TextBoxDraft.clamped(bounds, to: targetPage.bounds(for: displayBox))
            return Snapshot(page: targetPage, draft: draft)
        }
        guard before != after else { return }
        let name = bounds == nil ? "Delete Text Box"
            : targetPage !== sourcePage || initial.bounds.size == after?.draft.bounds.size ? "Move Text Box" : "Resize Text Box"
        Self.perform(annotation, from: before, to: after, in: document, undoManager: undoManager, action: name, onChange: onChange)
    }

    private struct Snapshot: Equatable {
        let page: PDFPage
        let draft: TextBoxDraft
    }

    private static func perform(
        _ annotation: PDFAnnotation, from source: Snapshot?, to destination: Snapshot?,
        in document: PDFDocument, undoManager: UndoManager, action: String,
        onChange: @escaping () -> Void
    ) {
        guard annotation.page === source?.page,
              source.map({ $0.page.document === document }) ?? true,
              destination.map({ $0.page.document === document }) ?? true else { return }

        if source?.page !== destination?.page { source?.page.removeAnnotation(annotation) }
        if let destination {
            if source != nil || annotation.contents == nil {
                destination.draft.applyChanges(from: source?.draft, to: annotation)
            }
            if source?.page !== destination.page { destination.page.addAnnotation(annotation) }
        }

        let ownsGroup = undoManager.groupingLevel == 0 && !undoManager.isUndoing && !undoManager.isRedoing
        if ownsGroup { undoManager.beginUndoGrouping() }
        // Nothing here depends on the controller, so the step outlives the window that made it.
        undoManager.registerUndo(withTarget: undoManager) { [weak document] undoManager in
            guard let document else { return }
            MainActor.assumeIsolated {
                perform(annotation, from: destination, to: source, in: document,
                                   undoManager: undoManager, action: action, onChange: onChange)
            }
        }
        undoManager.setActionName(action)
        if ownsGroup { undoManager.endUndoGrouping() }
        onChange()
    }
}
