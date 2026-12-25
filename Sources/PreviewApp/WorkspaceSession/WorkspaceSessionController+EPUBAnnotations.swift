import AppKit
import PreviewCore
import PreviewEPUB
import PreviewPDF

extension WorkspaceSessionController {
    var activeEPUBAnnotationTool: EPUBAnnotationKind? {
        guard activeTab?.kind == .epub else { return nil }
        return Self.epubKind(for: pdfInteractionMode)
    }

    var activeEPUBAnnotationColor: EPUBAnnotationColor {
        Self.epubColor(for: pdfHighlightColor)
    }

    static func epubKind(for mode: PDFInteractionMode) -> EPUBAnnotationKind? {
        switch mode {
        case .highlight: .highlight
        case .underline: .underline
        case .strikeOut: .strikeOut
        case .stickyNote: .note
        default: nil
        }
    }

    static func epubColor(for color: PDFHighlightColor) -> EPUBAnnotationColor {
        switch color {
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .pink: .pink
        }
    }

    public func activeEPUBAnnotations() -> [EPUBAnnotation] {
        guard let tab = activeTab, tab.kind == .epub else { return [] }
        return epubAnnotationsByTab[tab.id] ?? []
    }

    public func loadEPUBAnnotationsIfNeeded(for tabID: UUID) {
        guard epubAnnotationsByTab[tabID] == nil,
              let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .epub else { return }
        do {
            epubAnnotationsByTab[tabID] = try coordinator.store.fetchEPUBAnnotations(forFilePath: tab.fileURL.path)
        } catch {
            // Left unset, so opening the book again tries once more.
            showStatus("Could not load the notes and highlights for \(tab.title). \(error.localizedDescription)", duration: 6)
        }
    }

    /// Unified entrypoint so Highlight, Underline, Strikethrough, and Sticky Note behave identically in PDF and EPUB.
    public func triggerAnnotationTool(_ mode: PDFInteractionMode) {
        guard let tab = activeTab else { return }
        if tab.kind == .pdf {
            if mode == .stickyNote {
                togglePDFInteractionMode(.stickyNote)
            } else {
                triggerPDFMarkup(mode)
            }
            return
        }
        guard tab.kind == .epub, let kind = Self.epubKind(for: mode) else { return }
        if epubSelectionStates[tab.id] == true {
            epubApplyAnnotationRequest = EPUBAnnotationApplyRequest(kind: kind, color: activeEPUBAnnotationColor)
            pdfInteractionMode = mode
            let shortcut = mode.usesFixedBlackMarkup ? "Esc to exit" : "Esc to exit • ⌥↑/↓ color"
            showStatus("\(mode.displayLabel) (\(shortcut))")
            return
        }
        if pdfInteractionMode == mode {
            deactivateCurrentPDFTool()
            return
        }
        pdfInteractionMode = mode
        let shortcut = mode.usesFixedBlackMarkup ? "Esc to exit" : "Esc to exit • ⌥↑/↓ color"
        showStatus("\(mode.displayLabel) (\(shortcut))")
    }

    public func addEPUBAnnotation(_ annotation: EPUBAnnotation, for tabID: UUID) {
        var list = epubAnnotationsByTab[tabID] ?? []
        list.append(annotation)
        epubAnnotationsByTab[tabID] = sortedEPUBAnnotations(list)
        storeEPUBAnnotation(annotation, for: tabID)
        registerEPUBInsertUndo(annotation, actionName: annotation.kind.displayName, tabID: tabID)
    }

    public func updateEPUBAnnotation(_ updated: EPUBAnnotation, for tabID: UUID) {
        var list = epubAnnotationsByTab[tabID] ?? []
        guard let idx = list.firstIndex(where: { $0.id == updated.id }) else { return }
        let previous = list[idx]
        guard previous != updated else { return }
        list[idx] = updated
        epubAnnotationsByTab[tabID] = list
        storeEPUBAnnotation(updated, for: tabID)
        registerEPUBUpdateUndo(from: previous, to: updated, actionName: "Edit \(updated.kind.displayName)", tabID: tabID)
    }

