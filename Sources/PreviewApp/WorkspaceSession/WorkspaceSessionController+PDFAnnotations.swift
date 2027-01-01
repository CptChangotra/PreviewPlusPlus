import AppKit
import PDFKit
import PreviewCore
import PreviewPDF
import UniformTypeIdentifiers

extension WorkspaceSessionController {
    public func disarmAllTools() {
        pdfInteractionMode = .browse
        previousPDFInteractionMode = .browse
        pendingSignatureForPlacement = nil
        pendingImageForPlacement = nil
        finishFreeTextEditing()
        textBoxController.setArmed(false)
        if let tabID = activeTab?.id { textBoxController.select(nil, in: tabID) }
        imageObjectController.cancel()
        imageObjectController.clearSelection()
        armedMarkdownFormat = nil
    }

    public func handlePDFEscape() {
        disarmAllTools()
    }

    public func deactivateCurrentPDFTool() {
        if activeFreeTextSession != nil {
            finishFreeTextEditing()
        }
        pdfInteractionMode = .browse
        previousPDFInteractionMode = .browse
        pendingSignatureForPlacement = nil
        pendingImageForPlacement = nil
        textBoxController.setArmed(false)
    }

    public func toggleSignatureTool() {
        guard activeTab?.kind == .pdf else { return }
        if pdfInteractionMode == .placeSignature {
            deactivateCurrentPDFTool()
            return
        }
        guard editablePDFDocument(changingPages: true) != nil else { return }
        if let first = coordinator.savedSignatures.first {
            armSignaturePlacement(first)
        } else {
            isSignaturePadPresented = true
        }
    }

    /// Saves an image of a signature and gets it ready to place, so importing leads straight to signing.
    public func importSignature(from url: URL) async {
        do {
            let png = try await SignatureImage.load(url)
            let name = url.deletingPathExtension().lastPathComponent
            let problem = coordinator.saveNewSignature(name: name, pngData: png)
            if editablePDFDocument() != nil, let saved = coordinator.savedSignatures.first {
                armSignaturePlacement(saved)
            } else {
                showStatus("Saved signature “\(name)”")
            }
            if let problem { showStatus(problem, duration: 6) }
        } catch {
            showStatus(error.localizedDescription, duration: 6)
        }
    }

    public func toggleSignaturePlacement(_ signature: SavedSignature) {
        if pdfInteractionMode == .placeSignature && pendingSignatureForPlacement?.id == signature.id {
            deactivateCurrentPDFTool()
            return
        }
        armSignaturePlacement(signature)
    }

    public func armSignaturePlacement(_ signature: SavedSignature) {
        guard editablePDFDocument(changingPages: true) != nil else { return }
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        pendingSignatureForPlacement = signature
        pendingImageForPlacement = nil
        pdfInteractionMode = .placeSignature
        textBoxController.setArmed(false)
        showStatus("Click anywhere on the PDF page to sign (Esc to exit)")
    }

    public func activePDFDocument() -> (tab: TabState, doc: PDFDocument)? {
        guard let tab = activeTab, tab.kind == .pdf, let doc = pdfDocuments[tab.id] else { return nil }
        return (tab, doc)
    }

    public var isActivePDFReadOnly: Bool {
        guard let (_, doc) = activePDFDocument() else { return false }
        return !doc.canBeAnnotated
    }

    /// `changingPages` covers whatever adds, removes, turns or replaces a page. A protected PDF can allow notes but
    /// not that, and PDFKit then drops the page without an error.
    func editablePDFDocument(changingPages: Bool = false) -> (tab: TabState, doc: PDFDocument)? {
        guard let active = activePDFDocument() else { return nil }
        guard active.doc.canBeAnnotated else {
            showStatus("This PDF is read-only or locked.")
            return nil
        }
        guard !changingPages || active.doc.allowsDocumentAssembly else {
            showStatus("This PDF doesn’t allow changes to its pages.")
            return nil
        }
        if changingPages { PDFDocumentEngine.resolveOutline(of: active.doc) }
        return active
    }

