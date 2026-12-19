import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI

/// Right inspector (`Cmd+Opt+B`) showing PDF editing & document actions with keyboard shortcuts
/// and armed selection support (trigger tool -> select any text to apply).
struct RightInspectorView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PDFPageAppearance.defaultsKey) private var pdfPageAppearance: PDFPageAppearance = .defaultAppearance
    @Bindable var session: WorkspaceSessionController

    var onRequestSlideInSheet: () -> Void
    var onRequestSignaturePad: () -> Void

    @State private var isBacklinksExpanded = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let tab = session.activeTab {
                    tagSection(for: tab)
                    historyAndViewSection(for: tab)

                    switch tab.kind {
                    case .pdf:
                        pdfMarkupSection
                        pdfInsertAndMergeSection
                        pdfSignatureSection
                        pdfPageToolsSection
                    case .markdown:
                        markdownSection(for: tab)
                        if session.isTabInsideWorkspace(tab) {
                            backlinksSection(for: tab)
                        }
                    case .json:
                        VStack(alignment: .leading, spacing: 6) {
                            sectionHeader("JSON")
                            compactActionRow(icon: "curlybraces", title: "Format JSON", shortcut: "⌘⌥⇧F") {
                                session.autoFormatActiveMarkdown()
                            }
                        }
                    case .rtf:
                        VStack(alignment: .leading, spacing: 6) {
                            sectionHeader("Rich Text")
                            compactActionRow(icon: "bold", title: "Bold", shortcut: "⌘⇧B") {
                                session.formatRTF(.bold)
                            }
                            compactActionRow(icon: "italic", title: "Italic", shortcut: "⌘I") {
                                session.formatRTF(.italic)
                            }
                            compactActionRow(icon: "underline", title: "Underline", shortcut: "⌘U") {
                                session.formatRTF(.underline)
                            }
                            compactActionRow(icon: "textformat", title: "Show Fonts") {
                                session.formatRTF(.fonts)
                            }
                            compactActionRow(icon: "paintpalette", title: "Text Color") {
                                session.formatRTF(.color)
                            }
                        }
                        .disabled(!session.canEditActiveRTF)
                    case .text:
                        EmptyView()
                    case .image:
                        imageSection(for: tab)
                    case .graph:
                        graphSection
                    case .epub:
                        epubMarkupSection
                        Divider().opacity(0.45)
                        epubLayoutSection(for: tab)
                    case .unsupported:
                        EmptyView()
                    }
                } else {
                    Text("Open a PDF, Markdown note, or image to see editing tools.")
                        .font(.caption)
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                        .padding(.top, 8)
                }
            }
            .padding(12)
            .persistVerticalScrollOffset(
                contextKey: "right:\(session.workspace.id.uuidString):\(session.activeGroup?.id.uuidString ?? "ws")",
                storedOffsetY: session.uiState.rightScrollOffsetY,
                onScrollOffsetChanged: { session.updateRightInspectorScrollOffset($0) }
            )
        }
        .scrollContentBackground(.hidden)
        .foregroundStyle(AppSurfaceColors.sidebarLabel)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Document Tagging (todo, doing, done)

    private func tagSection(for tab: TabState) -> some View {
        let currentTag = session.tag(for: tab.filePath)
        let shortcuts: [DocumentTag: String] = [.todo: "⌘⇧1", .doing: "⌘⇧2", .done: "⌘⇧3"]
        return VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Status Tag")
            HStack(spacing: 4) {
                ForEach([DocumentTag.todo, .doing, .done]) { tag in
                    let isSelected = currentTag == tag
                    Button {
                        session.setTagForActiveDocument(tag)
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
                                .fill(isSelected ? tag.swiftUIColor.opacity(0.20) : AppSurfaceColors.sidebarButtonFill)
                        )
                        .foregroundStyle(isSelected ? tag.swiftUIColor : AppSurfaceColors.sidebarLabel)
                    }
                    .buttonStyle(.plain)
                    .help("Tag as \(tag.displayName) (\(shortcuts[tag] ?? ""))")
                }
            }
        }
    }

    // MARK: - Undo / Redo & Quick View Actions

    private func historyAndViewSection(for tab: TabState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionHeader("History & View")
            HStack(spacing: 4) {
                Button {
                    session.undoActiveDocument()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 11))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(AppSurfaceColors.sidebarButtonFill))
                }
                .buttonStyle(.plain)
                .disabled(!session.canUndoActiveDocument)
                .help("Undo (⌘Z)")

                Button {
                    session.redoActiveDocument()
                } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward")
                        .font(.system(size: 11))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(AppSurfaceColors.sidebarButtonFill))
                }
                .buttonStyle(.plain)
                .disabled(!session.canRedoActiveDocument)
                .help("Redo (⌘⇧Z)")
            }

            if tab.kind == .pdf {
                compactActionRow(
                    icon: "sidebar.squares.left",
                    title: "Page Thumbnails",
                    shortcut: "⌘⌥P",
                    isActive: session.isPDFThumbnailsVisible
                ) {
                    session.isPDFThumbnailsVisible.toggle()
                }
            }
            if tab.kind == .pdf || tab.kind == .epub {
                compactActionRow(icon: "plus.magnifyingglass", title: "Zoom In", shortcut: "⌘+") {
                    session.zoomActiveDocument(by: 0.25)
                }
                compactActionRow(icon: "minus.magnifyingglass", title: "Zoom Out", shortcut: "⌘-") {
                    session.zoomActiveDocument(by: -0.25)
                }
                if tab.kind == .epub {
                    compactActionRow(icon: "arrow.up.left.and.arrow.down.right", title: "Actual Size (100%)", shortcut: "⌘0") {
                        session.zoomActiveDocument(by: nil, reset: true)
                    }
                } else {
                    compactActionRow(icon: "arrow.up.left.and.arrow.down.right", title: "Zoom to Fit", shortcut: "⌘⌥0") {
                        session.zoomActiveDocument(by: nil, fit: true)
                    }
                    compactActionRow(icon: "arrow.left.and.right", title: "Fit Width", shortcut: "⌘⌥W") {
                        session.zoomToFitWidth()
                    }
                    compactActionRow(icon: "arrow.up.and.down", title: "Fit Height", shortcut: "⌘⌥H") {
                        session.zoomToFitHeight()
                    }
                }
            }
        }
    }

    // MARK: - PDF Compact Action List

    private var pdfMarkupSection: some View {
        let readOnly = session.isActivePDFReadOnly
        let readOnlyHelp = readOnly ? "This PDF is read-only or locked." : nil
        return VStack(alignment: .leading, spacing: 4) {
            sharedMarkupHeaderAndColorPicker()
            sharedTextMarkupRows(isDisabled: readOnly, helpText: readOnlyHelp)
            compactActionRow(
                icon: "textbox",
                title: "Text Box",
                shortcut: "⌘⌥T",
                isActive: session.pdfInteractionMode == .freeText,
                isDisabled: readOnly,
                helpText: readOnlyHelp
            ) {
                session.togglePDFInteractionMode(.freeText)
            }
            compactActionRow(
                icon: "pencil.tip",
                title: "Freehand Draw",
                shortcut: "⌘⇧D",
                isActive: session.pdfInteractionMode == .ink,
                isDisabled: readOnly,
                helpText: readOnlyHelp
            ) {
                session.togglePDFInteractionMode(.ink)
            }
            if session.pdfInteractionMode == .ink {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Brush Size  \(session.pdfBrushSize, specifier: "%.1f") pt")
                        .font(.caption.monospacedDigit())
                    Slider(value: $session.pdfBrushSize, in: 1...20, step: 0.5)
                        .accessibilityLabel("Brush Size")
                }
            }
            compactActionRow(
                icon: "eraser",
                title: "Eraser",
                shortcut: "⌃E",
                isActive: session.pdfInteractionMode == .eraseInk,
                isDisabled: readOnly,
                helpText: readOnlyHelp
            ) {
                session.togglePDFInteractionMode(.eraseInk)
            }
            if session.pdfInteractionMode == .eraseInk {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Eraser Mode", selection: $session.pdfEraserMode) {
                        ForEach(PDFEraserMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Eraser Mode")

                    if session.pdfEraserMode == .partial {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Eraser Size  \(Int(session.pdfEraserSize.rounded())) pt")
                                .font(.caption.monospacedDigit())
                            Slider(
                                value: $session.pdfEraserSize,
                                in: PDFEraserPreferences.minSize...PDFEraserPreferences.maxSize,
                                step: 1
                            )
                            .accessibilityLabel("Eraser Size")
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
            }
        }
    }

    private var pdfInsertAndMergeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Compose & Merge")

            compactActionRow(icon: "photo.badge.plus", title: "Insert Image", shortcut: "⌘⇧I") {
                session.pickAndEmbedImageOnCurrentPage()
            }

            // Live visual paper style cards for inserting Blank, Ruled, or Grid pages
            HStack(spacing: 6) {
                ForEach(PDFBlankPageStyle.allCases) { style in
                    Button {
                        session.addStyledPage(style)
                    } label: {
                        VStack(spacing: 3) {
                            MiniPageStylePreview(style: style)
                                .frame(height: 36)
                            Text(style.rawValue.capitalized)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(AppSurfaceColors.sidebarButtonFill)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Insert \(style.displayName)")
                }
            }

            compactActionRow(icon: "rectangle.stack.badge.plus", title: "Slide In Pages…", shortcut: "⌘⌥S") {
                onRequestSlideInSheet()
            }
            compactActionRow(icon: "doc.on.doc", title: "Merge PDF…", shortcut: "⌘⌥M") {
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
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                }
                .buttonStyle(.borderless)
                .help("Draw New Signature")
            }

            if coordinator.savedSignatures.isEmpty {
                compactActionRow(icon: "signature", title: "Draw Signature…", shortcut: "⌘⌥G") {
                    onRequestSignaturePad()
                }
            } else {
                ForEach(Array(coordinator.savedSignatures.enumerated()), id: \.element.id) { idx, signature in
                    let isPlacing = session.pdfInteractionMode == .placeSignature
                        && session.pendingSignatureForPlacement?.id == signature.id
                    compactActionRow(
                        icon: "signature",
                        title: isPlacing ? "Click Page to Sign" : "Place “\(signature.name)”",
                        shortcut: idx == 0 ? "⌘⌥G" : nil,
                        isActive: isPlacing,
                        isDisabled: session.isActivePDFReadOnly,
                        helpText: session.isActivePDFReadOnly ? "This PDF is read-only or locked." : nil
                    ) {
                        session.toggleSignaturePlacement(signature)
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
            compactActionRow(icon: "rotate.left", title: "Rotate Left", shortcut: "⌘L") {
                session.rotateCurrentPDFPage(by: -90)
            }
            compactActionRow(icon: "rotate.right", title: "Rotate Right", shortcut: "⌘R") {
                session.rotateCurrentPDFPage(by: 90)
            }
            compactActionRow(icon: "trash", title: "Delete Page", shortcut: "⌘⌥⌫") {
                session.deleteCurrentPDFPage()
            }
            compactActionRow(
                icon: "selection.pin.in.out",
                title: "Mark Redaction",
                isActive: session.pdfInteractionMode == .redact,
                isDisabled: session.isActivePDFReadOnly,
                helpText: session.isActivePDFReadOnly ? "This PDF is read-only or locked." : nil
            ) {
                session.togglePDFInteractionMode(.redact)
            }
            compactActionRow(icon: "printer", title: "Print…", shortcut: "⌘P") {
                session.printActiveDocument()
            }
        }
    }

    // MARK: - Markdown Actions

    private func markdownSection(for tab: TabState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                sectionHeader("Markdown Mode")
                Spacer()
                KeycapShortcutView(shortcut: "⌘⇧P", isActive: false)
            }
            Picker("Mode", selection: Binding(
                get: { session.markdownViewMode(for: tab.id) },
                set: { session.setMarkdownViewMode($0, for: tab.id) }
            )) {
                ForEach(MarkdownViewMode.allCases) { mode in
                    Text(mode.displayName)
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack {
                sectionHeader("Content Width")
                Spacer()
                KeycapShortcutView(shortcut: "⌃⌘W", isActive: session.markdownContentWidth(for: tab.id) == .fullWidth)
            }
            .padding(.top, 2)
            Picker("Content Width", selection: Binding(
                get: { session.markdownContentWidth(for: tab.id) },
                set: { session.setMarkdownContentWidth($0, for: tab.id) }
            )) {
                ForEach(MarkdownContentWidth.allCases) { width in
                    Text(width.displayName)
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                        .tag(width)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            sectionHeader("Format & Insert")
                .padding(.top, 4)

            compactActionRow(icon: "wand.and.stars", title: "Auto-Format", shortcut: "⌘⌥⇧F") {
                session.autoFormatActiveMarkdown()
            }
            compactActionRow(
                icon: "bold",
                title: "Bold",
                shortcut: "⌘⇧B",
                isActive: session.armedMarkdownFormat == .bold
            ) {
                session.triggerMarkdownFormat(.bold)
            }
            compactActionRow(
                icon: "italic",
                title: "Italic",
                shortcut: "⌘I",
                isActive: session.armedMarkdownFormat == .italic
            ) {
                session.triggerMarkdownFormat(.italic)
            }
            compactActionRow(
                icon: "chevron.left.forwardslash.chevron.right",
                title: "Inline Code",
                shortcut: "⌘⇧C",
                isActive: session.armedMarkdownFormat == .inlineCode
            ) {
                session.triggerMarkdownFormat(.inlineCode)
            }
            compactActionRow(icon: "curlybraces.square", title: "Code Block",
                             helpText: "Insert a fenced code block or wrap the selection") {
                session.armedMarkdownFormat = nil
                if session.markdownViewMode(for: tab.id) == .preview {
                    session.setMarkdownViewMode(.split, for: tab.id)
                }
                session.markdownController(for: tab.id).insertCodeBlock()
            }
            compactActionRow(icon: "checklist", title: "Checklist (- [ ] )", shortcut: "⌘⇧L") {
                session.markdownController(for: tab.id).insertPrefixAtCurrentLine("- [ ] ")
            }
            compactActionRow(icon: "tablecells", title: "Insert Table", shortcut: "⌘⇧K") {
                session.markdownController(for: tab.id).insertSnippet("\n| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n")
            }
            compactActionRow(icon: "printer", title: "Print…", shortcut: "⌘P") {
                session.printActiveDocument()
            }
        }
    }

    // MARK: - Backlinks (Linked Mentions)

    private func backlinksSection(for tab: TabState) -> some View {
        let mentions = session.activeBacklinks()
        let grouped = Dictionary(grouping: mentions) { $0.sourceURL }
        let orderedSources = grouped.keys.sorted {
            $0.deletingPathExtension().lastPathComponent.localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending
        }

        return VStack(alignment: .leading, spacing: 6) {
            Divider().opacity(0.45)

            Button {
                isBacklinksExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isBacklinksExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Text("LINKED MENTIONS")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Spacer()
                    Text("\(mentions.count)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(AppSurfaceColors.sidebarButtonFill))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            if isBacklinksExpanded {
                if mentions.isEmpty {
                    Text("No notes in this workspace link here yet.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(orderedSources, id: \.path) { sourceURL in
                            if let groupMentions = grouped[sourceURL], let first = groupMentions.first {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "doc.text")
                                            .font(.system(size: 10))
                                            .foregroundStyle(Color.accentColor)
                                        Text(first.sourceTitle)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(groupMentions.count)")
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    .help(first.relativePath)

                                    ForEach(groupMentions) { mention in
                                        Button {
                                            let commandHeld = NSEvent.modifierFlags.contains(.command)
                                            session.openBacklink(mention, inNewTab: commandHeld)
                                        } label: {
                                            HStack(alignment: .top, spacing: 6) {
                                                Text("L\(mention.lineNumber)")
                                                    .font(.system(size: 9.5, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                                    .frame(minWidth: 26, alignment: .leading)
                                                Text(mention.snippet)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.primary.opacity(0.88))
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 4)
                                            .background(
                                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                    .fill(AppSurfaceColors.sidebarButtonFill)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                        .help("Open \(first.relativePath):\(mention.lineNumber) (⌘Click for new tab)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var epubMarkupSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            sharedMarkupHeaderAndColorPicker()
            sharedTextMarkupRows(isDisabled: false, helpText: nil)
        }
    }

    private func sharedMarkupHeaderAndColorPicker() -> some View {
        let usesDarkPages = session.activeTab?.kind == .pdf
            && pdfPageAppearance.usesDarkPages(systemIsDark: colorScheme == .dark)
        return HStack {
            sectionHeader("Annotate")
            Spacer()
            if session.pdfInteractionMode.usesFixedBlackMarkup {
                Label("Black", systemImage: "circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if session.pdfInteractionMode == .freeText {
                let displayColor = Color(nsColor: session.annotationIndicatorColor(usesDarkPages: usesDarkPages))
                HStack(spacing: 5) {
                    Circle()
                        .fill(displayColor)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.45), lineWidth: 0.75))
                    Text("Text")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Active Text Box Color")
            } else {
                HStack(spacing: 4) {
                    ForEach(PDFHighlightColor.allCases) { color in
                        Button {
                            session.pdfHighlightColor = color
                        } label: {
                            Circle()
                                .fill(Color(nsColor: color.solidNSColor))
                                .frame(width: 11, height: 11)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(session.pdfHighlightColor == color ? 0.85 : 0), lineWidth: 1.5)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("\(color.displayName) (⌥↑ / ⌥↓)")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func sharedTextMarkupRows(isDisabled: Bool, helpText: String?) -> some View {
        compactActionRow(
            icon: "highlighter",
            title: "Highlight",
            shortcut: "⌘⇧H",
            isActive: session.pdfInteractionMode == .highlight,
            isDisabled: isDisabled,
            helpText: helpText
        ) {
            session.triggerAnnotationTool(.highlight)
        }
        compactActionRow(
            icon: "underline",
            title: "Underline",
            shortcut: "⌘⇧U",
            isActive: session.pdfInteractionMode == .underline,
            isDisabled: isDisabled,
            helpText: helpText
        ) {
            session.triggerAnnotationTool(.underline)
        }
        compactActionRow(
            icon: "strikethrough",
            title: "Strikethrough",
            shortcut: "⌘⇧X",
            isActive: session.pdfInteractionMode == .strikeOut,
            isDisabled: isDisabled,
            helpText: helpText
        ) {
            session.triggerAnnotationTool(.strikeOut)
        }
        compactActionRow(
            icon: "note.text",
            title: "Sticky Note",
            shortcut: "⌘⇧M",
            isActive: session.pdfInteractionMode == .stickyNote,
            isDisabled: isDisabled,
            helpText: helpText
        ) {
            session.triggerAnnotationTool(.stickyNote)
        }
    }

    private func epubLayoutSection(for tab: TabState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Chapters")
            compactActionRow(icon: "chevron.left", title: "Previous Chapter", shortcut: "←") {
                session.stepEPUBChapter(by: -1)
            }
            compactActionRow(icon: "chevron.right", title: "Next Chapter", shortcut: "→") {
                session.stepEPUBChapter(by: 1)
            }
            Text("Use ↑ / ↓ to scroll and ← / → to switch chapters.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.top, 2)
        }
    }

    private var graphSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("Knowledge Graph")
            Text("Click any node to open the note. ⌘Click opens it in a background tab. Drag nodes to pin their layout.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Image Actions

    private func imageSection(for tab: TabState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionHeader("Image View")
            compactActionRow(icon: "plus.magnifyingglass", title: "Zoom In", shortcut: "⌘+") {
                session.zoomActiveImage(by: 0.25)
            }
            compactActionRow(icon: "minus.magnifyingglass", title: "Zoom Out", shortcut: "⌘-") {
                session.zoomActiveImage(by: -0.25)
            }
            compactActionRow(icon: "arrow.up.left.and.arrow.down.right", title: "Reset Zoom (100%)") {
                session.zoomActiveImage(by: nil, reset: true)
            }
            compactActionRow(icon: "rotate.left", title: "Rotate Left", shortcut: "⌘L") {
                session.rotateActiveDocument(by: -90)
            }
            compactActionRow(icon: "rotate.right", title: "Rotate Right", shortcut: "⌘R") {
                session.rotateActiveDocument(by: 90)
            }
        }
    }

    // MARK: - Shared Row Components

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(AppSurfaceColors.sidebarLabel)
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }

    private func compactActionRow(
        icon: String,
        title: String,
        shortcut: String? = nil,
        isActive: Bool = false,
        isDisabled: Bool = false,
        helpText: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(isActive ? Color.accentColor.opacity(0.76) : AppSurfaceColors.sidebarLabel)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    .lineLimit(1)
                Spacer()
                if let shortcut {
                    KeycapShortcutView(shortcut: shortcut, isActive: isActive)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .opacity(isDisabled ? 0.45 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(helpText ?? "")
    }
}

private struct MiniPageStylePreview: View {
    let style: PDFBlankPageStyle

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.primary.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                )

            Canvas { ctx, size in
                let lineColor = Color.primary.opacity(0.24)
                switch style {
                case .blank:
                    break
                case .ruled:
                    var y: CGFloat = 7
                    while y < size.height - 4 {
                        var path = Path()
                        path.move(to: CGPoint(x: 4, y: y))
                        path.addLine(to: CGPoint(x: size.width - 4, y: y))
                        ctx.stroke(path, with: .color(lineColor), lineWidth: 0.6)
                        y += 6
                    }
                case .grid:
                    var y: CGFloat = 6
                    while y < size.height - 3 {
                        var path = Path()
                        path.move(to: CGPoint(x: 3, y: y))
                        path.addLine(to: CGPoint(x: size.width - 3, y: y))
                        ctx.stroke(path, with: .color(lineColor), lineWidth: 0.5)
                        y += 6
                    }
                    var x: CGFloat = 6
                    while x < size.width - 3 {
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: 3))
                        path.addLine(to: CGPoint(x: x, y: size.height - 3))
                        ctx.stroke(path, with: .color(lineColor), lineWidth: 0.5)
                        x += 6
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
    }
}
