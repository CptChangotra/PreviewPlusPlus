import AppKit
import PDFKit
import PreviewCore
import PreviewPDF

extension WorkspaceSessionController {
    func recognizePDFText(for tab: TabState) async {
        let url = tab.fileURL
        let worker = Task.detached(priority: .utility) {
            (try? DocumentTextRecognition.scannedPDFPages(at: url)) ?? [:]
        }
        let pages = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard !Task.isCancelled, tabs.contains(where: { $0.id == tab.id && $0.fileURL == url }) else { return }
        pdfRecognizedPages[tab.id] = pages
    }

    /// Triggers Highlight / Underline / Strikethrough:
    /// applies immediately if text is selected, and keeps the tool persistently armed until Esc.
    public func triggerPDFMarkup(_ mode: PDFInteractionMode) {
        guard let subtype = mode.markupSubtype, editablePDFDocument() != nil else { return }
        if let selection = activePDFSelection,
           !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyArmedPDFMarkup(selection, subtype: subtype)
        }
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        pdfInteractionMode = mode
        let shortcut = mode.usesFixedBlackMarkup ? "Esc to exit" : "Esc to exit • ⌥↑/↓ color"
        showStatus("\(mode.displayLabel) (\(shortcut))")
    }

    public func applyArmedPDFMarkup(_ selection: PDFSelection, subtype: PDFAnnotationSubtype) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        if subtype == .highlight {
            let removed = coordinator.pdfEngine.highlights(overlapping: selection)
            if !removed.isEmpty {
                for (page, annotation) in removed { page.removeAnnotation(annotation) }
                registerAnnotationsRedo(removed, actionName: "Remove Highlight", tabID: tab.id)
                markPDFDirty(tab.id)
                activePDFSelection = nil
                return
            }
        }
        let added = coordinator.pdfEngine.addMarkup(
            subtype: subtype,
            for: selection,
            color: pdfHighlightColor,
            in: doc
        )
        if !added.isEmpty {
            registerAnnotationsUndo(added, actionName: "Markup", tabID: tab.id)
            markPDFDirty(tab.id)
            activePDFSelection = nil
        }
    }

    public func addStickyNote(text: String, at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        do {
            let note = try coordinator.pdfEngine.addStickyNote(
                text: text,
                at: point,
                onPageAt: pageIndex,
                in: doc,
                color: pdfHighlightColor.solidNSColor
            )
            registerAnnotationsUndo([note], actionName: "Sticky Note", tabID: tab.id)
            markPDFDirty(tab.id)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    func editStickyNote(_ annotation: PDFAnnotation, text: String) {
        guard let (tab, document) = editablePDFDocument(), annotation.page?.document === document,
              annotation.contents != text else { return }
        let oldText = annotation.contents ?? ""
        annotation.contents = text
        registerUndoStep(in: tab.id, actionName: "Edit Sticky Note") { manager in
            manager.registerUndo(withTarget: self) { target in
                target.editStickyNote(annotation, text: oldText)
            }
        }
        markPDFDirty(tab.id)
    }

    var activeFreeTextSession: TextBoxController.EditingSession? { textBoxController.editing }

    public func startFreeTextBox(at point: CGPoint, onPageAt pageIndex: Int) {
        startFreeTextBox(in: CGRect(x: point.x, y: point.y - 28, width: 140, height: 28),
                         onPageAt: pageIndex, displayBox: .cropBox)
    }

    func startFreeTextBox(in bounds: CGRect, onPageAt pageIndex: Int, displayBox: PDFDisplayBox) {
        finishFreeTextEditing()
        guard let (tab, document) = editablePDFDocument() else { return }
        guard textBoxController.begin(tabID: tab.id, document: document, pageIndex: pageIndex,
                                      displayBox: displayBox, bounds: bounds, style: TextBoxPreferences.load()) else {
            showStatus("The text box could not be added to this page.")
            return
        }
    }

    public func editExistingFreeText(_ annotation: PDFAnnotation, onPageAt pageIndex: Int) {
        editExistingFreeText(annotation, onPageAt: pageIndex, displayBox: .cropBox)
    }

    func editExistingFreeText(_ annotation: PDFAnnotation, onPageAt pageIndex: Int, displayBox: PDFDisplayBox) {
        guard activeFreeTextSession?.annotation !== annotation else { return }
        finishFreeTextEditing()
        guard let (tab, document) = editablePDFDocument() else { return }
        if textBoxController.begin(tabID: tab.id, document: document, pageIndex: pageIndex,
                                   displayBox: displayBox, annotation: annotation) {
            pdfInteractionMode = .freeText
            textBoxController.select(annotation, in: tab.id)
        }
    }

    public func updateActiveFreeText(text: String? = nil, style: TextBoxStyle? = nil) {
        textBoxController.update(text: text, style: style)
    }

    public func finishFreeTextEditing() {
        commitFreeTextEditing(keepSelection: true)
    }

    func dismissTextBoxSelection() {
        commitFreeTextEditing(keepSelection: false)
        textBoxController.clearSelection()
    }

    private func commitFreeTextEditing(keepSelection: Bool) {
        guard let tabID = activeFreeTextSession?.tabID else { return }
        guard let document = pdfDocuments[tabID] else {
            textBoxController.cancelEditing()
            return
        }
        let annotation = textBoxController.commit(document: document, undoManager: undoManager(for: tabID)) { [weak self] in
            self?.textBoxDidChange(in: tabID)
        }
        if keepSelection { textBoxController.select(annotation, in: tabID) }
        textBoxController.setArmed(pdfInteractionMode == .freeText)
    }

    func cancelFreeTextEditing(for tabID: UUID) {
        if activeFreeTextSession?.tabID == tabID { textBoxController.cancelEditing() }
    }

    func resizeActiveFreeText(to bounds: CGRect) {
        textBoxController.update(bounds: bounds)
    }

    func changePDFTextBox(
        _ annotation: PDFAnnotation, bounds: CGRect?, on page: PDFPage,
        displayBox: PDFDisplayBox, tabID: UUID
    ) {
        guard let document = pdfDocuments[tabID], page.document === document else { return }
        if activeFreeTextSession?.annotation === annotation, bounds == nil {
            textBoxController.cancelEditing()
        }
        textBoxController.change(annotation, bounds: bounds, on: page, displayBox: displayBox,
                                 undoManager: undoManager(for: tabID)) { [weak self] in
            self?.textBoxDidChange(in: tabID)
        }
    }

    public func addFreeText(_ text: String, at point: CGPoint, onPageAt pageIndex: Int) {
        startFreeTextBox(at: point, onPageAt: pageIndex)
        updateActiveFreeText(text: text)
        finishFreeTextEditing()
    }

    func selectedTextBoxes(in tabID: UUID) -> [PDFAnnotation] {
        guard let selection = textBoxController.selection, selection.tabID == tabID,
              let document = pdfDocuments[tabID] else { return [] }
        return selection.annotations.filter { $0.page?.document === document }
    }

    var inspectorTextBoxStyle: TextBoxStyle? {
        if let editing = activeFreeTextSession { return editing.draft.style }
        guard let tabID = activeTab?.id else { return nil }
        return selectedTextBoxes(in: tabID).last.map(TextBoxStyle.init(annotation:))
    }

    func updateInspectorTextBoxStyle(_ style: TextBoxStyle) {
        if activeFreeTextSession != nil {
            textBoxController.update(style: style)
            return
        }
        guard let (tab, document) = editablePDFDocument(), textBoxController.selection?.tabID == tab.id else { return }
        textBoxController.updateSelectionStyle(style, in: document, displayBox: .cropBox,
                                              undoManager: undoManager(for: tab.id)) { [weak self] in
            self?.textBoxDidChange(in: tab.id)
        }
    }

    func applyInspectorTextBoxFormat(_ format: (inout TextBoxStyle) -> Void) {
        if var style = activeFreeTextSession?.draft.style {
            format(&style)
            textBoxController.update(style: style)
            return
        }
        guard let (tab, document) = editablePDFDocument(), textBoxController.selection?.tabID == tab.id else { return }
        textBoxController.formatSelection(in: document, displayBox: .cropBox, undoManager: undoManager(for: tab.id),
                                          apply: format) { [weak self] in
            self?.textBoxDidChange(in: tab.id)
        }
    }

    private func textBoxDidChange(in tabID: UUID) {
        undoStateVersion += 1
        refreshPDFDirtyBySnapshot(tabID)
    }
}