    public func togglePDFInteractionMode(_ mode: PDFInteractionMode) {
        if mode != .browse, isActivePDFReadOnly {
            showStatus("This PDF is read-only or locked.")
            return
        }
        if mode == .freeText, pdfInteractionMode == .freeText, activeFreeTextSession != nil {
            // First click on Text Box button commits focused text and keeps tool active.
            finishFreeTextEditing()
            return
        }
        if pdfInteractionMode == mode {
            deactivateCurrentPDFTool()
            return
        }
        armPDFInteractionMode(mode)
    }

    /// Arms a PDF annotation mode persistently; clicking the active tool again or pressing Esc returns to Browse mode.
    public func armPDFInteractionMode(_ mode: PDFInteractionMode) {
        if mode != .browse, isActivePDFReadOnly {
            showStatus("This PDF is read-only or locked.")
            return
        }
        if mode == .redact, activePDFDocument()?.doc.isEncrypted == true {
            showStatus("A password-protected PDF can’t be redacted.")
            return
        }
        if mode != .freeText, activeFreeTextSession != nil {
            finishFreeTextEditing()
        }
        pdfInteractionMode = mode
        textBoxController.setArmed(mode == .freeText)
        if mode != .placeSignature {
            pendingSignatureForPlacement = nil
        }
        if mode != .placeImage {
            pendingImageForPlacement = nil
        }
        if mode == .redact {
            showStatus("Drag over sensitive content, then export a redacted copy.")
        } else if mode == .eraseInk {
            showStatus("Eraser — click or drag ink strokes (⌥ swaps mode • Esc to exit)")
        } else if mode != .browse {
            let shortcut = mode.usesFixedBlackMarkup ? "Esc to exit" : "Esc to exit • ⌥↑/↓ color"
            showStatus("\(mode.displayLabel) (\(shortcut))")
        }
    }

    /// Cycles the active annotation tool's color when Option+Up / Option+Down is pressed.
    @discardableResult
    public func cycleActiveAnnotationColor(by delta: Int) -> Bool {
        guard let kind = activeTab?.kind, kind == .pdf || kind == .epub else { return false }
        if kind == .epub && Self.epubKind(for: pdfInteractionMode) == nil {
            return false
        }
        switch pdfInteractionMode {
        case .placeSignature, .placeImage, .eraseInk, .redact, .underline, .strikeOut:
            return false
        case .browse:
            guard inspectorTextBoxStyle != nil else { return false }
            return cycleTextBoxTextColor(by: delta)
        case .freeText:
            return cycleTextBoxTextColor(by: delta)
        case .highlight, .ink, .stickyNote, .rectangle, .ellipse, .line, .arrow:
            pdfHighlightColor = pdfHighlightColor.stepped(by: delta)
            showStatus("\(pdfInteractionMode.displayLabel) • Color: \(pdfHighlightColor.displayName)")
            return true
        }
    }

    public var activeAnnotationCursorColor: NSColor {
        switch pdfInteractionMode {
        case .browse, .eraseInk:
            return .clear
        case .redact:
            return .clear
        case .underline, .strikeOut:
            return .black
        case .highlight, .ink, .stickyNote, .rectangle, .ellipse, .line, .arrow:
            return pdfHighlightColor.solidNSColor
        case .freeText:
            return currentTextBoxTextColor
        case .placeSignature, .placeImage:
            return .systemBlue
        }
    }

    func annotationIndicatorColor(usesDarkPages: Bool) -> NSColor {
        let color = activeAnnotationCursorColor
        guard pdfInteractionMode == .freeText else { return color }
        return PDFPageAppearance.displayColor(color, usesDarkPages: usesDarkPages)
    }

    public func activePDFAnnotations() -> [PDFAnnotationEntry] {
        _ = pdfAnnotationRevisions
        _ = pdfRevisions
        guard let (_, doc) = activePDFDocument() else { return [] }
        return coordinator.pdfEngine.collectAnnotations(in: doc)
    }

