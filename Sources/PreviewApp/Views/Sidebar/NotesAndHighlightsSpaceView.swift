import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Space 3: Thinking / Highlights & Notes Inspector

struct NotesAndHighlightsSpaceView: View {
    @Bindable var session: WorkspaceSessionController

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
            case "Link": entry.annotation.action is PDFActionURL ? showHyperlinks : showLinks
            default: showOther
            }
        }
    }

    private var epubEntries: [EPUBAnnotation] {
        session.activeEPUBAnnotations().filter { entry in
            switch entry.kind {
            case .highlight, .underline, .strikeOut: showHighlights
            case .note: showNotes
            }
        }
    }

    private func markdownLinks(_ tabID: UUID) -> [(offset: Int, element: MarkdownParsedLink)] {
        WorkspaceLinkParser.parse(markdown: session.markdownTexts[tabID] ?? "").links.enumerated().filter { _, link in
            let scheme = URL(string: link.rawTarget)?.scheme
            return !link.isWikilink && scheme != nil ? showHyperlinks : showLinks
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(session.activeTab?.kind == .markdown ? "Outline & Tasks" : "Highlights & Notes")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Spacer()
                if session.activeTab?.kind == .pdf {
                    Text("\(pdfEntries.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                } else if session.activeTab?.kind == .epub {
                    Text("\(epubEntries.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.45)

            if let tab = session.activeTab {
                switch tab.kind {
                case .pdf:
                    let entries = pdfEntries
                    if entries.isEmpty {
                        ContentUnavailableView(
                            "No Highlights or Notes",
                            systemImage: "brain",
                            description: Text("Highlights, underlines, sticky notes, text boxes, and ink strokes in this PDF will appear here.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(entries) { entry in
                                    pdfAnnotationRow(entry)
                                }
                            }
                            .padding(10)
                        }
                    }

                case .markdown:
                    let outline = session.activeMarkdownOutline()
                    let links = markdownLinks(tab.id)
                    if outline.isEmpty && links.isEmpty {
                        ContentUnavailableView(
                            "No Headings or Tasks",
                            systemImage: "brain",
                            description: Text("Headings (#) and checklists (- [ ]) from your note appear here.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(outline) { item in
                                    HStack(spacing: 7) {
                                        if item.isTask {
                                            Image(systemName: item.isCompleted ? "checkmark.square.fill" : "square")
                                                .font(.system(size: 11))
                                                .foregroundStyle(item.isCompleted ? Color.green : AppSurfaceColors.sidebarLabel)
                                        } else {
                                            Text("H\(item.level)")
                                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                                                .frame(width: 18)
                                        }
                                        Text(item.title)
                                            .font(.system(size: 12))
                                            .lineLimit(2)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(AppSurfaceColors.sidebarButtonFill))
                                }
                                ForEach(links, id: \.offset) { _, link in
                                    Button {
                                        session.openMarkdownLink(.init(target: link.rawTarget, isWikilink: link.isWikilink, openInNewTab: false), from: tab)
                                    } label: {
                                        Label(link.displayLabel.isEmpty ? link.rawTarget : link.displayLabel, systemImage: "link")
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                }
                            }
                            .padding(10)
                        }
                    }

                case .epub:
                    let entries = epubEntries
                    if entries.isEmpty {
                        ContentUnavailableView(
                            "No Highlights or Notes",
                            systemImage: "brain",
                            description: Text("Highlights, underlines, strikethroughs, and notes in this EPUB will appear here.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(entries) { entry in
                                    epubAnnotationRow(entry)
                                }
                            }
                            .padding(10)
                        }
                    }

                case .image, .graph, .unsupported:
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

    private func pdfAnnotationRow(_ entry: PDFAnnotationEntry) -> some View {
        Button {
            if let external = entry.annotation.action as? PDFActionURL, let url = external.url,
               ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
                return
            }
            if let destination = (entry.annotation.action as? PDFActionGoTo)?.destination,
               let page = destination.page, let doc = page.document {
                session.goToPDFPage(doc.index(for: page))
                return
            }
            session.goToPDFPage(entry.pageIndex)
            if entry.annotation.type == "FreeText" {
                session.editExistingFreeText(entry.annotation, onPageAt: entry.pageIndex)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color(nsColor: entry.color.alphaComponent < 0.1 ? .secondaryLabelColor : entry.color))
                        .frame(width: 7, height: 7)
                    Image(systemName: entry.symbolName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Text(entry.kindLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Spacer()
                    Text("p.\(entry.pageIndex + 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                }

                Text(entry.excerpt)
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
        .buttonStyle(.plain)
        .contextMenu {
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
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(entry.kind.usesFixedInkColor ? Color.primary.opacity(0.6) : Color(nsColor: entry.color.solidNSColor))
                        .frame(width: 7, height: 7)
                    Image(systemName: entry.kind.symbolName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Text(entry.kind.displayName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Spacer()
                    Text("Ch. \(entry.chapterIndex + 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                }

                Text(entry.displayExcerpt)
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
        .buttonStyle(.plain)
        .contextMenu {
            Button("Jump to Chapter \(entry.chapterIndex + 1)") {
                session.jumpToEPUBAnnotation(entry, openEditor: false)
            }
            Button("Edit Note") {
                session.jumpToEPUBAnnotation(entry, openEditor: true)
            }
            Divider()
            Button("Delete", role: .destructive) {
                session.deleteEPUBAnnotation(entry)
            }
        }
    }
}
