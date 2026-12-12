import AppKit
import PDFKit
import PreviewCore
import PreviewPDF
import UniformTypeIdentifiers

extension WorkspaceSessionController {
    public func disarmAllTools() {
        pdfInteractionMode = .browse
        pendingSignatureForPlacement = nil
        pendingImageForPlacement = nil
        finishFreeTextEditing()
        textBoxController.setArmed(false)
        if let tabID = activeTab?.id { textBoxController.select(nil, in: tabID) }
        armedMarkdownFormat = nil
    }

    public func toggleSignatureTool() {
        guard activeTab?.kind == .pdf else { return }
        if let first = coordinator.savedSignatures.first {
            armSignaturePlacement(first)
        } else {
            isSignaturePadPresented = true
        }
    }

    public func armSignaturePlacement(_ signature: SavedSignature) {
        if activeFreeTextSession != nil { finishFreeTextEditing() }
        pendingSignatureForPlacement = signature
        pendingImageForPlacement = nil
        pdfInteractionMode = .placeSignature
        showStatus("Click anywhere on the PDF page to sign (Esc to exit)")
    }

    public func activePDFDocument() -> (tab: TabState, doc: PDFDocument)? {
        guard let tab = activeTab, tab.kind == .pdf, let doc = pdfDocuments[tab.id] else { return nil }
        return (tab, doc)
    }

    func editablePDFDocument() -> (tab: TabState, doc: PDFDocument)? {
        guard let active = activePDFDocument() else { return nil }
        guard !active.doc.isEncrypted else {
            showStatus("Encrypted PDFs are read-only.")
            return nil
        }
        return active
    }

    public func togglePDFInteractionMode(_ mode: PDFInteractionMode) {
        armPDFInteractionMode(mode)
    }

    /// Arms a PDF annotation mode persistently; only pressing Esc returns to Browse mode.
    public func armPDFInteractionMode(_ mode: PDFInteractionMode) {
        if mode != .browse, let tab = activeTab, pdfDocuments[tab.id]?.isEncrypted == true {
            showStatus("Encrypted PDFs are read-only.")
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
        } else if mode != .browse {
            let shortcut = mode.usesFixedBlackMarkup ? "Esc to exit" : "Esc to exit • ⌥↑/↓ color"
            showStatus("\(mode.displayLabel) (\(shortcut))")
        }
    }

    /// Cycles the active annotation tool's color when Option+Up / Option+Down is pressed.
    @discardableResult
    public func cycleActiveAnnotationColor(by delta: Int) -> Bool {
        guard activeTab?.kind == .pdf, pdfInteractionMode != .browse else { return false }
        switch pdfInteractionMode {
        case .browse, .placeSignature, .placeImage, .eraseInk, .redact, .freeText, .underline, .strikeOut:
            return false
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
            return activeFreeTextSession?.draft.style.textColor ?? .labelColor
        case .placeSignature, .placeImage:
            return .systemBlue
        }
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
              !doc.isLocked, !doc.isEncrypted,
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
        guard let (tab, doc) = editablePDFDocument(),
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
        guard editablePDFDocument() != nil else { return }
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
        guard let (tab, doc) = editablePDFDocument(),
              let previousPage = doc.page(at: pageIndex) else { return }
        let rect = CGRect(x: point.x - 90, y: point.y - 35, width: 180, height: 70)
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
}

extension PDFInteractionMode {
    var usesFixedBlackMarkup: Bool {
        self == .underline || self == .strikeOut
    }
}
