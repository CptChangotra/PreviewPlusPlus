import AppKit
import PDFKit
import PreviewCore
import PreviewPDF

extension WorkspaceSessionController {
    public func notifyUndoStateChanged() {
        undoStateVersion += 1
    }

    private var focusedEditableTextView: NSTextView? {
        guard let app = NSApp,
              let textView = app.keyWindow?.firstResponder as? NSTextView,
              textView.isEditable else {
            return nil
        }
        return textView
    }

    private var activeEditableTextViewUndoManager: UndoManager? { focusedEditableTextView?.undoManager }

    /// Whether moving files to the Trash was the last thing done here.
    private var isFileOperationNextToUndo: Bool {
        guard let entry = trashedUndoStack.last, entry.editCount == documentEditCount else { return false }
        // Another field, such as search or a name being typed, has an Undo of its own.
        guard let textView = focusedEditableTextView, textView.undoManager?.canUndo == true else { return true }
        return textView === activeMarkdownController?.textView
    }

    private var hasDocumentUndo: Bool {
        if activeEditableTextViewUndoManager?.canUndo == true {
            return true
        }
        guard !activeMarkdownIsReadOnly, let tab = activeTab else { return false }
        switch tab.kind {
        case .pdf, .epub, .image:
            return pdfUndoManagers[tab.id]?.canUndo ?? false
        case .markdown, .text, .rtf, .json:
            return markdownController(for: tab.id).canUndo
        case .graph, .translation, .unsupported:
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
        guard !activeMarkdownIsReadOnly, let tab = activeTab else { return false }
        switch tab.kind {
        case .pdf, .epub, .image:
            return pdfUndoManagers[tab.id]?.canRedo ?? false
        case .markdown, .text, .rtf, .json:
            return markdownController(for: tab.id).canRedo
        case .graph, .translation, .unsupported:
            return false
        }
    }

    public func undoActiveDocument() {
        if isFileOperationNextToUndo {
            _ = undoLastFileOperation()
            return
        }
        if let tvUndo = activeEditableTextViewUndoManager, tvUndo.canUndo {
            tvUndo.undo()
            undoStateVersion += 1
            return
        }
        if hasDocumentUndo, let tab = activeTab {
            switch tab.kind {
            case .pdf, .epub, .image:
                guard let manager = pdfUndoManagers[tab.id], manager.canUndo else { return }
                let actionName = manager.undoActionName
                manager.undo()
                undoStateVersion += 1
                if tab.kind == .pdf { markPDFDirty(tab.id) }
                // A picture reports for itself: its file may have changed since.
                if tab.kind != .image { showStatus("Undid \(actionName.isEmpty ? "action" : actionName)") }
                return
            case .markdown, .text, .rtf, .json:
                markdownController(for: tab.id).undo()
                undoStateVersion += 1
                return
            case .graph, .translation, .unsupported:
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
        guard !activeMarkdownIsReadOnly, let tab = activeTab else { return }
        switch tab.kind {
        case .pdf, .epub, .image:
            guard let manager = pdfUndoManagers[tab.id], manager.canRedo else { return }
            let actionName = manager.redoActionName
            manager.redo()
            undoStateVersion += 1
            if tab.kind == .pdf { markPDFDirty(tab.id) }
            if tab.kind != .image { showStatus("Redid \(actionName.isEmpty ? "action" : actionName)") }
        case .markdown, .text, .rtf, .json:
            markdownController(for: tab.id).redo()
            undoStateVersion += 1
        case .graph, .translation, .unsupported:
            break
        }
    }

    func undoManager(for tabID: UUID) -> TabUndoManager {
        if let existing = pdfUndoManagers[tabID] {
            return existing
        }
        let created = TabUndoManager(session: self)
        created.groupsByEvent = false
        created.levelsOfUndo = 0 // Keep every group until the document closes.
        pdfUndoManagers[tabID] = created
        return created
    }

    // Existing PDF actions refer to individual PDFPage objects. Restore that
    // exact document before letting Undo reach edits made before a reload.
    func recordPDFReload(for tabID: UUID, replacing previous: PDFDocument) {
        guard let manager = pdfUndoManagers[tabID],
              manager.canUndo || manager.canRedo || manager.isUndoing || manager.isRedoing else { return }
        registerUndoStep(in: tabID, actionName: "Reload PDF") { session in
            guard let current = session.pdfDocuments[tabID] else { return }
            session.cancelFreeTextEditing(for: tabID)
            session.cancelImageObjectEditing(for: tabID)
            session.textBoxController.select(nil, in: tabID)
            session.pdfDocuments[tabID] = previous
            session.pdfRevisions[tabID, default: 0] += 1
            session.pdfOCRRevisions[tabID, default: 0] += 1
            session.recordPDFReload(for: tabID, replacing: current)
        }
    }

    /// The step targets the tab's owner, not this session, so it follows a tab to another window.
    func registerUndoStep(
        in tabID: UUID,
        actionName: String,
        _ step: @escaping @MainActor (WorkspaceSessionController) -> Void
    ) {
        let manager = undoManager(for: tabID)
        manager.beginUndoGrouping()
        manager.setActionName(actionName)
        manager.registerUndo(withTarget: manager.owner) { owner in
            MainActor.assumeIsolated {
                if let session = owner.session { step(session) }
            }
        }
        manager.endUndoGrouping()
        documentEditCount += 1
        undoStateVersion += 1
    }

    /// Change callbacks that undo steps keep, resolved through the same owner.
    func textBoxChange(in tabID: UUID) -> () -> Void {
        let owner = undoManager(for: tabID).owner
        return { owner.session?.textBoxDidChange(in: tabID) }
    }

    func imageObjectChange(in tabID: UUID) -> () -> Void {
        let owner = undoManager(for: tabID).owner
        return { owner.session?.imageObjectDidChange(in: tabID) }
    }

    func registerAnnotationsUndo(_ annotations: [PDFAnnotation], actionName: String, tabID: UUID) {
        let entries: [(PDFPage, PDFAnnotation)] = annotations.compactMap { ann in
            guard let page = ann.page else { return nil }
            return (page, ann)
        }
        guard !entries.isEmpty else { return }
        registerUndoStep(in: tabID, actionName: actionName) { target in
            for (page, ann) in entries {
                page.removeAnnotation(ann)
            }
            target.registerAnnotationsRedo(entries, actionName: actionName, tabID: tabID)
        }
    }

    func registerAnnotationsRedo(_ entries: [(PDFPage, PDFAnnotation)], actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { target in
            for (page, ann) in entries {
                page.addAnnotation(ann)
            }
            target.registerAnnotationsUndo(entries.map(\.1), actionName: actionName, tabID: tabID)
        }
    }

    func registerAnnotationRemovalUndo(_ annotation: PDFAnnotation, on page: PDFPage, actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { target in
            page.addAnnotation(annotation)
            target.registerAnnotationsUndo([annotation], actionName: actionName, tabID: tabID)
        }
    }

    func registerInkEraseUndo(
        on page: PDFPage,
        before: [PDFAnnotation],
        after: [PDFAnnotation],
        actionName: String,
        tabID: UUID
    ) {
        registerUndoStep(in: tabID, actionName: actionName) { target in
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

    func registerAnnotationMoveUndo(
        _ annotation: PDFAnnotation,
        from sourcePage: PDFPage,
        originalBounds: CGRect,
        to targetPage: PDFPage,
        finalBounds: CGRect,
        tabID: UUID
    ) {
        registerUndoStep(in: tabID, actionName: "Move Annotation") { target in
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
