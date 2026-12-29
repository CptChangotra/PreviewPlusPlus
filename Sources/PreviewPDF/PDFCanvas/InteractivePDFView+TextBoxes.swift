import AppKit
import PDFKit

extension InteractivePDFView {
    struct TextBoxResize {
        let annotation: PDFAnnotation?
        let editingID: UUID?
        let page: PDFPage
        let handle: PDFTextBoxResizeHandle
        let original: CGRect
        let startPoint: CGPoint
        var proposed: CGRect
    }

    private var selectedTextBox: PDFAnnotation? { coordinator?.parent.selectedTextBoxes.last }

    public var handlesTextBoxKeyboardEvents: Bool { selectedTextBox != nil && inlineTextEditor == nil }

    public static func isTextBoxEditorResponder(_ responder: NSResponder?) -> Bool {
        guard let textView = responder as? NSTextView, let editor = textView.superview as? TextBoxEditorView else {
            return false
        }
        return textView === editor.textView
    }

    private var editableTextBox: (annotation: PDFAnnotation?, page: PDFPage, bounds: CGRect)? {
        if let editing = coordinator?.parent.textBoxEditing, editing.page.document === document {
            return (editing.annotation, editing.page, editing.draft.fitted(to: editing.page.bounds(for: displayBox)))
        }
        if let selectedTextBox, let page = selectedTextBox.page, page.document === document {
            return (selectedTextBox, page, selectedTextBox.bounds)
        }
        return nil
    }

