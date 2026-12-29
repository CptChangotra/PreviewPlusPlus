import AppKit
import PDFKit
import PreviewCore
import PreviewPDF
import UniformTypeIdentifiers

struct PDFPageBookmark: Identifiable {
    let page: PDFPage
    let pageIndex: Int
    let title: String

    var id: ObjectIdentifier { ObjectIdentifier(page) }

    static func all(in document: PDFDocument) -> [PDFPageBookmark] {
        var seen = Set<ObjectIdentifier>()
        return PDFDocumentEngine.bookmarks(in: document).compactMap { page, entry in
            guard seen.insert(ObjectIdentifier(page)).inserted else { return nil }
            let index = document.index(for: page)
            return PDFPageBookmark(page: page, pageIndex: index, title: entry.label ?? "Page \(index + 1)")
        }
    }
}

extension WorkspaceSessionController {
    // MARK: - Gallery Selection (Page Identity)

    public func isGalleryPageSelected(_ page: PDFPage, in tabID: UUID, document: PDFDocument) -> Bool {
        let oid = ObjectIdentifier(page)
        if let selected = selectedGalleryPageIDs[tabID], !selected.isEmpty {
            return selected.contains(oid)
        }
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return false }
        let currentIndex = min(max(0, tabs[idx].pdfPageIndex), max(0, document.pageCount - 1))
        return document.page(at: currentIndex).map { ObjectIdentifier($0) == oid } ?? false
    }

    public func selectedGalleryPages(in tabID: UUID, document: PDFDocument) -> [PDFPage] {
        let ids = selectedGalleryPageIDs[tabID] ?? []
        var resolved: [PDFPage] = []
        if !ids.isEmpty {
            for idx in 0..<document.pageCount {
                if let page = document.page(at: idx), ids.contains(ObjectIdentifier(page)) {
                    resolved.append(page)
                }
            }
        }
        if !resolved.isEmpty {
            return resolved
        }
        if let idx = tabs.firstIndex(where: { $0.id == tabID }),
           let current = document.page(at: min(max(0, tabs[idx].pdfPageIndex), max(0, document.pageCount - 1))) {
            return [current]
        }
        return []
    }

    public func selectGalleryPage(
        _ page: PDFPage,
        in tabID: UUID,
        extending: Bool = false,
        rangeToAnchor: Bool = false,
        document: PDFDocument
    ) {
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound else { return }
        let oid = ObjectIdentifier(page)

        if rangeToAnchor,
           let anchorOID = lastGalleryAnchorPageID[tabID],
           let anchorIndex = (0..<document.pageCount).first(where: {
               document.page(at: $0).map { ObjectIdentifier($0) == anchorOID } ?? false
           }) {
            let low = min(anchorIndex, pageIndex)
            let high = max(anchorIndex, pageIndex)
            var next = extending ? (selectedGalleryPageIDs[tabID] ?? []) : []
            for idx in low...high {
                if let p = document.page(at: idx) {
                    next.insert(ObjectIdentifier(p))
                }
            }
            selectedGalleryPageIDs[tabID] = next
        } else if extending {
            var next = selectedGalleryPageIDs[tabID] ?? []
            if next.isEmpty, let current = selectedGalleryPages(in: tabID, document: document).first {
                next.insert(ObjectIdentifier(current))
            }
            if next.contains(oid) {
                next.remove(oid)
            } else {
                next.insert(oid)
            }
            selectedGalleryPageIDs[tabID] = next
            lastGalleryAnchorPageID[tabID] = oid
        } else {
            selectedGalleryPageIDs[tabID] = [oid]
            lastGalleryAnchorPageID[tabID] = oid
            goToPDFPage(pageIndex)
        }
    }

    public func actionTargetPages(for clickedPage: PDFPage, in tabID: UUID, document: PDFDocument) -> [PDFPage] {
        guard document.index(for: clickedPage) != NSNotFound else { return [] }
        let selected = selectedGalleryPageIDs[tabID] ?? []
        if selected.contains(ObjectIdentifier(clickedPage)) {
            let ordered = selectedGalleryPages(in: tabID, document: document)
            if !ordered.isEmpty { return ordered }
        }
        return [clickedPage]
    }

    // MARK: - Bookmarks

    /// Read by views, so it follows the edits that move or remove pages.
    func isPDFPageBookmarked(_ index: Int, in tabID: UUID) -> Bool {
        _ = pdfAnnotationRevisions[tabID]
        guard let doc = pdfDocuments[tabID], let page = doc.page(at: index) else { return false }
        return PDFDocumentEngine.bookmarks(in: doc).contains { $0.page === page }
    }

    /// One for each bookmarked page of the active PDF, in page order.
    func activePDFBookmarks() -> [PDFPageBookmark] {
        guard let (tab, doc) = activePDFDocument() else { return [] }
        _ = pdfAnnotationRevisions[tab.id]
        _ = pdfRevisions[tab.id]
        return PDFPageBookmark.all(in: doc)
    }

    func toggleBookmarkOnCurrentPDFPage() {
        guard let (tab, doc) = activePDFDocument(), let page = doc.page(at: tab.pdfPageIndex) else { return }
        toggleBookmark(on: page, in: tab.id)
    }

    func toggleBookmark(on page: PDFPage, in tabID: UUID) {
        guard let (tab, doc) = editablePDFDocument(), tab.id == tabID, doc.index(for: page) != NSNotFound else { return }
        let added = !PDFDocumentEngine.bookmarks(in: doc).contains { $0.page === page }
        setBookmark(added, on: page, doc: doc, tabID: tabID)
        showStatus("\(added ? "Bookmarked" : "Removed the bookmark from") page \(doc.index(for: page) + 1)")
    }

    private func setBookmark(_ isOn: Bool, on page: PDFPage, doc: PDFDocument, tabID: UUID) {
        PDFDocumentEngine.setBookmark(isOn, on: page, in: doc)
        registerUndoStep(in: tabID, actionName: isOn ? "Add Bookmark" : "Remove Bookmark") { target in
            target.setBookmark(!isOn, on: page, doc: doc, tabID: tabID)
        }
        refreshPDFDirtyBySnapshot(tabID)
    }

    // MARK: - Reorder, Slide In, Merge (Copy Never Move)

    public func movePDFPage(from sourceIndex: Int, to destinationIndex: Int) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true),
              let page = doc.page(at: sourceIndex) else { return }
        movePDFPage(page, to: destinationIndex, in: tab.id)
    }

    public func movePDFPage(_ page: PDFPage, to destinationIndex: Int, in tabID: UUID) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true), tab.id == tabID else { return }
        let sourceIndex = doc.index(for: page)
        guard sourceIndex != NSNotFound,
              sourceIndex != destinationIndex,
              destinationIndex >= 0, destinationIndex < doc.pageCount else { return }
        do {
            try coordinator.pdfEngine.movePage(page, to: destinationIndex, in: doc)
            coordinator.pdfEngine.clearThumbnailCache()
            registerPageMoveUndo(page: page, previousIndex: sourceIndex, doc: doc, tabID: tab.id)
            let updatedIndex = doc.index(for: page)
            if let idx = tabs.firstIndex(where: { $0.id == tabID }), updatedIndex != NSNotFound {
                tabs[idx].pdfPageIndex = updatedIndex
            }
            refreshPDFDirtyBySnapshot(tab.id, reloadView: true)
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    @discardableResult
    public func slideInPDFs(
        from sourceURLs: [URL],
        at insertionIndex: Int,
        tabID targetTabID: UUID? = nil,
        passwordProvider: ((URL) -> String?)? = nil
    ) -> Int {
        let resolvedTabAndDoc: (TabState, PDFDocument)? = if let targetTabID,
            let tab = tabs.first(where: { $0.id == targetTabID }),
            let doc = pdfDocuments[targetTabID] {
            (tab, doc)
        } else {
            editablePDFDocument(changingPages: true)
        }
        guard let (tab, doc) = resolvedTabAndDoc else { return 0 }
        guard doc.canBeAnnotated, doc.allowsDocumentAssembly else {
            showStatus("This PDF is read-only or locked.")
            return 0
        }
        PDFDocumentEngine.resolveOutline(of: doc)

        let normalizedURLs = sourceURLs.map { (($0 as NSURL).filePathURL ?? $0).standardizedFileURL }
        let pdfURLs = normalizedURLs.filter { DocumentKind.detect(for: $0) == .pdf }
        guard !pdfURLs.isEmpty else {
            showStatus("Drop a PDF file to slide in its pages")
            return 0
        }

        let effectiveProvider = passwordProvider ?? { url in Self.promptPDFPassword(for: url) }
        var cursor = min(max(0, insertionIndex), doc.pageCount)
        var allInserted: [PDFPage] = []
        var skippedMessages: [String] = []
        let startIndex = cursor

        for url in pdfURLs {
            do {
                let sourceDoc = try coordinator.pdfEngine.openUnlockedDocument(at: url, passwordProvider: effectiveProvider)
                let allIndices = IndexSet(integersIn: 0..<sourceDoc.pageCount)
                let count = coordinator.pdfEngine.slideInPages(from: sourceDoc, pageIndices: allIndices, into: doc, at: cursor)
                for offset in 0..<count {
                    if let insertedPage = doc.page(at: cursor + offset) {
                        allInserted.append(insertedPage)
                    }
                }
                cursor += count
            } catch {
                skippedMessages.append(error.localizedDescription)
            }
        }

        if !allInserted.isEmpty {
            let actionName = pdfURLs.count > 1 ? "Merge PDFs" : "Slide In PDF"
            registerPageInsertionUndo(pages: allInserted, fallbackIndex: startIndex, actionName: actionName, doc: doc, tabID: tab.id)
            coordinator.pdfEngine.clearThumbnailCache()
            refreshPDFDirtyBySnapshot(tab.id, reloadView: true)
            if !skippedMessages.isEmpty {
                showStatus("Inserted \(allInserted.count) page(s); skipped \(skippedMessages.count): \(skippedMessages.joined(separator: " "))")
            } else {
                showStatus("Inserted \(allInserted.count) page(s) (copied)")
            }
        } else if let firstError = skippedMessages.first {
            showStatus(firstError)
        }
        return allInserted.count
    }

    public func addStyledPage(_ style: PDFBlankPageStyle) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true) else { return }
        let insertionIndex = min(doc.pageCount, tab.pdfPageIndex + 1)
        do {
            let page = try coordinator.pdfEngine.addPage(style: style, at: insertionIndex, in: doc)
            registerPageInsertionUndo(pages: [page], fallbackIndex: insertionIndex, actionName: "Add \(style.displayName)", doc: doc, tabID: tab.id)
            coordinator.pdfEngine.clearThumbnailCache()
            refreshPDFDirtyBySnapshot(tab.id, reloadView: true)
            if let idx = activeTabIndex {
                tabs[idx].pdfPageIndex = insertionIndex
            }
            selectedGalleryPageIDs[tab.id] = [ObjectIdentifier(page)]
            showStatus("Inserted \(style.displayName)")
        } catch {
            showStatus(error.localizedDescription)
        }
    }

    // MARK: - Rotate / Duplicate / Extract / Delete (Identity-Based)

    public func rotateCurrentPDFPage(by degrees: Int) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true),
              let page = doc.page(at: tab.pdfPageIndex) else { return }
        rotatePDFPages([page], by: degrees, in: tab.id)
    }

    public func rotatePDFPages(_ pages: [PDFPage], by degrees: Int, in tabID: UUID) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true), tab.id == tabID else { return }
        let rotated = coordinator.pdfEngine.rotatePages(pages, by: degrees, in: doc)
        guard !rotated.isEmpty else { return }
        registerPageRotationUndo(pages: rotated, deltaDegrees: degrees, doc: doc, tabID: tab.id)
        coordinator.pdfEngine.clearThumbnailCache()
        refreshPDFDirtyBySnapshot(tab.id, reloadView: true)
    }

    public func duplicatePDFPages(_ pages: [PDFPage], in tabID: UUID) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true), tab.id == tabID else { return }
        let inserted = coordinator.pdfEngine.duplicatePages(pages, in: doc)
        guard !inserted.isEmpty else { return }
        let insertedPages = inserted.map(\.page)
        registerPageInsertionUndo(
            pages: insertedPages,
            fallbackIndex: inserted[0].index,
            actionName: inserted.count > 1 ? "Duplicate Pages" : "Duplicate Page",
            doc: doc,
            tabID: tab.id
        )
        selectedGalleryPageIDs[tab.id] = Set(insertedPages.map(ObjectIdentifier.init))
        if let first = inserted.first, let idx = tabs.firstIndex(where: { $0.id == tab.id }) {
            tabs[idx].pdfPageIndex = first.index
        }
        coordinator.pdfEngine.clearThumbnailCache()
        refreshPDFDirtyBySnapshot(tab.id, reloadView: true)
        showStatus("Duplicated \(inserted.count) page(s)")
    }

    @discardableResult
    public func extractPDFPages(_ pages: [PDFPage], from tabID: UUID, to destinationURL: URL? = nil) -> PDFDocument? {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              let doc = pdfDocuments[tabID] else { return nil }
        let extracted = coordinator.pdfEngine.extractPages(pages, from: doc)
        guard extracted.pageCount > 0 else { return nil }

        let targetURL: URL
        if let destinationURL {
            targetURL = destinationURL
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = "\(tab.fileURL.deletingPathExtension().lastPathComponent) (Extracted).pdf"
            guard panel.runModal() == .OK, let picked = panel.url else { return nil }
            targetURL = picked
        }
        do {
            try coordinator.pdfEngine.save(extracted, to: targetURL)
            showStatus("Extracted \(extracted.pageCount) page(s) to \(targetURL.lastPathComponent)")
            return extracted
        } catch {
            showStatus(error.localizedDescription)
            return nil
        }
    }

    public func deleteCurrentPDFPage() {
        guard let (tab, doc) = editablePDFDocument(changingPages: true),
              let page = doc.page(at: tab.pdfPageIndex) else {
            showStatus("Cannot delete the only page in a PDF")
            return
        }
        deletePDFPages([page], in: tab.id)
    }

    public func deletePDFPages(_ pages: [PDFPage], in tabID: UUID) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true), tab.id == tabID else { return }
        guard doc.pageCount > 1 else {
            showStatus("Cannot delete the only page in a PDF")
            return
        }
        do {
            let removed = try coordinator.pdfEngine.deletePages(pages, in: doc)
            guard !removed.isEmpty else { return }
            registerPageDeletionUndo(removed: removed, doc: doc, tabID: tab.id)

            let lowestRemovedIndex = removed.map(\.index).min() ?? 0
            let neighborIndex = max(0, min(lowestRemovedIndex, doc.pageCount - 1))
            if let neighborPage = doc.page(at: neighborIndex) {
                selectedGalleryPageIDs[tab.id] = [ObjectIdentifier(neighborPage)]
                lastGalleryAnchorPageID[tab.id] = ObjectIdentifier(neighborPage)
            } else {
                selectedGalleryPageIDs.removeValue(forKey: tab.id)
            }
            if let idx = tabs.firstIndex(where: { $0.id == tab.id }) {
                tabs[idx].pdfPageIndex = neighborIndex
            }
            coordinator.pdfEngine.clearThumbnailCache()
            refreshPDFDirtyBySnapshot(tab.id, reloadView: true)
            showStatus(removed.count == 1 ? "Deleted page \(lowestRemovedIndex + 1)" : "Deleted \(removed.count) pages")
        } catch {
            showStatus(doc.pageCount <= 1 || pages.count >= doc.pageCount
                ? "Cannot delete the only page in a PDF"
                : error.localizedDescription)
        }
    }

    public func mergePDFPanel(passwordProvider: ((URL) -> String?)? = nil) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true) else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf]
        panel.message = "Choose PDF(s) to append to \(tab.title)"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        _ = slideInPDFs(from: panel.urls, at: doc.pageCount, tabID: tab.id, passwordProvider: passwordProvider)
    }

    public func slideInPages(from sourceDoc: PDFDocument, indices: IndexSet, afterCurrentPage: Bool = true) {
        guard let (tab, doc) = editablePDFDocument(changingPages: true) else { return }
        guard !sourceDoc.isLocked else {
            showStatus("Source PDF is locked.")
            return
        }
        let insertIndex = afterCurrentPage ? min(doc.pageCount, tab.pdfPageIndex + 1) : doc.pageCount
        let count = coordinator.pdfEngine.slideInPages(from: sourceDoc, pageIndices: indices, into: doc, at: insertIndex)
        let insertedPages = (insertIndex..<(insertIndex + count)).compactMap { doc.page(at: $0) }
        if !insertedPages.isEmpty {
            registerPageInsertionUndo(pages: insertedPages, fallbackIndex: insertIndex, actionName: "Slide In Pages", doc: doc, tabID: tab.id)
        }
        coordinator.pdfEngine.clearThumbnailCache()
        refreshPDFDirtyBySnapshot(tab.id, reloadView: true)
        showStatus("Slid in \(count) page(s)")
    }

    // MARK: - Password Prompt (Headless Safe)

    private static func promptPDFPassword(for url: URL) -> String? {
        guard NSApp != nil else { return nil }
        let alert = NSAlert()
        alert.messageText = "Enter Password for “\(url.lastPathComponent)”"
        alert.informativeText = "This PDF is encrypted. Enter its password to copy pages, or Cancel to skip."
        alert.addButton(withTitle: "Unlock")
        alert.addButton(withTitle: "Skip")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        alert.accessoryView = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    // MARK: - Identity-Based Undo Helpers

    private func registerPageRotationUndo(pages: [PDFPage], deltaDegrees: Int, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: pages.count > 1 ? "Rotate Pages" : "Rotate Page") { target in
            let reverted = target.coordinator.pdfEngine.rotatePages(pages, by: -deltaDegrees, in: doc)
            target.coordinator.pdfEngine.clearThumbnailCache()
            target.registerPageRotationUndo(pages: reverted, deltaDegrees: -deltaDegrees, doc: doc, tabID: tabID)
            target.refreshPDFDirtyBySnapshot(tabID, reloadView: true)
        }
    }

    private func registerPageInsertionUndo(pages: [PDFPage], fallbackIndex: Int, actionName: String, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: actionName) { target in
            var resolved: [(index: Int, page: PDFPage)] = []
            for page in pages {
                let idx = doc.index(for: page)
                if idx != NSNotFound {
                    resolved.append((idx, page))
                }
            }
            resolved.sort { $0.index < $1.index }
            for item in resolved.reversed() {
                doc.removePage(at: item.index)
            }
            if !resolved.isEmpty {
                target.registerPageDeletionUndo(removed: resolved, actionName: actionName, doc: doc, tabID: tabID)
            }
            if let idx = target.tabs.firstIndex(where: { $0.id == tabID }), doc.pageCount > 0 {
                let nextIdx = max(0, min(fallbackIndex, doc.pageCount - 1))
                target.tabs[idx].pdfPageIndex = nextIdx
                if let page = doc.page(at: nextIdx) {
                    target.selectedGalleryPageIDs[tabID] = [ObjectIdentifier(page)]
                }
            }
            target.coordinator.pdfEngine.clearThumbnailCache()
            target.refreshPDFDirtyBySnapshot(tabID, reloadView: true)
        }
    }

    private func registerPageDeletionUndo(
        removed: [(index: Int, page: PDFPage)],
        actionName: String = "Delete Page",
        doc: PDFDocument,
        tabID: UUID
    ) {
        let sorted = removed.sorted { $0.index < $1.index }
        registerUndoStep(in: tabID, actionName: actionName) { target in
            for item in sorted {
                doc.insert(item.page, at: min(item.index, doc.pageCount))
            }
            target.registerPageInsertionUndo(
                pages: sorted.map(\.page),
                fallbackIndex: sorted.first?.index ?? 0,
                actionName: actionName,
                doc: doc,
                tabID: tabID
            )
            target.selectedGalleryPageIDs[tabID] = Set(sorted.map { ObjectIdentifier($0.page) })
            if let first = sorted.first, let idx = target.tabs.firstIndex(where: { $0.id == tabID }) {
                target.tabs[idx].pdfPageIndex = min(first.index, max(0, doc.pageCount - 1))
            }
            target.coordinator.pdfEngine.clearThumbnailCache()
            target.refreshPDFDirtyBySnapshot(tabID, reloadView: true)
        }
    }

    func registerPageReplacementUndo(oldPage: PDFPage, newPage: PDFPage, at fallbackIndex: Int, actionName: String, doc: PDFDocument, tabID: UUID) {
        // `newPage` stands where `oldPage` was, so bookmarks and sections must lead to it.
        PDFDocumentEngine.retargetOutline(of: doc, from: oldPage, to: newPage)
        registerUndoStep(in: tabID, actionName: actionName) { target in
            let currentIdx = doc.index(for: newPage)
            let idx = currentIdx != NSNotFound ? currentIdx : min(fallbackIndex, max(0, doc.pageCount - 1))
            if idx < doc.pageCount {
                doc.removePage(at: idx)
            }
            doc.insert(oldPage, at: min(idx, doc.pageCount))
            target.registerPageReplacementUndo(oldPage: newPage, newPage: oldPage, at: idx, actionName: actionName, doc: doc, tabID: tabID)
            target.coordinator.pdfEngine.clearThumbnailCache()
            target.refreshPDFDirtyBySnapshot(tabID, reloadView: true)
        }
    }

    private func registerPageMoveUndo(page: PDFPage, previousIndex: Int, doc: PDFDocument, tabID: UUID) {
        registerUndoStep(in: tabID, actionName: "Reorder Page") { target in
            let currentIndex = doc.index(for: page)
            guard currentIndex != NSNotFound else { return }
            let clampedPrevious = min(max(0, previousIndex), max(0, doc.pageCount - 1))
            try? target.coordinator.pdfEngine.movePage(page, to: clampedPrevious, in: doc)
            target.coordinator.pdfEngine.clearThumbnailCache()
            target.registerPageMoveUndo(page: page, previousIndex: currentIndex, doc: doc, tabID: tabID)
            if let idx = target.tabs.firstIndex(where: { $0.id == tabID }) {
                target.tabs[idx].pdfPageIndex = doc.index(for: page)
            }
            target.refreshPDFDirtyBySnapshot(tabID, reloadView: true)
        }
    }
}
