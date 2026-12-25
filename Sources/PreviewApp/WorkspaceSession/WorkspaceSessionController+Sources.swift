import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewPDF

/// Indexes are zero-based in the readers and one-based in a pasted citation.
enum SourceLocation: Sendable {
    case page(Int), chapter(Int, passage: EPUBTextRevealRequest? = nil), line(Int), file

    private var reference: (label: String, fragment: String) {
        switch self {
        case .page(let i): (" · p. \(i + 1)", "#page=\(i + 1)")
        case .chapter(let i, let passage): (" · ch. \(i + 1)", "#chapter=\(i + 1)" + (passage.map(Self.fields) ?? ""))
        case .line(let i): (" · line \(i + 1)", "#line=\(i + 1)")
        case .file: ("", "")
        }
    }

    /// The words come last, so an `&` in them is never read as another field.
    private static func fields(_ passage: EPUBTextRevealRequest) -> String {
        guard let words = passage.text.addingPercentEncoding(
            withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        ) else { return "" }
        return (passage.occurrence > 0 ? "&match=\(passage.occurrence + 1)" : "") + "&text=" + words
    }

    static func chapterLink(_ anchor: String) -> (chapter: Int, passage: EPUBTextRevealRequest?)? {
        let words = anchor.range(of: "&text=")
        let fields = anchor[..<(words?.lowerBound ?? anchor.endIndex)].split(separator: "&").map(String.init)
        guard let first = fields.first, let chapter = index(first, key: "chapter") else { return nil }
        let match = fields.lazy.compactMap { index($0, key: "match") }.first ?? 0
        let text = words.map { String(anchor[$0.upperBound...]) } ?? ""
        // Without words, it is a link to the chapter.
        return (chapter, text.allSatisfy(\.isWhitespace) ? nil : EPUBTextRevealRequest(text: text, occurrence: match))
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

    init(file: URL, root: URL?, pods: [WorkspacePod] = []) {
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
            } else if let podPath = pods.lazy.compactMap({ $0.path(for: file) }).first,
                      !FileManager.default.fileExists(atPath: root.appendingPathComponent(podPath).path) {
                // Without the check, a link could open the workspace's own file at that path.
                path = "/" + podPath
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

    func citationSource(for file: URL) -> CitationSource {
        CitationSource(file: file, root: citationRoot, pods: pods)
    }

    var canCopyWithSource: Bool {
        // With a picture in front, its selection is the one the reader sees, and the command would copy the tab's.
        guard !isWorkspaceContentSearchPresented, coordinator.keyPictureID == nil else { return false }
        return switch activeTab?.kind {
        case .pdf: activePDFSelection != nil && activePDFDocument()?.doc.allowsCopying == true
        // EPUB selections are not observed, so the command stays on and says when nothing is selected.
        case .epub: true
        default: false
        }
    }

    /// With `file`, says when the copied text has no link back to it.
    func copyMarkdown(_ markdown: String, from file: URL? = nil, to pasteboard: NSPasteboard = .general) {
        guard !markdown.isEmpty else { return }
        pasteboard.clearContents()
        if pasteboard.setString(markdown, forType: .string) {
            if let file, citationSource(for: file).destination == nil {
                let isShortcut = pod(listing: file) != nil && pod(containing: file) == nil
                showStatus("Copied without a link. " + (isShortcut
                    ? "This is a shortcut to a file outside the Pod." : "This workspace can’t link to the file."), duration: 6)
            } else {
                showStatus("Copied as Markdown")
            }
        }
    }

    func selectionMarkdown(_ selection: PDFSelection, in tab: TabState) -> String? {
        guard let doc = pdfDocuments[tab.id], doc.allowsCopying,
              let page = selection.pages.first, page.document === doc,
              let text = selection.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let pageIndex = doc.index(for: page)
        guard pageIndex < doc.pageCount else { return nil }
        return SourceLocation.page(pageIndex).markdown(text, source: citationSource(for: tab.fileURL))
    }

    func copyPDFSelection(_ selection: PDFSelection, in tab: TabState) {
        if let markdown = selectionMarkdown(selection, in: tab) { copyMarkdown(markdown, from: tab.fileURL) }
    }

    func epubSelectionReader(for tabID: UUID) -> EPUBSelectionReader {
        if let reader = epubSelectionReaders[tabID] { return reader }
        let reader = EPUBSelectionReader()
        epubSelectionReaders[tabID] = reader
        return reader
    }

    func clearEPUBSelection(for tabID: UUID) {
        epubSelectionStates.removeValue(forKey: tabID)
        epubSelectedTexts.removeValue(forKey: tabID)
    }

    /// The clipboard is a parameter so tests never touch the real one.
    func copyEPUBSelection(in tab: TabState, pasteboard: NSPasteboard = .general) async {
        guard tab.kind == .epub else { return }
        let chapter = epubChapterIndices[tab.id, default: 0]
        let selection = await epubSelectionReader(for: tab.id).read()
        // The tab, its file or its chapter may have changed while the page answered.
        guard let current = activeTab, current.id == tab.id, current.filePath == tab.filePath,
              epubChapterIndices[tab.id, default: 0] == chapter else { return }
        guard let selection, let document = epubDocuments[tab.id] else {
            showStatus("Select text to copy it with its source")
            return
        }
        let location = document.chapterIndex(at: selection.pageURL, current: chapter)
            .map { SourceLocation.chapter($0, passage: selection.opening) } ?? .file
        copyMarkdown(location.markdown(selection.text, source: citationSource(for: tab.fileURL)), from: tab.fileURL, to: pasteboard)
    }
}
