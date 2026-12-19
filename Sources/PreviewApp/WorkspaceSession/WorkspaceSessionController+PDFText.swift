import AppKit
import PDFKit
import PreviewCore
import PreviewPDF

/// A query change can reuse the same scan. Document changes must start a fresh one.
struct PDFSearchScan: Equatable {
    let tabID: UUID
    let url: URL
    let documentID: ObjectIdentifier
    let revision: Int
}

extension WorkspaceSessionController {
    func searchScan(for tab: TabState, focused: Bool) -> PDFSearchScan? {
        guard focused, isFindPresented, !findQuery.isEmpty,
              let document = pdfDocuments[tab.id], !document.isLocked,
              !findOptions.regularExpression || !findExpressionInvalid else { return nil }
        return PDFSearchScan(tabID: tab.id, url: tab.fileURL, documentID: ObjectIdentifier(document),
                             revision: pdfOCRRevisions[tab.id, default: 0])
    }

    func recognizePDFText(for request: PDFSearchScan) async {
        guard pdfSearchResult?.request != request else { return }
        if coordinator.usesPersistentAppServices {
            do { try await Task.sleep(for: .milliseconds(150)) }
            catch { return }
        }
        let worker = Task.detached(priority: .utility) {
            (try? DocumentTextRecognition.scannedPDFPages(at: request.url)) ?? [:]
        }
        let pages = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard !Task.isCancelled, let tab = activeTab, searchScan(for: tab, focused: true) == request else { return }
        pdfSearchResult = (request, pages)
    }

    /// Triggers Highlight / Underline / Strikethrough:
    /// applies immediately if text is selected; toggles off to Browse if already active with no selection.
    public func triggerPDFMarkup(_ mode: PDFInteractionMode) {
        guard let subtype = mode.markupSubtype, editablePDFDocument() != nil else { return }
        if let selection = activePDFSelection,
           !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyArmedPDFMarkup(selection, subtype: subtype)
            if activeFreeTextSession != nil { finishFreeTextEditing() }
            pdfInteractionMode = mode
            textBoxController.setArmed(false)
            let shortcut = mode.usesFixedBlackMarkup ? "Esc to exit" : "Esc to exit • ⌥↑/↓ color"
            showStatus("\(mode.displayLabel) (\(shortcut))")
            return
        }
        if pdfInteractionMode == mode {
            deactivateCurrentPDFTool()
            return
        }
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        pdfInteractionMode = mode
        textBoxController.setArmed(false)
        pendingSignatureForPlacement = nil
        pendingImageForPlacement = nil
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

    public func deleteStickyNote(_ annotation: PDFAnnotation, tabID: UUID? = nil) {
        let resolvedTabID = tabID ?? activeTab?.id
        guard let resolvedTabID,
              let doc = pdfDocuments[resolvedTabID],
              !doc.isEncrypted, !doc.isLocked, doc.allowsCommenting,
              annotation.type == "Text",
              let page = annotation.page, page.document === doc else { return }
        page.removeAnnotation(annotation)
        registerAnnotationRemovalUndo(annotation, on: page, actionName: "Delete Sticky Note", tabID: resolvedTabID)
        markPDFDirty(resolvedTabID)
    }

    var activeFreeTextSession: TextBoxController.EditingSession? { textBoxController.editing }

    public func startFreeTextBox(at point: CGPoint, onPageAt pageIndex: Int) {
        startFreeTextBox(in: CGRect(x: point.x, y: point.y - 28, width: 140, height: 28),
                         onPageAt: pageIndex, displayBox: .cropBox)
    }

