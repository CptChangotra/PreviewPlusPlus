import PDFKit
import PreviewCore
import PreviewPDF
import SwiftUI

/// Right inspector (`Cmd+Opt+B`) showing PDF editing & document actions in a compact icon list.
struct RightInspectorView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController

    var onRequestSlideInSheet: () -> Void
    var onRequestSignaturePad: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let tab = session.activeTab {
                    tagSection(for: tab)

                    switch tab.kind {
                    case .pdf:
                        pdfMarkupSection
                        pdfInsertAndMergeSection
                        pdfSignatureSection
                        pdfPageToolsSection
                    case .markdown:
                        markdownSection(for: tab)
                    case .image:
                        imageSection(for: tab)
                    case .unsupported:
                        EmptyView()
                    }
                } else {
                    Text("Open a PDF, Markdown note, or image to see editing tools.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }

                Divider().opacity(0.45)
                aiControlSection
            }
            .padding(12)
        }
        .frame(minWidth: 215, idealWidth: 238, maxWidth: 280)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    // MARK: - Document Tagging (todo, doing, done)

    private func tagSection(for tab: TabState) -> some View {
        let currentTag = session.tag(for: tab.filePath)
        return VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Status Tag")
            HStack(spacing: 4) {
                ForEach([DocumentTag.todo, .doing, .done]) { tag in
                    let isSelected = currentTag == tag
                    Button {
                        session.setTag(isSelected ? .none : tag, for: tab.fileURL)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tag.symbolName)
                                .font(.system(size: 10))
                            Text(tag.displayName)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? tag.swiftUIColor.opacity(0.20) : Color.primary.opacity(0.05))
                        )
                        .foregroundStyle(isSelected ? tag.swiftUIColor : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - PDF Compact Action List

    private var pdfMarkupSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                sectionHeader("Annotate")
                Spacer()
                HStack(spacing: 4) {
                    ForEach(PDFHighlightColor.allCases) { color in
                        Button {
                            session.pdfHighlightColor = color
                        } label: {
                            Circle()
                                .fill(Color(nsColor: color.nsColor.withAlphaComponent(0.95)))
                                .frame(width: 11, height: 11)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(session.pdfHighlightColor == color ? 0.8 : 0), lineWidth: 1.5)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            compactActionRow(icon: "highlighter", title: "Highlight Selection") {
                session.applyMarkupToSelection(.highlight)
            }
            compactActionRow(icon: "underline", title: "Underline Selection") {
                session.applyMarkupToSelection(.underline)
            }
            compactActionRow(icon: "strikethrough", title: "Strikethrough Selection") {
                session.applyMarkupToSelection(.strikeOut)
            }
            compactActionRow(
                icon: "note.text",
                title: "Add Sticky Note",
                isActive: session.pdfInteractionMode == .stickyNote
            ) {
                session.pdfInteractionMode = session.pdfInteractionMode == .stickyNote ? .browse : .stickyNote
            }
            compactActionRow(
                icon: "textbox",
                title: "Add Text Box",
                isActive: session.pdfInteractionMode == .freeText
            ) {
                session.pdfInteractionMode = session.pdfInteractionMode == .freeText ? .browse : .freeText
            }
            compactActionRow(
                icon: "pencil.tip",
                title: "Freehand Draw (Ink)",
                isActive: session.pdfInteractionMode == .ink
            ) {
                session.pdfInteractionMode = session.pdfInteractionMode == .ink ? .browse : .ink
            }
        }
    }

    private var pdfInsertAndMergeSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Compose & Merge")

            compactActionRow(icon: "photo.badge.plus", title: "Insert Image (or Drop)") {
                session.pickAndEmbedImageOnCurrentPage()
            }
            compactActionRow(icon: "doc.badge.plus", title: "Add Blank Page") {
                session.addStyledPage(.blank)
            }
            compactActionRow(icon: "text.alignleft", title: "Add Ruled Note Page") {
                session.addStyledPage(.ruled)
            }
            compactActionRow(icon: "squareshape.split.3x3", title: "Add Grid Page") {
                session.addStyledPage(.grid)
            }
            compactActionRow(icon: "rectangle.stack.badge.plus", title: "Slide In Pages from PDF…") {
                onRequestSlideInSheet()
            }
            compactActionRow(icon: "doc.on.doc", title: "Merge PDF at End…") {
                session.mergePDFPanel()
            }
        }
    }

    private var pdfSignatureSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                sectionHeader("Sign PDF")
                Spacer()
                Button {
                    onRequestSignaturePad()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .help("Draw New Signature")
            }

            if coordinator.savedSignatures.isEmpty {
                compactActionRow(icon: "signature", title: "Draw Signature…") {
                    onRequestSignaturePad()
                }
            } else {
                ForEach(coordinator.savedSignatures) { signature in
                    let isPlacing = session.pdfInteractionMode == .placeSignature
                        && session.pendingSignatureForPlacement?.id == signature.id
                    compactActionRow(
                        icon: "signature",
                        title: isPlacing ? "Click Page to Place “\(signature.name)”" : "Place “\(signature.name)”",
                        isActive: isPlacing
                    ) {
                        if isPlacing {
                            session.pdfInteractionMode = .browse
                            session.pendingSignatureForPlacement = nil
                        } else {
                            session.pendingSignatureForPlacement = signature
                            session.pdfInteractionMode = .placeSignature
                            session.showStatus("Click anywhere on the PDF page to sign")
                        }
                    }
                    .contextMenu {
                        Button("Delete Signature", role: .destructive) {
                            coordinator.deleteSignature(signature)
                        }
                    }
                }
            }
        }
    }

    private var pdfPageToolsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Page & File")
            compactActionRow(icon: "rotate.left", title: "Rotate Page Left") {
                session.rotateCurrentPDFPage(by: -90)
            }
            compactActionRow(icon: "rotate.right", title: "Rotate Page Right") {
                session.rotateCurrentPDFPage(by: 90)
            }
            compactActionRow(icon: "trash", title: "Delete Current Page") {
                session.deleteCurrentPDFPage()
            }
            compactActionRow(icon: "square.and.arrow.down", title: "Save PDF (⌘S)") {
                session.saveActivePDF()
            }
        }
    }

    // MARK: - Markdown Actions

    private func markdownSection(for tab: TabState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Markdown Mode")
            Picker("Mode", selection: $session.markdownViewMode) {
                ForEach(MarkdownViewMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            sectionHeader("Format & Insert")
                .padding(.top, 4)

            compactActionRow(icon: "wand.and.stars", title: "Auto-Format Document") {
                let current = session.markdownTexts[tab.id] ?? ""
                let binding = Binding<String>(
                    get: { session.markdownTexts[tab.id] ?? current },
                    set: { session.updateMarkdownText($0, for: tab.id) }
                )
                session.markdownController.formatDocument(updating: binding)
                session.showStatus("Formatted Markdown")
            }
            compactActionRow(icon: "bold", title: "Bold (**text**)") {
                session.markdownController.toggleBold()
            }
            compactActionRow(icon: "italic", title: "Italic (*text*)") {
                session.markdownController.toggleItalic()
            }
            compactActionRow(icon: "chevron.left.forwardslash.chevron.right", title: "Inline Code (`code`)") {
                session.markdownController.toggleInlineCode()
            }
            compactActionRow(icon: "number", title: "Heading (## )") {
                session.markdownController.insertPrefixAtCurrentLine("## ")
            }
            compactActionRow(icon: "checklist", title: "Checklist (- [ ] )") {
                session.markdownController.insertPrefixAtCurrentLine("- [ ] ")
            }
            compactActionRow(icon: "tablecells", title: "Insert Table") {
                session.markdownController.insertSnippet("\n| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n")
            }
            compactActionRow(icon: "square.and.arrow.down", title: "Save Note (⌘S)") {
                session.saveMarkdown(for: tab.id)
            }
        }
    }

    // MARK: - Image Actions

    private func imageSection(for tab: TabState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Image View")
            compactActionRow(icon: "plus.magnifyingglass", title: "Zoom In") {
                if let idx = session.activeTabIndex {
                    session.tabs[idx].zoomScale = min(4.0, session.tabs[idx].zoomScale + 0.25)
                }
            }
            compactActionRow(icon: "minus.magnifyingglass", title: "Zoom Out") {
                if let idx = session.activeTabIndex {
                    session.tabs[idx].zoomScale = max(0.25, session.tabs[idx].zoomScale - 0.25)
                }
            }
            compactActionRow(icon: "arrow.up.left.and.arrow.down.right", title: "Reset Zoom (100%)") {
                if let idx = session.activeTabIndex {
                    session.tabs[idx].zoomScale = 1.0
                }
            }
            compactActionRow(icon: "rotate.left", title: "Rotate Left") {
                session.imageRotations[tab.id, default: 0] -= 90
            }
            compactActionRow(icon: "rotate.right", title: "Rotate Right") {
                session.imageRotations[tab.id, default: 0] += 90
            }
        }
    }

    // MARK: - AI Kill-Switch Section

    private var aiControlSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("AI Controls")
            Button {
                coordinator.toggleAIEnabled()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: coordinator.appSettings.isAIEnabled ? "sparkles" : "nosign")
                        .font(.system(size: 12))
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(coordinator.appSettings.isAIEnabled ? "Disable All AI Features" : "All AI Features Disabled")
                            .font(.system(size: 12, weight: .medium))
                        Text(coordinator.appSettings.isAIEnabled ? "Phase 2/3 integrations armed" : "Zero AI calls or background tasks")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Shared Row Components

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }

    private func compactActionRow(
        icon: String,
        title: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(isActive ? Color.accentColor : .primary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
