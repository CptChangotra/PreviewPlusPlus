import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Space 3: Thinking / Highlights & Notes Inspector

struct NotesAndHighlightsSpaceView: View {
    @Bindable var session: WorkspaceSessionController

    @AppStorage("sidebarShowBookmarks") private var showBookmarks = true
    @AppStorage("sidebarShowHighlights") private var showHighlights = true
    @AppStorage("sidebarShowNotes") private var showNotes = true
    @AppStorage("sidebarShowTextBoxes") private var showTextBoxes = true
    @AppStorage("sidebarShowLinks") private var showLinks = true
    @AppStorage("sidebarShowHyperlinks") private var showHyperlinks = true
    @AppStorage("sidebarShowOtherAnnotations") private var showOther = true

    private var pdfEntries: [PDFAnnotationEntry] {
        session.activePDFAnnotations().filter { entry in
            switch entry.annotation.type {
            case "Highlight", "Underline", "StrikeOut": showHighlights
            case "Text": showNotes
            case "FreeText": showTextBoxes
            case "Link": entry.annotation.linkAction is PDFActionURL ? showHyperlinks : showLinks
            default: showOther
            }
        }
    }

    private var epubEntries: [EPUBAnnotation] {
        let all = session.activeEPUBAnnotations()
        // Bookmarks first, as in a PDF.
        return (all.filter { $0.kind == .bookmark } + all.filter { $0.kind != .bookmark }).filter { entry in
            switch entry.kind {
            case .bookmark: showBookmarks
            case .highlight, .underline, .strikeOut: showHighlights
            case .note: showNotes
            }
        }
    }

    private func markdownLinks(_ parsed: MarkdownDocumentParseResult) -> [(offset: Int, element: MarkdownParsedLink)] {
        parsed.links.enumerated().filter { _, link in
            let scheme = URL(string: link.rawTarget)?.scheme
            return !link.isWikilink && scheme != nil ? showHyperlinks : showLinks
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HighlightsScopePicker(session: session, model: session.workspaceHighlights)
            if session.workspaceHighlights.isWorkspaceScope {
                WorkspaceHighlightsView(session: session, model: session.workspaceHighlights)
            } else {
                fileContent
            }
        }
    }

