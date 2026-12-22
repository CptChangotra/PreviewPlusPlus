import AppKit
import PDFKit
import PreviewCore
import PreviewPDF

/// Indexes are zero-based in the readers and one-based in a pasted citation.
enum SourceLocation: Sendable {
    case page(Int), chapter(Int), line(Int), file

    private var reference: (label: String, fragment: String) {
        switch self {
        case .page(let i): (" · p. \(i + 1)", "#page=\(i + 1)")
        case .chapter(let i): (" · ch. \(i + 1)", "#chapter=\(i + 1)")
        case .line(let i): (" · line \(i + 1)", "#line=\(i + 1)")
        case .file: ("", "")
        }
    }

    static func index(_ anchor: String, key: String) -> Int? {
        let prefix = key + "="
        guard anchor.hasPrefix(prefix), let value = Int(anchor.dropFirst(prefix.count)), value > 0 else { return nil }
        return value - 1
    }

    static func lineRange(_ index: Int, in text: String) -> NSRange? {
        let source = text as NSString
        var offset = 0
        for _ in 0..<index {
            guard offset < source.length else { return nil }
            offset = source.lineRange(for: NSRange(location: offset, length: 0)).upperBound
        }
        guard offset < source.length else { return nil }
        return source.lineRange(for: NSRange(location: offset, length: 0))
    }

    func markdown(_ excerpt: String, file: URL, root: URL?) -> String {
        markdown(excerpt, source: CitationSource(file: file, root: root))
    }

    func markdown(_ excerpt: String, source: CitationSource) -> String {
        let label = source.name + reference.label
        let citation = source.destination.map { "[\(label)](\($0)\(reference.fragment))" } ?? label
        let text = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return citation }
        let quote = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\n> ")
        return "> \(quote)\n\n\(citation)"
    }
}

/// Resolve the path once even when copying hundreds of annotations.
struct CitationSource {
    let name: String
    let destination: String?

    init(file: URL, root: URL?) {
        name = file.lastPathComponent
            .replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "]", with: ")")
            .components(separatedBy: .newlines).joined(separator: " ")
        var path: String?
        if let root {
            if WorkspaceScopeGate.isInsideWorkspace(fileURL: file, workspaceRootURL: root) {
                let base = WorkspaceScopeGate.resolveCanonicalURL(root).pathComponents
                let full = WorkspaceScopeGate.resolveCanonicalURL(file).pathComponents
                path = "/" + full.dropFirst(base.count).joined(separator: "/")
            }
        } else if file.isFileURL {
            path = file.lastPathComponent
        }
        destination = path?.addingPercentEncoding(
            withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "/-._~"))
        )
    }
}

extension WorkspaceSessionController {
    var citationRoot: URL? { activeGroup == nil ? workspace.rootURL : nil }

    func copyMarkdown(_ markdown: String) {
        guard !markdown.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(markdown, forType: .string) {
            showStatus("Copied as Markdown")
        }
    }

    func selectionMarkdown(_ selection: PDFSelection, in tab: TabState) -> String? {
        guard let doc = pdfDocuments[tab.id], doc.allowsCopying,
              let page = selection.pages.first, page.document === doc,
              let text = selection.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let pageIndex = doc.index(for: page)
        guard pageIndex < doc.pageCount else { return nil }
        return SourceLocation.page(pageIndex).markdown(text, file: tab.fileURL, root: citationRoot)
    }

    func copyPDFSelection(_ selection: PDFSelection, in tab: TabState) {
        if let markdown = selectionMarkdown(selection, in: tab) { copyMarkdown(markdown) }
    }

    func epubSelectionMarkdown(in tab: TabState) -> String? {
        guard tab.kind == .epub, let text = epubSelectedTexts[tab.id],
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return SourceLocation.chapter(epubChapterIndices[tab.id, default: 0])
            .markdown(text, file: tab.fileURL, root: citationRoot)
    }

    func copyEPUBSelection(in tab: TabState) {
        if let markdown = epubSelectionMarkdown(in: tab) {
            copyMarkdown(markdown)
        } else {
            showStatus("Select text to copy it with its source")
        }
    }
}