    func positionTextBoxGrips() {
        guard [.browse, .freeText].contains(interactionMode), document?.canBeAnnotated == true,
              let box = editableTextBox, let overlay = coordinator?.overlay(for: box.page) else {
            coordinator?.hideTextBoxResizeGrips()
            return
        }
        coordinator?.hideTextBoxResizeGrips(except: box.page)
        let bounds = activeTextBoxResize?.proposed ?? box.bounds
        for handle in PDFTextBoxResizeHandle.allCases {
            let grip = overlay.resizeGrip(for: handle) {
                let grip = PDFTextBoxResizeGrip(handle: handle)
                grip.onMouseDown = { [weak self] event in self?.beginTextBoxResize(handle, event: event) }
                grip.onMouseDragged = { [weak self] event in self?.dragTextBoxResize(event) }
                grip.onMouseUp = { [weak self] event in self?.endTextBoxResize(event) }
                return grip
            }
            let point = overlay.convert(convert(handle.position(in: bounds), from: box.page), from: self)
            let frame = CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)
            if grip.frame != frame || grip.isHidden {
                grip.frame = frame
                grip.isHidden = false
                overlay.window?.invalidateCursorRects(for: grip)
            }
        }
    }

    private func beginTextBoxResize(_ handle: PDFTextBoxResizeHandle, event: NSEvent) {
        guard let box = editableTextBox, document?.canBeAnnotated == true else { return }
        let startPoint = convert(convert(event.locationInWindow, from: nil), to: box.page)
        activeTextBoxResize = TextBoxResize(
            annotation: box.annotation, editingID: coordinator?.parent.textBoxEditing?.id,
            page: box.page, handle: handle, original: box.bounds, startPoint: startPoint, proposed: box.bounds
        )
    }

    private func dragTextBoxResize(_ event: NSEvent) {
        guard var resize = activeTextBoxResize else { return }
        let point = convert(convert(event.locationInWindow, from: nil), to: resize.page)
        let pageBounds = resize.page.bounds(for: displayBox)
        var draft = coordinator?.parent.textBoxEditing?.draft
            ?? resize.annotation.map(TextBoxDraft.init(annotation:))
        draft?.bounds = resize.handle.resizedBounds(
            resize.original, delta: CGPoint(x: point.x - resize.startPoint.x, y: point.y - resize.startPoint.y),
            within: pageBounds
        )
        guard let draft else { return }
        resize.proposed = draft.fitted(to: pageBounds)
        activeTextBoxResize = resize
        updateDragSelectionLayer(around: convert(resize.proposed, from: resize.page))
        updateInlineTextGeometry()
        positionTextBoxGrips()
    }

    private func endTextBoxResize(_ event: NSEvent) {
        dragTextBoxResize(event)
        guard let resize = activeTextBoxResize else { return }
        activeTextBoxResize = nil
        clearDragSelectionLayer()
        if resize.proposed != resize.original {
            if let editingID = resize.editingID, editingID == coordinator?.parent.textBoxEditing?.id {
                coordinator?.parent.onTextBoxDraftResized?(resize.proposed)
            } else if let annotation = resize.annotation, resize.editingID == nil {
                coordinator?.parent.onTextBoxChanged?(annotation, resize.proposed, resize.page, displayBox)
            }
        }
        positionTextBoxGrips()
    }

    func updateInlineTextGeometry(in overlay: PDFPageOverlayView? = nil) {
        guard let session = coordinator?.parent.textBoxEditing,
              let editor = inlineTextEditor, editor.id == session.id,
              session.page.document === document,
              let host = overlay ?? coordinator?.overlay(for: session.page), host.page === session.page else { return }
        if editor.superview !== host {
            (editor.superview as? PDFPageOverlayView)?.setInlineTextEditor(nil)
            host.addSubview(editor)
            host.setInlineTextEditor(editor)
        }
        let bounds = activeTextBoxResize?.proposed ?? session.draft.fitted(to: session.page.bounds(for: displayBox))
        let frame = host.convert(convert(bounds, from: session.page), from: self)
        if editor.frame != frame { editor.frame = frame }
        if editor.textView.frame != editor.bounds { editor.textView.frame = editor.bounds }
    }

    func syncTextBoxEditor(_ session: TextBoxController.EditingSession?, usesDarkPages: Bool) {
        guard let session, session.page.document === document else {
            clearInlineTextEditor()
            return
        }
        if let editor = inlineTextEditor, editor.id == session.id {
            editor.applyStyle(session.draft.style, usesDarkPages: usesDarkPages)
            updateInlineTextGeometry()
            return
        }

        clearInlineTextEditor()
        let editor = TextBoxEditorView(session: session, delegate: coordinator, usesDarkPages: usesDarkPages)
        editor.displayBox = displayBox
        inlineTextEditor = editor
        updateInlineTextGeometry()
        focusTextBoxEditor()
    }

    func focusTextBoxEditor() {
        guard let editor = inlineTextEditor, let page = editor.page, let window = editor.window,
              window.firstResponder !== editor.textView else { return }
        let textView = editor.textView
        guard window.makeFirstResponder(textView) else { return }
        if let pending = pendingTextCaret, pending.page === page {
            let point = textView.convert(convert(pending.point, from: page), from: self)
            let index = textView.characterIndexForInsertion(at: point)
            textView.setSelectedRange(NSRange(location: min(index, (textView.string as NSString).length), length: 0))
            pendingTextCaret = nil
        } else {
            textView.selectAll(nil)
        }
    }

    func dismissTextBoxEditor() {
        let editedPage = inlineTextEditor?.page
        coordinator?.parent.onFreeTextEditingEnded?()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let editedPage {
            annotationsChanged(on: editedPage)
        }
        dismissTextBoxInput()
        CATransaction.commit()
    }

    /// Clears the native editor and selection while the session update propagates through SwiftUI.
    public func dismissTextBoxInput() {
        finishTextBoxInput()
        clearTextBoxSelection()
    }

    /// Ends the local editor immediately while the updated session propagates through SwiftUI.
    public func finishTextBoxInput() {
        coordinator?.parent.textBoxEditing = nil
        clearInlineTextEditor()
    }

    private func clearTextBoxSelection() {
        guard let coordinator else { return }
        let needsRedraw = !coordinator.parent.selectedTextBoxes.isEmpty
        coordinator.parent.selectedTextBoxes.removeAll()
        if !cancelTextBoxResize() { positionTextBoxGrips() }
        if needsRedraw { coordinator.updatePageOverlays() }
    }

    /// Handles a click while a text box is selected. Returns true if the click only deselects.
    public func dismissTextBoxSelectionOnClick(_ event: NSEvent) -> Bool {
        guard !isTextBoxResizeGrip(atWindowPoint: event.locationInWindow, on: selectedTextBox?.page) else {
            return false
        }
        let point = convert(event.locationInWindow, from: nil)
        var canPlaceTextBox = false
        if let page = page(for: point, nearest: false) {
            let pagePoint = convert(point, to: page)
            let annotation = PDFDocumentEngine.movableAnnotation(at: pagePoint, on: page)
            if let annotation, annotation.type == "FreeText" {
                let isSelected = coordinator?.parent.selectedTextBoxes.contains { $0 === annotation } == true
                let canSelect = event.type == .leftMouseDown && [.browse, .freeText].contains(interactionMode)
                if isSelected || canSelect { return false }
            }
            canPlaceTextBox = annotation == nil && page.bounds(for: displayBox).contains(pagePoint)
        }

        coordinator?.parent.onTextBoxSelectionChanged?(nil, false)
        clearTextBoxSelection()
        return event.type == .leftMouseDown && interactionMode == .freeText && canPlaceTextBox
    }

    private func clearInlineTextEditor() {
        guard let editor = inlineTextEditor else { return }
        (editor.superview as? PDFPageOverlayView)?.setInlineTextEditor(nil)
        editor.removeFromSuperview()
        inlineTextEditor = nil
    }

    func handleTextBoxKeyDown(_ event: NSEvent) -> Bool {
        guard [.browse, .freeText].contains(interactionMode), let annotation = selectedTextBox,
              let page = annotation.page, page.document === document, inlineTextEditor == nil,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        let distance: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let delta: CGPoint
        switch event.keyCode {
        case 51, 117:
            coordinator?.parent.onTextBoxChanged?(annotation, nil, page, displayBox)
            coordinator?.parent.onTextBoxSelectionChanged?(nil, false)
            positionTextBoxGrips()
            return true
        case 123: delta = CGPoint(x: -distance, y: 0)
        case 124: delta = CGPoint(x: distance, y: 0)
        case 125: delta = CGPoint(x: 0, y: -distance)
        case 126: delta = CGPoint(x: 0, y: distance)
        default:
            return false
        }
        let origin = convert(annotation.bounds.origin, from: page)
        let destination = convert(CGPoint(x: origin.x + delta.x * scaleFactor, y: origin.y + delta.y * scaleFactor), to: page)
        coordinator?.parent.onTextBoxChanged?(annotation, CGRect(origin: destination, size: annotation.bounds.size), page, displayBox)
        positionTextBoxGrips()
        return true
    }

    func cancelTextBoxResize() -> Bool {
        guard activeTextBoxResize != nil else { return false }
        activeTextBoxResize = nil
        clearDragSelectionLayer()
        updateInlineTextGeometry()
        positionTextBoxGrips()
        return true
    }

    public func isTextBoxEditingControl(atWindowPoint point: NSPoint) -> Bool {
        guard let editor = inlineTextEditor, !editor.isHiddenOrHasHiddenAncestor else { return false }
        return editor.bounds.contains(editor.convert(point, from: nil)) || isTextBoxResizeGrip(atWindowPoint: point, on: editor.page)
    }

    private func isTextBoxResizeGrip(atWindowPoint point: NSPoint, on page: PDFPage?) -> Bool {
        guard let page, let overlay = coordinator?.overlay(for: page), !overlay.isHiddenOrHasHiddenAncestor else {
            return false
        }
        return overlay.containsVisibleResizeGrip(at: overlay.convert(point, from: nil))
    }

    func finishTextBoxPlacement(_ event: NSEvent) -> Bool {
        guard let placement = pendingTextBoxPlacement else { return false }
        pendingTextBoxPlacement = nil
        let end = convert(event.locationInWindow, from: nil)
        if let document, placement.page.document === document, interactionMode == .freeText {
            let page = placement.page
            let bounds: CGRect
            if hypot(end.x - placement.viewPoint.x, end.y - placement.viewPoint.y) < 5 {
                let clickBox = CGRect(x: placement.viewPoint.x, y: placement.viewPoint.y - 28 * scaleFactor,
                                      width: 140 * scaleFactor, height: 28 * scaleFactor)
                bounds = convert(clickBox, to: page)
            } else {
                let start = placement.viewPoint
                let screenBox = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                                       width: abs(start.x - end.x), height: abs(start.y - end.y))
                bounds = convert(screenBox, to: page)
            }
            coordinator?.parent.onFreeTextRequested?(bounds, document.index(for: page), displayBox)
        }
        return true
    }
}