    public func deletePDFAnnotation(_ entry: PDFAnnotationEntry) {
        guard let (tab, _) = editablePDFDocument(),
              let page = entry.annotation.page else { return }
        if entry.annotation.type == "FreeText" {
            changePDFTextBox(entry.annotation, bounds: nil, on: page, displayBox: .cropBox, tabID: tab.id)
            return
        }
        page.removeAnnotation(entry.annotation)
        registerAnnotationRemovalUndo(entry.annotation, on: page, actionName: "Delete \(entry.kindLabel)", tabID: tab.id)
        markPDFDirty(tab.id)
    }

    public func movePDFAnnotation(
        _ annotation: PDFAnnotation,
        fromPageIndex: Int,
        originalBounds: CGRect,
        toPageIndex: Int,
        finalBounds: CGRect,
        tabID: UUID
    ) {
        guard let doc = pdfDocuments[tabID],
              doc.canBeAnnotated,
              let sourcePage = doc.page(at: fromPageIndex),
              let targetPage = doc.page(at: toPageIndex) else { return }
        coordinator.pdfEngine.moveAnnotation(annotation, from: sourcePage, to: targetPage, newBounds: finalBounds)
        registerAnnotationMoveUndo(
            annotation,
            from: sourcePage,
            originalBounds: originalBounds,
            to: targetPage,
            finalBounds: finalBounds,
            tabID: tabID
        )
        markPDFDirty(tabID)
    }

