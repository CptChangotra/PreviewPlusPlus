import AppKit
import PDFKit
import PreviewPDF
import UniformTypeIdentifiers

extension WorkspaceSessionController {
    public func markPDFRedaction(_ redaction: PDFRedaction) {
        guard let (tab, document) = editablePDFDocument(),
              redaction.page.document === document else { return }
        pdfRedactions[tab.id, default: []].append(redaction)
    }

    public func removeLastPDFRedaction(for tabID: UUID) {
        guard pdfRedactions[tabID]?.isEmpty == false else { return }
        pdfRedactions[tabID]?.removeLast()
    }

    public func clearPDFRedactions(for tabID: UUID) {
        pdfRedactions.removeValue(forKey: tabID)
    }

    public func exportRedactedPDF(for tabID: UUID) {
        guard !isExportingRedactedCopy, let tab = tabs.first(where: { $0.id == tabID }),
              let document = pdfDocuments[tabID], let marks = pdfRedactions[tabID], !marks.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = tab.fileURL.deletingLastPathComponent()
        panel.nameFieldStringValue = tab.fileURL.deletingPathExtension().lastPathComponent + "-redacted.pdf"
        panel.message = "Every page in the redacted copy becomes an image. Selectable text, annotations, and original metadata are omitted."
        guard panel.runModal() == .OK, let destination = panel.url?.resolvingSymlinksInPath() else { return }
        guard destination.path != tab.fileURL.resolvingSymlinksInPath().path else {
            showStatus("Choose a different file for the redacted copy.", duration: 6)
            return
        }
        let regions = marks.map { (index: document.index(for: $0.page), bounds: $0.bounds) }
        guard regions.allSatisfy({ $0.index >= 0 && $0.index < document.pageCount }),
              let snapshot = PDFDocumentEngine.withoutLostOutlineEntries(in: document, { document.dataRepresentation() }) else {
            showStatus("Could not export. A marked page may have been removed.", duration: 6)
            return
        }
        let originalPageCount = document.pageCount
        isExportingRedactedCopy = true
        showStatus("Exporting redacted PDF…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isExportingRedactedCopy = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    guard let copy = PDFDocument(data: snapshot), copy.pageCount == originalPageCount else {
                        throw PDFRedactionError.unsupportedDocument
                    }
                    let pending = try regions.map { region in
                        guard let page = copy.page(at: region.index) else { throw PDFRedactionError.invalidRegion }
                        return PDFRedaction(page: page, bounds: region.bounds)
                    }
                    try PDFDocumentEngine().exportRedactedCopy(of: copy, redactions: pending, to: destination)
                }.value
                self.refreshFileTree()
                self.showStatus("Exported \(destination.lastPathComponent)", duration: 6)
            } catch {
                self.showStatus(error.localizedDescription, duration: 8)
            }
        }
    }
}