    public func deleteEPUBAnnotation(_ annotation: EPUBAnnotation, for tabID: UUID? = nil) {
        let resolvedTabID = tabID ?? activeTab?.id
        guard let resolvedTabID else { return }
        var list = epubAnnotationsByTab[resolvedTabID] ?? []
        guard let idx = list.firstIndex(where: { $0.id == annotation.id }) else { return }
        let removed = list.remove(at: idx)
        epubAnnotationsByTab[resolvedTabID] = list
        removeStoredEPUBAnnotation(removed)
        registerEPUBDeleteUndo(removed, actionName: "Delete \(removed.kind.displayName)", tabID: resolvedTabID)
    }

    public func jumpToEPUBAnnotation(_ annotation: EPUBAnnotation, openEditor: Bool = false) {
        guard let tab = activeTab, tab.kind == .epub else { return }
        setEPUBChapter(annotation.chapterIndex, for: tab.id)
        epubRevealAnnotationRequest = EPUBAnnotationRevealRequest(annotationID: annotation.id, openEditor: openEditor)
    }

    /// Saves under the tab's current path. The annotation, or an undo step holding it, can predate a rename.
    private func storeEPUBAnnotation(_ annotation: EPUBAnnotation, for tabID: UUID) {
        var annotation = annotation
        if let tab = tabs.first(where: { $0.id == tabID }) { annotation.filePath = tab.fileURL.path }
        coordinator.saveOrWarn(
            "Could not save your \(annotation.kind.displayName.lowercased()). It will be gone when you close this book.", in: self
        ) { try coordinator.store.saveEPUBAnnotation(annotation) }
    }

    private func removeStoredEPUBAnnotation(_ annotation: EPUBAnnotation) {
        coordinator.saveOrWarn(
            "Could not delete your \(annotation.kind.displayName.lowercased()). It will be back next time.", in: self
        ) { try coordinator.store.deleteEPUBAnnotation(id: annotation.id) }
    }

    private func sortedEPUBAnnotations(_ list: [EPUBAnnotation]) -> [EPUBAnnotation] {
        list.sorted {
            if $0.chapterIndex != $1.chapterIndex { return $0.chapterIndex < $1.chapterIndex }
            return $0.createdAt < $1.createdAt
        }
    }

    private func registerEPUBInsertUndo(_ annotation: EPUBAnnotation, actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                var list = target.epubAnnotationsByTab[tabID] ?? []
                list.removeAll { $0.id == annotation.id }
                target.epubAnnotationsByTab[tabID] = list
                target.removeStoredEPUBAnnotation(annotation)
                target.registerEPUBInsertRedo(annotation, actionName: actionName, tabID: tabID)
            }
        }
    }

    private func registerEPUBInsertRedo(_ annotation: EPUBAnnotation, actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                var restored = target.epubAnnotationsByTab[tabID] ?? []
                restored.append(annotation)
                target.epubAnnotationsByTab[tabID] = target.sortedEPUBAnnotations(restored)
                target.storeEPUBAnnotation(annotation, for: tabID)
                target.registerEPUBInsertUndo(annotation, actionName: actionName, tabID: tabID)
            }
        }
    }

    private func registerEPUBUpdateUndo(from previous: EPUBAnnotation, to updated: EPUBAnnotation, actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                var list = target.epubAnnotationsByTab[tabID] ?? []
                if let idx = list.firstIndex(where: { $0.id == previous.id }) {
                    list[idx] = previous
                    target.epubAnnotationsByTab[tabID] = list
                    target.storeEPUBAnnotation(previous, for: tabID)
                }
                target.registerEPUBUpdateUndo(from: updated, to: previous, actionName: actionName, tabID: tabID)
            }
        }
    }

    private func registerEPUBDeleteUndo(_ annotation: EPUBAnnotation, actionName: String, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                var list = target.epubAnnotationsByTab[tabID] ?? []
                list.append(annotation)
                target.epubAnnotationsByTab[tabID] = target.sortedEPUBAnnotations(list)
                target.storeEPUBAnnotation(annotation, for: tabID)
                target.registerEPUBInsertUndo(annotation, actionName: actionName, tabID: tabID)
            }
        }
    }
}