    public func addInkStroke(_ points: [CGPoint], onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        do {
            let stroke = try coordinator.pdfEngine.addInkStroke(
                points: points,
                onPageAt: pageIndex,
                in: doc,
                color: pdfHighlightColor.solidNSColor,
                lineWidth: pdfBrushSize
            )
            registerAnnotationsUndo([stroke], actionName: "Ink Stroke", tabID: tab.id)
            markPDFDirty(tab.id)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func addPDFShape(_ shape: PDFShape, from start: CGPoint, to end: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument(), let page = doc.page(at: pageIndex) else { return }
        let annotation = coordinator.pdfEngine.addShape(shape, from: start, to: end, on: page, color: pdfHighlightColor.solidNSColor)
        registerAnnotationsUndo([annotation], actionName: shape.title, tabID: tab.id)
        markPDFDirty(tab.id)
    }

    public func recordInkEraseSession(
        onPageAt pageIndex: Int,
        initialAnnotations: [PDFAnnotation],
        finalAnnotations: [PDFAnnotation],
        tabID: UUID
    ) {
        guard let doc = pdfDocuments[tabID],
              doc.canBeAnnotated,
              let page = doc.page(at: pageIndex) else { return }
        registerInkEraseUndo(
            on: page,
            before: initialAnnotations,
            after: finalAnnotations,
            actionName: "Erase Ink",
            tabID: tabID
        )
        markPDFDirty(tabID)
    }

    public func erasePDFAnnotation(at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument(), let page = doc.page(at: pageIndex),
              let annotation = PDFDocumentEngine.movableAnnotation(at: point, on: page)
                ?? page.annotation(at: point) else { return }
        if annotation.type == "FreeText" {
            changePDFTextBox(annotation, bounds: nil, on: page, displayBox: .cropBox, tabID: tab.id)
            return
        }
        page.removeAnnotation(annotation)
        registerAnnotationRemovalUndo(annotation, on: page, actionName: "Erase Annotation", tabID: tab.id)
        markPDFDirty(tab.id)
    }

    public func embedImage(_ image: NSImage, onPageAt pageIndex: Int, rect: CGRect) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true),
              let previousPage = doc.page(at: pageIndex) else { return }
        do {
            let newPage = try coordinator.pdfEngine.embedImage(image, onPageAt: pageIndex, pageRect: rect, in: doc)
            registerPageReplacementUndo(oldPage: previousPage, newPage: newPage, at: pageIndex, actionName: "Embed Image", doc: doc, tabID: tab.id)
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Embedded image on page \(pageIndex + 1)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func pickAndEmbedImageOnCurrentPage() {
        if pdfInteractionMode == .placeImage {
            deactivateCurrentPDFTool()
            return
        }
        guard editablePDFDocument(changingPages: true) != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url) else { return }
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        pendingImageForPlacement = image
        pendingSignatureForPlacement = nil
        pdfInteractionMode = .placeImage
        showStatus("Click on PDF page to place image (Esc to cancel)")
    }

    public func placePendingImage(at point: CGPoint, onPageAt pageIndex: Int) {
        guard let image = pendingImageForPlacement else { return }
        let width: CGFloat = min(220, max(80, image.size.width))
        let aspect = image.size.width > 0 ? image.size.height / image.size.width : 1
        let height = width * aspect
        let rect = CGRect(
            x: point.x - width / 2,
            y: point.y - height / 2,
            width: width,
            height: height
        )
        embedImage(image, onPageAt: pageIndex, rect: rect)
    }

    public func placeSignature(_ signature: SavedSignature, at point: CGPoint, onPageAt pageIndex: Int) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true),
              let previousPage = doc.page(at: pageIndex) else { return }
        let pixels = NSBitmapImageRep(data: signature.pngData).map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? .zero
        let size = SignatureImage.placementSize(for: pixels)
        let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        do {
            let newPage = try coordinator.pdfEngine.embedSignature(signature, onPageAt: pageIndex, pageRect: rect, in: doc)
            registerPageReplacementUndo(oldPage: previousPage, newPage: newPage, at: pageIndex, actionName: "Sign PDF", doc: doc, tabID: tab.id)
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Signed page \(pageIndex + 1) (Esc to exit)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    func markPDFDirty(_ tabID: UUID, reloadView: Bool = false) {
        pdfDirtyTabs.insert(tabID)
        scheduleAutosave(tabID)
        pdfAnnotationRevisions[tabID, default: 0] += 1
        if reloadView {
            pdfRevisions[tabID, default: 0] += 1
        }
    }

    /// Leaves the annotation revision alone: redrawing the page would take the cursor out of the field being typed in.
    func pdfFormDidChange(in tabID: UUID) {
        guard let doc = pdfDocuments[tabID], !doc.isLocked else { return }
        if let baseline = cleanPDFSnapshots[tabID], PDFDocumentContentSnapshot(document: doc) == baseline {
            pdfDirtyTabs.remove(tabID)
            autosaveTasks.removeValue(forKey: tabID)?.cancel()
        } else {
            pdfDirtyTabs.insert(tabID)
            scheduleAutosave(tabID)
        }
    }

    func didUnlockPDF(_ tabID: UUID) {
        if let document = pdfDocuments[tabID] { PDFDocumentEngine.keepFormActions(in: document) }
        captureCleanPDFSnapshot(for: tabID)
        pdfRevisions[tabID, default: 0] += 1
    }

    // MARK: - PDF Image Objects

    public func pastePDFImages(
        _ payloads: [ImagePastePayload],
        onPageAt pageIndex: Int,
        centerInPage: CGPoint,
        displayBox: PDFDisplayBox = .cropBox,
        tabID: UUID
    ) {
        guard let doc = pdfDocuments[tabID],
              doc.canBeAnnotated else {
            showStatus("This PDF does not allow editing.")
            return
        }
        if activeFreeTextSession?.tabID == tabID {
            finishFreeTextEditing()
        }
        textBoxController.clearSelection()
        _ = imageObjectController.paste(
            payloads: payloads,
            tabID: tabID,
            document: doc,
            pageIndex: pageIndex,
            centerInPage: centerInPage,
            displayBox: displayBox,
            undoManager: undoManager(for: tabID)
        , onChange: imageObjectChange(in: tabID))
    }

    public func selectedPDFImageAnnotation(in tabID: UUID) -> PDFAnnotation? {
        imageObjectController.selectedAnnotation(in: tabID, document: pdfDocuments[tabID])
    }

    public func rotateSelectedPDFImage(clockwise: Bool, tabID: UUID? = nil) {
        let resolvedTabID = tabID ?? activeTab?.id
        guard let resolvedTabID,
              let doc = pdfDocuments[resolvedTabID],
              let ann = selectedPDFImageAnnotation(in: resolvedTabID) else { return }
        rotatePDFImage(ann, clockwise: clockwise, tabID: resolvedTabID, in: doc)
    }

    public func rotatePDFImage(_ annotation: PDFAnnotation, clockwise: Bool, tabID: UUID, in doc: PDFDocument? = nil) {
        guard let document = doc ?? pdfDocuments[tabID] else { return }
        let delta = clockwise ? -90.0 : 90.0
        imageObjectController.applyImmediateChange(
            to: annotation,
            tabID: tabID,
            document: document,
            actionName: clockwise ? "Rotate Image Right" : "Rotate Image Left",
            undoManager: undoManager(for: tabID),
            onChange: imageObjectChange(in: tabID)
        ) { draft, _ in
            var next = (draft.rotation + delta).truncatingRemainder(dividingBy: 360.0)
            if next < 0 { next += 360.0 }
            draft.rotation = next
        }
    }

    public func resetCropPDFImage(_ annotation: PDFAnnotation, tabID: UUID) {
        guard let doc = pdfDocuments[tabID] else { return }
        imageObjectController.applyImmediateChange(
            to: annotation,
            tabID: tabID,
            document: doc,
            actionName: "Reset Crop",
            undoManager: undoManager(for: tabID),
            onChange: imageObjectChange(in: tabID)
        ) { draft, pageBounds in
            draft.resetCrop(clampedTo: pageBounds)
        }
    }

    public func nudgePDFImage(_ annotation: PDFAnnotation, pageDelta: CGPoint, tabID: UUID) {
        guard let doc = pdfDocuments[tabID] else { return }
        imageObjectController.applyImmediateChange(
            to: annotation,
            tabID: tabID,
            document: doc,
            actionName: "Move Image",
            undoManager: undoManager(for: tabID),
            onChange: imageObjectChange(in: tabID)
        ) { draft, _ in
            draft.center = CGPoint(x: draft.center.x + pageDelta.x, y: draft.center.y + pageDelta.y)
        }
    }

    public func deletePDFImage(_ annotation: PDFAnnotation, tabID: UUID) {
        guard let doc = pdfDocuments[tabID] else { return }
        imageObjectController.delete(
            annotation,
            tabID: tabID,
            document: doc,
            undoManager: undoManager(for: tabID)
        , onChange: imageObjectChange(in: tabID))
    }

    public func commitImageObjectEditing(for tabID: UUID) {
        guard let session = imageObjectController.activeSession, session.tabID == tabID,
              let doc = pdfDocuments[tabID] else {
            imageObjectController.cancel()
            return
        }
        _ = imageObjectController.commit(document: doc, undoManager: undoManager(for: tabID), onChange: imageObjectChange(in: tabID))
    }

    public func cancelImageObjectEditing(for tabID: UUID) {
        if imageObjectController.activeSession?.tabID == tabID {
            imageObjectController.cancel()
        }
        if imageObjectController.selection?.tabID == tabID {
            imageObjectController.clearSelection()
        }
    }

    func imageObjectDidChange(in tabID: UUID) {
        documentEditCount += 1
        undoStateVersion += 1
        refreshPDFDirtyBySnapshot(tabID)
    }

    func scheduleCleanPDFSnapshot(for tabID: UUID) {
        pdfSnapshotTasks.removeValue(forKey: tabID)?.cancel()
        guard let doc = pdfDocuments[tabID] else {
            cleanPDFSnapshots.removeValue(forKey: tabID)
            return
        }
        if !coordinator.usesPersistentAppServices || doc.pageCount <= 20 {
            captureCleanPDFSnapshot(for: tabID)
            return
        }
        pdfSnapshotTasks[tabID] = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(600)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.pdfSnapshotTasks.removeValue(forKey: tabID)
            guard self.activeTab?.id == tabID, !self.pdfDirtyTabs.contains(tabID) else { return }
            self.captureCleanPDFSnapshot(for: tabID)
        }
    }

