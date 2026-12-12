import AppKit
import PDFKit
import PreviewCore
import PreviewPDF
import UniformTypeIdentifiers

extension WorkspaceSessionController {
    public func movePDFPage(from sourceIndex: Int, to destinationIndex: Int) {
        guard let (tab, doc) = editablePDFDocument(),
              sourceIndex != destinationIndex,
              sourceIndex >= 0, sourceIndex < doc.pageCount,
              destinationIndex >= 0, destinationIndex < doc.pageCount else { return }
        do {
            try coordinator.pdfEngine.movePage(from: sourceIndex, to: destinationIndex, in: doc)
            coordinator.pdfEngine.clearThumbnailCache()
            registerPageMoveUndo(from: sourceIndex, to: destinationIndex, doc: doc, tabID: tab.id)
            if let idx = activeTabIndex {
                tabs[idx].pdfPageIndex = destinationIndex
            }
            markPDFDirty(tab.id, reloadView: true)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func slideInPDFFromURL(_ sourceURL: URL, at insertionIndex: Int) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        guard DocumentKind.detect(for: sourceURL) == .pdf else {
            showStatus("Drop a PDF file to slide in its pages")
            return
        }
        do {
            let sourceDoc = try coordinator.pdfEngine.openDocument(at: sourceURL)
            let clampedIndex = min(max(0, insertionIndex), doc.pageCount)
            let allIndices = IndexSet(integersIn: 0..<sourceDoc.pageCount)
            let count = coordinator.pdfEngine.slideInPages(from: sourceDoc, pageIndices: allIndices, into: doc, at: clampedIndex)
            let insertedPages = (clampedIndex..<(clampedIndex + count)).compactMap { doc.page(at: $0) }
            if !insertedPages.isEmpty {
                registerPageInsertionUndo(pages: insertedPages, at: clampedIndex, actionName: "Slide In PDF", doc: doc, tabID: tab.id)
            }
            coordinator.pdfEngine.clearThumbnailCache()
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Slid in \(count) page(s) from \(sourceURL.lastPathComponent)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func addStyledPage(_ style: PDFBlankPageStyle) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        let insertionIndex = min(doc.pageCount, tab.pdfPageIndex + 1)
        do {
            let page = try coordinator.pdfEngine.addPage(style: style, at: insertionIndex, in: doc)
            registerPageInsertionUndo(pages: [page], at: insertionIndex, actionName: "Add \(style.displayName)", doc: doc, tabID: tab.id)
            markPDFDirty(tab.id, reloadView: true)
            if let idx = activeTabIndex {
                tabs[idx].pdfPageIndex = insertionIndex
            }
            showStatus("Inserted \(style.displayName)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func rotateCurrentPDFPage(by degrees: Int) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        let pageIndex = tab.pdfPageIndex
        do {
            try coordinator.pdfEngine.rotatePage(at: pageIndex, by: degrees, in: doc)
            registerPageRotationUndo(pageIndex: pageIndex, deltaDegrees: degrees, doc: doc, tabID: tab.id)
            markPDFDirty(tab.id, reloadView: true)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func deleteCurrentPDFPage() {
        guard let (tab, doc) = editablePDFDocument(), doc.pageCount > 1 else {
            showStatus("Cannot delete the only page in a PDF")
            return
        }
        let pageToDelete = tab.pdfPageIndex
        guard let removedPage = doc.page(at: pageToDelete) else { return }
        do {
            try coordinator.pdfEngine.deletePage(at: pageToDelete, in: doc)
            registerPageDeletionUndo(page: removedPage, at: pageToDelete, doc: doc, tabID: tab.id)
            if let idx = activeTabIndex {
                tabs[idx].pdfPageIndex = max(0, min(pageToDelete, doc.pageCount - 1))
            }
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Deleted page \(pageToDelete + 1)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func mergePDFPanel() {
        guard let (tab, doc) = editablePDFDocument() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.pdf]
        panel.message = "Choose a PDF to append to \(tab.title)"
        guard panel.runModal() == .OK, let sourceURL = panel.url else { return }
        do {
            let sourceDoc = try coordinator.pdfEngine.openDocument(at: sourceURL)
            let startIndex = doc.pageCount
            let count = coordinator.pdfEngine.merge(document: sourceDoc, into: doc)
            let insertedPages = (startIndex..<doc.pageCount).compactMap { doc.page(at: $0) }
            if !insertedPages.isEmpty {
                registerPageInsertionUndo(pages: insertedPages, at: startIndex, actionName: "Merge PDF", doc: doc, tabID: tab.id)
            }
            markPDFDirty(tab.id, reloadView: true)
            showStatus("Merged \(count) page(s) from \(sourceURL.lastPathComponent)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    public func slideInPages(from sourceDoc: PDFDocument, indices: IndexSet, afterCurrentPage: Bool = true) {
        guard let (tab, doc) = editablePDFDocument() else { return }
        let insertIndex = afterCurrentPage ? min(doc.pageCount, tab.pdfPageIndex + 1) : doc.pageCount
        let count = coordinator.pdfEngine.slideInPages(from: sourceDoc, pageIndices: indices, into: doc, at: insertIndex)
        let insertedPages = (insertIndex..<(insertIndex + count)).compactMap { doc.page(at: $0) }
        if !insertedPages.isEmpty {
            registerPageInsertionUndo(pages: insertedPages, at: insertIndex, actionName: "Slide In Pages", doc: doc, tabID: tab.id)
        }
        markPDFDirty(tab.id, reloadView: true)
        showStatus("Slid in \(count) page(s)")
    }

    private func registerPageRotationUndo(pageIndex: Int, deltaDegrees: Int, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: "Rotate Page") { manager in
            manager.registerUndo(withTarget: self) { target in
                try? target.coordinator.pdfEngine.rotatePage(at: pageIndex, by: -deltaDegrees, in: doc)
                target.registerPageRotationUndo(pageIndex: pageIndex, deltaDegrees: -deltaDegrees, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func registerPageInsertionUndo(pages: [PDFPage], at index: Int, actionName: String, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                for _ in 0..<pages.count where index < doc.pageCount {
                    doc.removePage(at: index)
                }
                target.registerPageDeletionBatchRedo(pages: pages, at: index, actionName: actionName, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func registerPageDeletionBatchRedo(pages: [PDFPage], at index: Int, actionName: String, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                for (offset, page) in pages.enumerated() {
                    doc.insert(page, at: min(index + offset, doc.pageCount))
                }
                target.registerPageInsertionUndo(pages: pages, at: index, actionName: actionName, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func registerPageDeletionUndo(page: PDFPage, at index: Int, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: "Delete Page") { manager in
            manager.registerUndo(withTarget: self) { target in
                doc.insert(page, at: min(index, doc.pageCount))
                target.registerPageInsertionUndo(pages: [page], at: index, actionName: "Delete Page", doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    func registerPageReplacementUndo(oldPage: PDFPage, newPage: PDFPage, at index: Int, actionName: String, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { manager in
            manager.registerUndo(withTarget: self) { target in
                if index < doc.pageCount {
                    doc.removePage(at: index)
                }
                doc.insert(oldPage, at: min(index, doc.pageCount))
                target.registerPageReplacementUndo(oldPage: newPage, newPage: oldPage, at: index, actionName: actionName, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }

    private func registerPageMoveUndo(from sourceIndex: Int, to destinationIndex: Int, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: "Reorder Page") { manager in
            manager.registerUndo(withTarget: self) { target in
                try? target.coordinator.pdfEngine.movePage(from: destinationIndex, to: sourceIndex, in: doc)
                target.coordinator.pdfEngine.clearThumbnailCache()
                target.registerPageMoveUndo(from: destinationIndex, to: sourceIndex, doc: doc, tabID: tabID)
                target.markPDFDirty(tabID, reloadView: true)
            }
        }
    }
}