    @ViewBuilder
    private var fileContent: some View {
        let pdf = session.activeTab?.kind == .pdf ? pdfEntries : []
        let bookmarks = session.activeTab?.kind == .pdf && showBookmarks ? session.activePDFBookmarks() : []
        let epub = session.activeTab?.kind == .epub ? epubEntries : []
        let epubQuotes = epub.filter { $0.kind != .bookmark }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(session.activeTab?.kind == .markdown ? "Outline & Tasks" : "Highlights & Notes")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Spacer()
                if session.activeTab?.kind == .pdf {
                    Text("\(pdf.count + bookmarks.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                } else if session.activeTab?.kind == .epub {
                    Text("\(epub.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                }
                if let tab = session.activeTab, !epubQuotes.isEmpty ||
                    (session.pdfDocuments[tab.id]?.allowsCopying == true && pdf.contains(where: isTextEntry)) {
                    Button {
                        let source = session.citationSource(for: tab.fileURL)
                        let quotes = pdf.filter(isTextEntry).map { SourceLocation.page($0.pageIndex).markdown($0.excerpt, source: source) }
                            + epubQuotes.map {
                                SourceLocation.chapter($0.chapterIndex).markdown(
                                    $0.displayExcerpt, source: source, chapterTitle: session.epubChapterTitle($0.chapterIndex, in: tab.id)
                                )
                            }
                        session.copyMarkdown(quotes.joined(separator: "\n\n"), from: tab.fileURL)
                    } label: {
                        Label("Copy Visible Highlights and Notes as Markdown", systemImage: "doc.on.doc")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .hoverLabel("Copy Highlights and Notes", detail: "Copies the ones shown, with their sources")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.45)

            if let tab = session.activeTab {
                switch tab.kind {
                case .pdf:
                    let entries = pdf
                    if entries.isEmpty && bookmarks.isEmpty {
                        ContentUnavailableView(
                            "No Highlights or Notes",
                            systemImage: "brain",
                            description: Text("Bookmarks, highlights, underlines, sticky notes, text boxes, and ink strokes in this PDF will appear here.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        SidebarKeyList(session: session, ids: bookmarks.map(\.id) + entries.map(\.id), onOpen: { id in
                            if let bookmark = bookmarks.first(where: { $0.id == id }) {
                                session.goToPDFPage(bookmark.pageIndex)
                            } else {
                                entries.first { $0.id == id }.map(open)
                            }
                        }) { cursor in
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(bookmarks) { bookmark in
                                    pdfBookmarkRow(bookmark, in: tab.id)
                                        .background(SidebarCursor(isShown: cursor == bookmark.id, color: session.headerColor.swiftUIColor))
                                }
                                ForEach(entries) { entry in
                                    pdfAnnotationRow(entry)
                                        .background(SidebarCursor(isShown: cursor == entry.id, color: session.headerColor.swiftUIColor))
                                }
                            }
                            .padding(10)
                        }
                    }

                case .markdown:
                    let parsed = WorkspaceLinkParser.parse(markdown: session.markdownTexts[tab.id] ?? "")
                    let outline = MarkdownOutlineEntry.entries(in: parsed)
                    let links = markdownLinks(parsed)
                    if outline.isEmpty && links.isEmpty {
                        ContentUnavailableView(
                            "No Headings or Tasks",
                            systemImage: "brain",
                            description: Text("Headings (#) and checklists (- [ ]) from your note appear here.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        // Links come after the headings and tasks, so they are counted down from -1.
                        SidebarKeyList(session: session, ids: outline.map(\.id) + links.map { -1 - $0.offset }, onOpen: { id in
                            if let item = outline.first(where: { $0.id == id }) {
                                session.revealOutlineEntry(item, in: tab.id)
                            } else if let link = links.first(where: { -1 - $0.offset == id }) {
                                open(link.element, from: tab)
                            }
                        }) { cursor in
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(outline) { item in
                                    outlineRow(item, in: tab)
                                        .background(SidebarCursor(isShown: cursor == item.id, color: session.headerColor.swiftUIColor))
                                }
                                ForEach(links, id: \.offset) { offset, link in
                                    Button {
                                        open(link, from: tab)
                                    } label: {
                                        Label(link.displayLabel.isEmpty ? link.rawTarget : link.displayLabel, systemImage: "link")
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(SidebarCursor(isShown: cursor == -1 - offset, color: session.headerColor.swiftUIColor))
                                    .id(-1 - offset)
                                }
                            }
                            .padding(10)
                        }
                    }

                case .epub:
                    let entries = epub
                    if entries.isEmpty {
                        ContentUnavailableView(
                            "No Highlights or Notes",
                            systemImage: "brain",
                            description: Text("Bookmarks, highlights, underlines, strikethroughs, and notes in this EPUB will appear here.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        SidebarKeyList(session: session, ids: entries.map(\.id), onOpen: { id in
                            if let entry = entries.first(where: { $0.id == id }) { session.jumpToEPUBAnnotation(entry, openEditor: false) }
                        }) { cursor in
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(entries) { entry in
                                    epubAnnotationRow(entry)
                                        .background(SidebarCursor(isShown: cursor == entry.id, color: session.headerColor.swiftUIColor))
                                }
                            }
                            .padding(10)
                        }
                    }

                case .text, .rtf, .json, .image, .graph, .translation, .unsupported:
                    ContentUnavailableView(
                        "No Notes Available",
                        systemImage: "brain",
                        description: Text("Open a PDF, EPUB, or Markdown note to review highlights and notes.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView(
                    "Nothing Open",
                    systemImage: "brain",
                    description: Text("Open a PDF or Markdown note to inspect all highlights and notes.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(AppSurfaceColors.sidebarLabel)
    }

    private func open(_ link: MarkdownParsedLink, from tab: TabState) {
        session.openMarkdownLink(.init(target: link.rawTarget, isWikilink: link.isWikilink, openInNewTab: false), from: tab)
    }

    private func open(_ entry: PDFAnnotationEntry) {
        if let external = entry.annotation.linkAction as? PDFActionURL, let url = external.url, DocumentLink.isAllowed(url) {
            DocumentLink.open(url)
            return
        }
        if let destination = (entry.annotation.linkAction as? PDFActionGoTo)?.destination,
           let page = destination.page, let doc = page.document {
            session.goToPDFPage(doc.index(for: page))
            return
        }
        session.goToPDFPage(entry.pageIndex)
        if entry.annotation.type == "FreeText" {
            session.editExistingFreeText(entry.annotation, onPageAt: entry.pageIndex)
        }
    }

    private func outlineRow(_ item: MarkdownOutlineEntry, in tab: TabState) -> some View {
        HStack(spacing: 7) {
            switch item {
            case .task(let task):
                Toggle(isOn: Binding(
                    get: { task.marker.lowercased() == "x" },
                    set: { _ in
                        let controller = session.markdownController(for: tab.id)
                        guard controller.textView?.string == session.markdownTexts[tab.id] else { return }
                        controller.toggleTask(task)
                    }
                )) {
                    Text(item.title)
                }
                .toggleStyle(.checkbox)
                .disabled(session.markdownViewMode(for: tab.id) == .readOnly)
                .labelsHidden()
                .controlSize(.small)
            case .heading(let heading):
                Text("H\(heading.level)")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                    .frame(width: 18)
            }
            Button {
                session.revealOutlineEntry(item, in: tab.id)
            } label: {
                Text(item.title)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(AppSurfaceColors.sidebarButtonFill))
    }

    private func isTextEntry(_ entry: PDFAnnotationEntry) -> Bool {
        switch entry.annotation.type {
        case "Highlight", "Underline", "StrikeOut", "Text", "FreeText": true
        default: false
        }
    }

    private func markdown(_ entry: PDFAnnotationEntry, tab: TabState) -> String {
        SourceLocation.page(entry.pageIndex).markdown(entry.excerpt, source: session.citationSource(for: tab.fileURL))
    }

    private func markdown(_ entry: EPUBAnnotation, tab: TabState) -> String {
        SourceLocation.chapter(entry.chapterIndex).markdown(
            entry.displayExcerpt, source: session.citationSource(for: tab.fileURL),
            chapterTitle: session.epubChapterTitle(entry.chapterIndex, in: tab.id)
        )
    }

    private func card(color: Color, symbol: String, label: String, place: String, excerpt: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                Image(systemName: symbol)
                    .font(.system(size: 10.5))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Spacer()
                Text(place)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSurfaceColors.sidebarMetadata)
            }

            Text(excerpt)
                .font(.system(size: 12))
                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppSurfaceColors.sidebarButtonFill)
        )
        .contentShape(Rectangle())
    }

    private func pdfBookmarkRow(_ bookmark: PDFPageBookmark, in tabID: UUID) -> some View {
        Button {
            session.goToPDFPage(bookmark.pageIndex)
        } label: {
            card(
                color: Color.primary.opacity(0.6), symbol: EPUBAnnotationKind.bookmark.symbolName,
                label: EPUBAnnotationKind.bookmark.displayName, place: "p.\(bookmark.pageIndex + 1)", excerpt: bookmark.title
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Jump to Page \(bookmark.pageIndex + 1)") { session.goToPDFPage(bookmark.pageIndex) }
            Divider()
            Button("Remove Bookmark", role: .destructive) { session.toggleBookmark(on: bookmark.page, in: tabID) }
        }
    }

    private func pdfAnnotationRow(_ entry: PDFAnnotationEntry) -> some View {
        Button {
            open(entry)
        } label: {
            card(
                color: Color(nsColor: entry.color.alphaComponent < 0.1 ? .secondaryLabelColor : entry.color),
                symbol: entry.symbolName, label: entry.kindLabel, place: "p.\(entry.pageIndex + 1)", excerpt: entry.excerpt
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let tab = session.activeTab, isTextEntry(entry), session.pdfDocuments[tab.id]?.allowsCopying == true {
                Button("Copy with Source") { session.copyMarkdown(markdown(entry, tab: tab), from: tab.fileURL) }
            }
            Button("Jump to Page \(entry.pageIndex + 1)") {
                session.goToPDFPage(entry.pageIndex)
            }
            if entry.annotation.type == "FreeText" {
                Button("Edit Text Box") {
                    session.goToPDFPage(entry.pageIndex)
                    session.editExistingFreeText(entry.annotation, onPageAt: entry.pageIndex)
                }
            }
            Divider()
            Button("Delete", role: .destructive) {
                session.deletePDFAnnotation(entry)
            }
        }
    }

    private func epubAnnotationRow(_ entry: EPUBAnnotation) -> some View {
        Button {
            session.jumpToEPUBAnnotation(entry, openEditor: false)
        } label: {
            card(
                color: entry.kind.usesFixedInkColor ? Color.primary.opacity(0.6) : Color(nsColor: entry.color.solidNSColor),
                symbol: entry.kind.symbolName, label: entry.kind.displayName, place: "Ch. \(entry.chapterIndex + 1)",
                excerpt: entry.displayExcerpt
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let tab = session.activeTab, entry.kind != .bookmark {
                Button("Copy with Source") { session.copyMarkdown(markdown(entry, tab: tab), from: tab.fileURL) }
            }
            Button("Jump to Chapter \(entry.chapterIndex + 1)") {
                session.jumpToEPUBAnnotation(entry, openEditor: false)
            }
            if entry.kind != .bookmark {
                Button("Edit Note") {
                    session.jumpToEPUBAnnotation(entry, openEditor: true)
                }
            }
            Divider()
            Button(entry.kind == .bookmark ? "Remove Bookmark" : "Delete", role: .destructive) {
                session.deleteEPUBAnnotation(entry)
            }
        }
    }
}