    func captureCleanPDFSnapshot(for tabID: UUID) {
        guard let doc = pdfDocuments[tabID] else {
            cleanPDFSnapshots.removeValue(forKey: tabID)
            return
        }
        cleanPDFSnapshots[tabID] = PDFDocumentContentSnapshot(document: doc)
    }

    func refreshPDFDirtyBySnapshot(_ tabID: UUID, reloadView: Bool = false) {
        if let baseline = cleanPDFSnapshots[tabID],
           let doc = pdfDocuments[tabID],
           PDFDocumentContentSnapshot(document: doc) == baseline {
            pdfDirtyTabs.remove(tabID)
            autosaveTasks.removeValue(forKey: tabID)?.cancel()
            pdfAnnotationRevisions[tabID, default: 0] += 1
            if reloadView {
                pdfRevisions[tabID, default: 0] += 1
            }
            return
        }
        markPDFDirty(tabID, reloadView: reloadView)
    }
}

public struct PDFDocumentContentSnapshot: Equatable {
    struct PageSnapshot: Equatable {
        let pageIdentity: ObjectIdentifier
        let rotation: Int
        let bounds: CGRect
        let annotations: [AnnotationSnapshot]
    }

    struct AnnotationSnapshot: Equatable {
        let type: String?
        let bounds: CGRect
        let contents: String?
        let fontName: String?
        let fontSize: CGFloat?
        let fontColor: NSColor?
        let color: NSColor?
        let interiorColor: NSColor?
        let borderWidth: CGFloat?
        let borderStyle: Int?
        let borderDash: [Double]?
        let alignment: Int
        let pppImageMeta: String?
        let fieldValue: String?
        let fieldState: Int?
        let isFieldShown: Bool?

