import AppKit
import PDFKit
import PreviewCore
import PreviewPDF

extension WorkspaceSessionController {
    public func notifyUndoStateChanged() {
        undoStateVersion += 1
    }

    private var activeEditableTextViewUndoManager: UndoManager? {
        guard let app = NSApp,
              let textView = app.keyWindow?.firstResponder as? NSTextView,
              textView.isEditable else {
            return nil
        }
        return textView.undoManager
    }

    private var hasDocumentUndo: Bool {
        if activeEditableTextViewUndoManager?.canUndo == true {
            return true
        }
        guard let tab = activeTab else { return false }
        switch tab.kind {
        case .pdf, .epub:
            return pdfUndoManagers[tab.id]?.canUndo ?? false
        case .markdown, .text, .json:
            return markdownController(for: tab.id).canUndo
        case .image, .graph, .unsupported:
            return false
        }
    }

    public var canUndoActiveDocument: Bool {
        _ = undoStateVersion
        return hasDocumentUndo || !trashedUndoStack.isEmpty
    }

    public var canRedoActiveDocument: Bool {
        _ = undoStateVersion
        if activeEditableTextViewUndoManager?.canRedo == true {
            return true
        }
        guard let tab = activeTab else { return false }
        switch tab.kind {
        case .pdf, .epub:
            return pdfUndoManagers[tab.id]?.canRedo ?? false
        case .markdown, .text, .json:
            return markdownController(for: tab.id).canRedo
        case .image, .graph, .unsupported:
            return false
        }
    }

    public func undoActiveDocument() {
        if let tvUndo = activeEditableTextViewUndoManager, tvUndo.canUndo {
            tvUndo.undo()
            undoStateVersion += 1
            return
        }
        if hasDocumentUndo, let tab = activeTab {
            switch tab.kind {
            case .pdf, .epub:
                guard let manager = pdfUndoManagers[tab.id], manager.canUndo else { return }
                let actionName = manager.undoActionName
                manager.undo()
                undoStateVersion += 1
                if tab.kind == .pdf { markPDFDirty(tab.id) }
                showStatus("Undid \(actionName.isEmpty ? "action" : actionName)")
                return
            case .markdown, .text, .json:
                markdownController(for: tab.id).undo()
                undoStateVersion += 1
                return
            case .image, .graph, .unsupported:
                break
            }
        }
        _ = undoLastFileOperation()
    }

    public func redoActiveDocument() {
        if let tvUndo = activeEditableTextViewUndoManager, tvUndo.canRedo {
            tvUndo.redo()
            undoStateVersion += 1
            return
        }
        guard let tab = activeTab else { return }
        switch tab.kind {
        case .pdf, .epub:
            guard let manager = pdfUndoManagers[tab.id], manager.canRedo else { return }
            let actionName = manager.redoActionName
            manager.redo()
            undoStateVersion += 1
            if tab.kind == .pdf { markPDFDirty(tab.id) }
            showStatus("Redid \(actionName.isEmpty ? "action" : actionName)")
        case .markdown, .text, .json:
            markdownController(for: tab.id).redo()
            undoStateVersion += 1
        case .image, .graph, .unsupported:
            break
        }
    }

    func undoManager(for tabID: UUID) -> UndoManager {
        if let existing = pdfUndoManagers[tabID] {
            return existing
        }
        let created = UndoManager()
        created.groupsByEvent = false
        created.levelsOfUndo = 40
        pdfUndoManagers[tabID] = created
        return created
    }

    func registerUndoStep(
        in tabID: UUID,
        actionName: String,
        _ block: (UndoManager) -> Void
    ) {
        let manager = undoManager(for: tabID)
        manager.beginUndoGrouping()
        manager.setActionName(actionName)
        block(manager)
        manager.endUndoGrouping()
        undoStateVersion += 1
    }

    func registerAnnotationsUndo(_ annotations: [PDFAnnotation], actionName: String, tabID: UUID) {
        let entries: [(PDFPage, PDFAnnotation)] = annotations.compactMap { ann in
            guard let page = ann.page else { return nil }
            return (page, ann)
        }
        guard !entries.isEmpty else { return }
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                for (page, ann) in entries {
                    page.removeAnnotation(ann)
                }
                target.registerAnnotationsRedo(entries, actionName: actionName, tabID: tabID)
            }
        }
    }

    func registerAnnotationsRedo(_ entries: [(PDFPage, PDFAnnotation)], actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                for (page, ann) in entries {
                    page.addAnnotation(ann)
                }
                target.registerAnnotationsUndo(entries.map(\.1), actionName: actionName, tabID: tabID)
            }
        }
    }

    func registerAnnotationRemovalUndo(_ annotation: PDFAnnotation, on page: PDFPage, actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                page.addAnnotation(annotation)
                target.registerAnnotationsUndo([annotation], actionName: actionName, tabID: tabID)
            }
        }
    }

    func registerInkEraseUndo(
        on page: PDFPage,
        before: [PDFAnnotation],
        after: [PDFAnnotation],
        actionName: String,
        tabID: UUID
    ) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                PDFInkEraser.setAnnotationsPreservingZOrder(before, on: page)
                target.registerInkEraseUndo(
                    on: page,
                    before: after,
                    after: before,
                    actionName: actionName,
                    tabID: tabID
                )
                target.markPDFDirty(tabID)
            }
        }
    }

    func registerAnnotationMoveUndo(
        _ annotation: PDFAnnotation,
        from sourcePage: PDFPage,
        originalBounds: CGRect,
        to targetPage: PDFPage,
        finalBounds: CGRect,
        tabID: UUID
    ) {
        registerUndoStep(in: tabID, actionName: "Move Annotation") { manager in
            manager.registerUndo(withTarget: self) { target in
                target.coordinator.pdfEngine.moveAnnotation(annotation, from: targetPage, to: sourcePage, newBounds: originalBounds)
                target.registerAnnotationMoveUndo(
                    annotation,
                    from: targetPage,
                    originalBounds: finalBounds,
                    to: sourcePage,
                    finalBounds: originalBounds,
                    tabID: tabID
                )
                target.markPDFDirty(tabID)
            }
        }
    }
}