    func startFreeTextBox(in bounds: CGRect, onPageAt pageIndex: Int, displayBox: PDFDisplayBox) {
        finishFreeTextEditing()
        guard let (tab, document) = editablePDFDocument() else { return }
        var rng = SystemRandomNumberGenerator()
        let baseStyle = toolTextBoxStyle ?? TextBoxPreferences.load()
        let (sanitized, notice) = TextBoxPreferences.sanitizeStyle(
            baseStyle,
            adjustingTextWhenConflicting: true,
            using: &rng
        )
        textBoxConflictNotice = notice
        guard textBoxController.begin(tabID: tab.id, document: document, pageIndex: pageIndex,
                                      displayBox: displayBox, bounds: bounds, style: sanitized) else {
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

    public struct TextBoxInspectionState: Equatable {
        public let selectionCount: Int
        public let representativeStyle: TextBoxStyle
        public let isFontMixed: Bool
        public let isSizeMixed: Bool
        public let isTextColorMixed: Bool
        public let isAlignmentMixed: Bool
        public let isFillMixed: Bool
        public let isBorderEnabledMixed: Bool
        public let isBorderWidthMixed: Bool
        public let isDashedMixed: Bool

        public var isAnyMixed: Bool {
            isFontMixed || isSizeMixed || isTextColorMixed || isAlignmentMixed
                || isFillMixed || isBorderEnabledMixed || isBorderWidthMixed || isDashedMixed
        }
    }

    public var isTextBoxPanelVisible: Bool {
        if activeFreeTextSession != nil { return true }
        if pdfInteractionMode == .freeText { return true }
        guard let tabID = activeTab?.id else { return false }
        return !selectedTextBoxes(in: tabID).isEmpty
    }

    public var textBoxInspectionState: TextBoxInspectionState {
        if let editing = activeFreeTextSession {
            return TextBoxInspectionState(
                selectionCount: 1,
                representativeStyle: editing.draft.style,
                isFontMixed: false,
                isSizeMixed: false,
                isTextColorMixed: false,
                isAlignmentMixed: false,
                isFillMixed: false,
                isBorderEnabledMixed: false,
                isBorderWidthMixed: false,
                isDashedMixed: false
            )
        }
        guard let tabID = activeTab?.id else {
            let tool = toolTextBoxStyle ?? TextBoxPreferences.load()
            return TextBoxInspectionState(
                selectionCount: 0, representativeStyle: tool,
                isFontMixed: false, isSizeMixed: false, isTextColorMixed: false,
                isAlignmentMixed: false, isFillMixed: false, isBorderEnabledMixed: false,
                isBorderWidthMixed: false, isDashedMixed: false
            )
        }
        let selected = selectedTextBoxes(in: tabID)
        if selected.isEmpty {
            let tool = toolTextBoxStyle ?? TextBoxPreferences.load()
            return TextBoxInspectionState(
                selectionCount: 0, representativeStyle: tool,
                isFontMixed: false, isSizeMixed: false, isTextColorMixed: false,
                isAlignmentMixed: false, isFillMixed: false, isBorderEnabledMixed: false,
                isBorderWidthMixed: false, isDashedMixed: false
            )
        }

        let styles = selected.map(TextBoxStyle.init(annotation:))
        let first = styles[0]
        return TextBoxInspectionState(
            selectionCount: styles.count,
            representativeStyle: styles.last ?? first,
            isFontMixed: styles.contains { $0.font.fontName != first.font.fontName },
            isSizeMixed: styles.contains { abs($0.font.pointSize - first.font.pointSize) >= 0.01 },
            isTextColorMixed: styles.contains { !TextBoxColorMath.colorsEqual($0.textColor, first.textColor) },
            isAlignmentMixed: styles.contains { $0.alignment != first.alignment },
            isFillMixed: styles.contains { s in
                switch (s.fill, first.fill) {
                case (nil, nil): return false
                case (let a?, let b?): return !TextBoxColorMath.colorsEqual(a, b)
                default: return true
                }
            },
            isBorderEnabledMixed: styles.contains { ($0.borderWidth > 0) != (first.borderWidth > 0) },
            isBorderWidthMixed: styles.contains { abs($0.borderWidth - first.borderWidth) >= 0.01 },
            isDashedMixed: styles.contains { $0.borderDash.isEmpty != first.borderDash.isEmpty }
        )
    }

    func selectedTextBoxes(in tabID: UUID) -> [PDFAnnotation] {
        guard let selection = textBoxController.selection, selection.tabID == tabID,
              let document = pdfDocuments[tabID] else { return [] }
        return selection.annotations.filter { $0.page?.document === document }
    }

    public var inspectorTextBoxStyle: TextBoxStyle? {
        if let editing = activeFreeTextSession { return editing.draft.style }
        if let tabID = activeTab?.id, let last = selectedTextBoxes(in: tabID).last {
            _ = pdfAnnotationRevisions[tabID, default: 0]
            return TextBoxStyle(annotation: last)
        }
        return nil
    }

    var currentTextBoxTextColor: NSColor {
        (inspectorTextBoxStyle ?? toolTextBoxStyle ?? TextBoxPreferences.load()).textColor
    }

    func cycleTextBoxTextColor(by delta: Int, defaults: UserDefaults = .standard) -> Bool {
        guard delta != 0, !isActivePDFReadOnly else { return false }
        var colors: [NSColor] = []
        for color in TextBoxPreferences.loadTextPalette(defaults: defaults) {
            if !colors.contains(where: { TextBoxColorMath.colorsEqual($0, color) }) {
                colors.append(color)
            }
        }
        let current = currentTextBoxTextColor
        let index = colors.firstIndex { TextBoxColorMath.colorsEqual($0, current) } ?? (delta > 0 ? -1 : 0)
        let count = colors.count
        guard count > 0 else { return false }
        let next = ((index + delta % count) % count + count) % count
        applyTextBoxTextColor(colors[next], defaults: defaults)
        return true
    }

    func updateInspectorTextBoxStyle(_ style: TextBoxStyle) {
        if activeFreeTextSession != nil {
            textBoxController.update(style: style)
            return
        }
        if let (tab, document) = editablePDFDocument(), textBoxController.selection?.tabID == tab.id {
            textBoxController.updateSelectionStyle(style, in: document, displayBox: .cropBox,
                                                  undoManager: undoManager(for: tab.id)) { [weak self] in
                self?.textBoxDidChange(in: tab.id)
            }
            return
        }
        if pdfInteractionMode == .freeText {
            toolTextBoxStyle = style
        }
    }

    public func applyInspectorTextBoxFormat(_ format: (inout TextBoxStyle) -> Void) {
        if var style = activeFreeTextSession?.draft.style {
            format(&style)
            textBoxController.update(style: style)
            return
        }
        if let (tab, document) = editablePDFDocument(), textBoxController.selection?.tabID == tab.id {
            textBoxController.formatSelection(in: document, displayBox: .cropBox, undoManager: undoManager(for: tab.id),
                                              apply: format) { [weak self] in
                self?.textBoxDidChange(in: tab.id)
            }
            return
        }
        if pdfInteractionMode == .freeText {
            var style = toolTextBoxStyle ?? TextBoxPreferences.load()
            format(&style)
            toolTextBoxStyle = style
        }
    }

    public func applyTextBoxTextColor(
        _ newColor: NSColor,
        defaults: UserDefaults = .standard
    ) {
        var rng = SystemRandomNumberGenerator()
        applyTextBoxTextColor(newColor, defaults: defaults, rng: &rng)
    }

    public func applyTextBoxTextColor(
        _ newColor: NSColor,
        defaults: UserDefaults = .standard,
        rng: inout some RandomNumberGenerator
    ) {
        let fillPalette = TextBoxPreferences.loadFillPalette(defaults: defaults)
        var notice: String?
        // Sample pre-resolution fill using representative style when single-color, or resolve per-box inside format block.
        let pickedFillFallback: NSColor? = TextBoxColorMath.resolveConflictColor(against: newColor, palette: fillPalette, using: &rng)
        applyInspectorTextBoxFormat { style in
            style.textColor = newColor
            if TextBoxColorMath.isConflict(textColor: newColor, fill: style.fill) {
                style.fill = pickedFillFallback
                notice = "Fill color changed to avoid matching text"
            }
        }
        textBoxConflictNotice = notice
    }

    public func applyTextBoxFillColor(
        _ newFill: NSColor?,
        defaults: UserDefaults = .standard
    ) {
        var rng = SystemRandomNumberGenerator()
        applyTextBoxFillColor(newFill, defaults: defaults, rng: &rng)
    }

    public func applyTextBoxFillColor(
        _ newFill: NSColor?,
        defaults: UserDefaults = .standard,
        rng: inout some RandomNumberGenerator
    ) {
        let textPalette = TextBoxPreferences.loadTextPalette(defaults: defaults)
        var notice: String?
        let pickedTextFallback: NSColor? = newFill.flatMap {
            TextBoxColorMath.resolveConflictColor(against: $0, palette: textPalette, using: &rng)
        }
        applyInspectorTextBoxFormat { style in
            style.fill = newFill
            if let newFill, TextBoxColorMath.isConflict(textColor: style.textColor, fill: newFill), let picked = pickedTextFallback {
                style.textColor = picked
                notice = "Text color changed to avoid matching fill"
            }
        }
        textBoxConflictNotice = notice
    }

    func applyTextBoxPreset(
        _ preset: TextBoxPreset,
        defaults: UserDefaults = .standard
    ) {
        var rng = SystemRandomNumberGenerator()
        applyTextBoxPreset(preset, defaults: defaults, rng: &rng)
    }

    func applyTextBoxPreset(
        _ preset: TextBoxPreset,
        defaults: UserDefaults = .standard,
        rng: inout some RandomNumberGenerator
    ) {
        let (sanitized, notice) = TextBoxPreferences.sanitizeStyle(
            preset.style,
            adjustingTextWhenConflicting: true,
            textPalette: TextBoxPreferences.loadTextPalette(defaults: defaults),
            fillPalette: TextBoxPreferences.loadFillPalette(defaults: defaults),
            using: &rng
        )
        applyInspectorTextBoxFormat { style in
            style = sanitized
        }
        textBoxConflictNotice = notice
    }

    public func beginTextBoxHoldFormat() {
        if activeFreeTextSession == nil,
           let (tab, document) = editablePDFDocument(),
           textBoxController.selection?.tabID == tab.id {
            textBoxController.beginCoalescedFormatHold(in: document)
        }
    }

    public func stepTextBoxSizeHold(delta: CGFloat) {
        let clampedApply: (inout TextBoxStyle) -> Void = { style in
            let nextSize = min(400, max(4, (style.font.pointSize + delta)))
            let rounded = (nextSize * 2).rounded() / 2
            style.font = NSFont(descriptor: style.font.fontDescriptor, size: rounded) ?? style.font.withSize(rounded)
        }
        if var draftStyle = activeFreeTextSession?.draft.style {
            clampedApply(&draftStyle)
            textBoxController.update(style: draftStyle)
            return
        }
        if let (tab, document) = editablePDFDocument(), textBoxController.selection?.tabID == tab.id {
            textBoxController.stepCoalescedFormatHold(in: document, displayBox: .cropBox, apply: clampedApply) { [weak self] in
                guard let self else { return }
                self.pdfAnnotationRevisions[tab.id, default: 0] += 1
            }
            return
        }
        if pdfInteractionMode == .freeText {
            var style = toolTextBoxStyle ?? TextBoxPreferences.load()
            clampedApply(&style)
            toolTextBoxStyle = style
        }
    }

    public func stepTextBoxBorderWidthHold(delta: CGFloat) {
        let clampedApply: (inout TextBoxStyle) -> Void = { style in
            guard style.borderWidth > 0 else { return }
            let nextWidth = min(20, max(0.5, style.borderWidth + delta))
            let rounded = (nextWidth * 2).rounded() / 2
            style.borderWidth = rounded
            TextBoxPreferences.saveLastBorderWidth(rounded)
            if !style.borderDash.isEmpty {
                style.borderDash = TextBoxStyle.scaledDashPattern(forLineWidth: rounded)
            }
        }
        if var draftStyle = activeFreeTextSession?.draft.style {
            clampedApply(&draftStyle)
            textBoxController.update(style: draftStyle)
            return
        }
        if let (tab, document) = editablePDFDocument(), textBoxController.selection?.tabID == tab.id {
            textBoxController.stepCoalescedFormatHold(in: document, displayBox: .cropBox, apply: clampedApply) { [weak self] in
                guard let self else { return }
                self.pdfAnnotationRevisions[tab.id, default: 0] += 1
            }
            return
        }
        if pdfInteractionMode == .freeText {
            var style = toolTextBoxStyle ?? TextBoxPreferences.load()
            clampedApply(&style)
            toolTextBoxStyle = style
        }
    }

    public func endTextBoxHoldFormat(actionName: String = "Format Text Boxes") {
        if let (tab, document) = editablePDFDocument(), textBoxController.selection?.tabID == tab.id {
            textBoxController.endCoalescedFormatHold(in: document, undoManager: undoManager(for: tab.id), actionName: actionName) { [weak self] in
                self?.textBoxDidChange(in: tab.id)
            }
        }
    }

    private func textBoxDidChange(in tabID: UUID) {
        undoStateVersion += 1
        refreshPDFDirtyBySnapshot(tabID)
    }
}