        init(_ ann: PDFAnnotation) {
            self.type = ann.type
            self.bounds = ann.bounds
            self.contents = ann.contents
            self.fontName = ann.font?.fontName
            self.fontSize = ann.font?.pointSize
            self.fontColor = ann.fontColor
            // PDFKit makes up a colour for a form field without one, and it never equals itself.
            self.color = ann.type == "Widget" ? nil : ann.color
            self.interiorColor = ann.interiorColor
            self.borderWidth = ann.border?.lineWidth
            self.borderStyle = ann.border?.style.rawValue
            self.borderDash = ann.border?.dashPattern?.compactMap { ($0 as? NSNumber)?.doubleValue }
            self.alignment = ann.alignment.rawValue
            self.pppImageMeta = ann.value(forAnnotationKey: ImageObjectMetadata.annotationKey) as? String
            let field = ann.type == "Widget" ? ann.widgetFieldType : nil
            self.fieldValue = field == .text || field == .choice ? ann.widgetStringValue : nil
            self.fieldState = field == .button ? ann.buttonWidgetState.rawValue : nil
            self.isFieldShown = field == nil ? nil : ann.shouldDisplay
        }
    }

    let pages: [PageSnapshot]
    let bookmarkedPages: [ObjectIdentifier]

    init(document: PDFDocument) {
        bookmarkedPages = PDFDocumentEngine.bookmarks(in: document).map { ObjectIdentifier($0.page) }
        var list: [PageSnapshot] = []
        list.reserveCapacity(document.pageCount)
        for idx in 0..<document.pageCount {
            guard let page = document.page(at: idx) else { continue }
            list.append(PageSnapshot(
                pageIdentity: ObjectIdentifier(page),
                rotation: page.rotation,
                bounds: page.bounds(for: .cropBox),
                annotations: page.annotations.map(AnnotationSnapshot.init)
            ))
        }
        self.pages = list
    }
}

extension PDFInteractionMode {
    var usesFixedBlackMarkup: Bool {
        self == .underline || self == .strikeOut
    }
}
