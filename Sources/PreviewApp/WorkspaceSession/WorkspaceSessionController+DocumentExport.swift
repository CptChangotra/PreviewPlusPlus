import AppKit
import PDFKit
import PreviewCore
import PreviewMarkdown
import UniformTypeIdentifiers

extension WorkspaceSessionController {
    public func printActiveDocument() {
        guard let tab = activeTab else { return }
        switch tab.kind {
        case .pdf:
            guard let doc = pdfDocuments[tab.id],
                  let op = doc.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleToFit, autoRotate: true) else {
                return
            }
            op.showsPrintPanel = true
            op.showsProgressPanel = true
            op.run()
        case .markdown:
            isMarkdownPDFExportSheetPresented = true
        case .image:
            if let image = NSImage(contentsOf: tab.fileURL) {
                let imageView = NSImageView(frame: NSRect(origin: .zero, size: image.size))
                imageView.image = image
                NSPrintOperation(view: imageView).run()
            }
        case .epub, .graph, .unsupported:
            break
        }
    }

    public func convertActivePDFToMarkdown() {
        guard let tab = activeTab, tab.kind == .pdf, let document = pdfDocuments[tab.id], !document.isLocked else { return }
        guard !isDocumentDirty(tab.id) || saveDocument(tab.id) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = tab.fileURL.deletingPathExtension().lastPathComponent + ".md"
        panel.directoryURL = tab.fileURL.deletingLastPathComponent()
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let source = tab.fileURL
        Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    let markdown = try MarkdownPDFConversion.markdown(from: source)
                    try Data(markdown.utf8).write(to: destination, options: .atomic)
                }.value
                self?.refreshFileTree()
                self?.openFile(destination, inNewTab: true, allowOutsideWorkspacePrompt: false)
            } catch {
                self?.showStatus("Could not export Markdown. \(error.localizedDescription)", duration: 6)
            }
        }
    }

    public func exportActiveDocumentAsPDF(flattenAnnotations: Bool = false) {
        guard let tab = activeTab else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let baseName = tab.fileURL.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = flattenAnnotations ? "\(baseName)-flattened.pdf" : "\(baseName).pdf"
        panel.directoryURL = tab.fileURL.deletingLastPathComponent()
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        switch tab.kind {
        case .pdf:
            guard let doc = pdfDocuments[tab.id] else { return }
            if dest.resolvingSymlinksInPath() == tab.fileURL.resolvingSymlinksInPath() {
                if flattenAnnotations {
                    showStatus("Choose another file for the flattened copy.")
                } else {
                    _ = saveDocument(tab.id)
                }
                return
            }
            do {
                try coordinator.pdfEngine.save(doc, to: dest, flattenAnnotations: flattenAnnotations)
                showStatus("Exported \(dest.lastPathComponent)")
            } catch {
                showStatus("Export failed: \(error.localizedDescription)")
            }
        case .markdown:
            let rawMarkdown = markdownTexts[tab.id]
                ?? (try? String(contentsOf: tab.fileURL, encoding: .utf8))
                ?? ""
            let baseDir = tab.fileURL.deletingLastPathComponent()
            let title = tab.title
            let controller = markdownController(for: tab.id)
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await controller.exportPDF(
                        markdown: rawMarkdown,
                        title: title,
                        baseDirectoryURL: baseDir,
                        to: dest
                    )
                    self.refreshFileTree()
                    self.showStatus("Exported \(dest.lastPathComponent)")
                } catch {
                    self.showStatus("Export PDF failed: \(error.localizedDescription)")
                }
            }
        case .epub, .image, .graph, .unsupported:
            break
        }
    }

    public func loadMarkdownPDFExportOptions() -> MarkdownPDFExportOptions {
        (try? coordinator.store.fetchMarkdownPDFExportOptions(for: workspace.id)) ?? .default
    }

    public func saveMarkdownPDFExportOptions(_ options: MarkdownPDFExportOptions) {
        try? coordinator.store.saveMarkdownPDFExportOptions(options, for: workspace.id)
    }
}
