import AppKit
import PDFKit
import PreviewCore
import SwiftUI

/// Markdown print settings with a preview of the pages sent to macOS.
public struct MarkdownPrintSheetView: View {
    public let markdown: String
    public let fileName: String
    public let baseDirectoryURL: URL?
    public let workspaceRootURL: URL?
    public let allowedImageRoots: [URL]?
    public let isInsideWorkspace: Bool
    public let loadRemoteImages: Bool
    public let renderHTML: Bool
    public let resolveImageURL: (@Sendable (String, Bool) -> URL?)?
    public let resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?
    public let onOptionsChanged: (MarkdownPDFExportOptions) -> Void
    public let onClose: () -> Void

    @State private var options: MarkdownPDFExportOptions
    @State private var preview: (options: MarkdownPDFExportOptions, document: PDFDocument)?
    @State private var isGeneratingPreview = false
    @State private var progressValue: Double = 0
    @State private var progressStatus: String = ""
    @State private var errorMessage: String?
    @State private var previewTask: Task<Void, Never>?

    public init(
        markdown: String,
        fileName: String,
        baseDirectoryURL: URL?,
        workspaceRootURL: URL?,
        allowedImageRoots: [URL]? = nil,
        isInsideWorkspace: Bool,
        loadRemoteImages: Bool,
        renderHTML: Bool,
        initialOptions: MarkdownPDFExportOptions,
        resolveImageURL: (@Sendable (String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil,
        onOptionsChanged: @escaping (MarkdownPDFExportOptions) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.markdown = markdown
        self.fileName = fileName
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceRootURL = workspaceRootURL
        self.allowedImageRoots = allowedImageRoots
        self.isInsideWorkspace = isInsideWorkspace
        self.loadRemoteImages = loadRemoteImages
        self.renderHTML = renderHTML
        self._options = State(initialValue: initialOptions)
        self.resolveImageURL = resolveImageURL
        self.resolveLinkMeta = resolveLinkMeta
        self.onOptionsChanged = onOptionsChanged
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                optionsSidebar
                    .frame(width: 316)

                Divider()

                previewPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            footerBar
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
        }
        .frame(minWidth: 900, minHeight: 640)
        .onAppear {
            schedulePreviewGeneration(immediate: true)
        }
        .onChange(of: options) { _, updated in
            onOptionsChanged(updated)
            schedulePreviewGeneration(immediate: false)
        }
        .onDisappear {
            previewTask?.cancel()
        }
    }

    private var optionsSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Print Markdown")
                    .font(.headline)

                sectionBox("Page Setup") {
                    Picker("Paper size", selection: $options.paperSize) {
                        ForEach(MarkdownPDFExportOptions.PaperSize.allCases) { size in
                            Text(size.displayName).tag(size)
                        }
                    }

                    Picker("Orientation", selection: $options.orientation) {
                        ForEach(MarkdownPDFExportOptions.Orientation.allCases) { orientation in
                            Text(orientation.displayName).tag(orientation)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Margins", selection: $options.marginPreset) {
                        ForEach(MarkdownPDFExportOptions.MarginPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }

                    if options.marginPreset == .custom {
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                            GridRow {
                                marginField("Top (in)", value: $options.customMarginTopInches)
                                marginField("Bottom (in)", value: $options.customMarginBottomInches)
                            }
                            GridRow {
                                marginField("Left (in)", value: $options.customMarginLeftInches)
                                marginField("Right (in)", value: $options.customMarginRightInches)
                            }
                        }
                    }
                }

                sectionBox("Title & Metadata") {
                    Toggle("Include title", isOn: $options.includeTitle)

                    if options.includeTitle {
                        Picker("Title source", selection: $options.titleSource) {
                            ForEach(MarkdownPDFExportOptions.TitleSource.allCases) { source in
                                Text(source.displayName).tag(source)
                            }
                        }
                    }

                    TextField("PDF Title (optional)", text: $options.metadataTitle)
                        .textFieldStyle(.roundedBorder)
                    TextField("Author (optional)", text: $options.metadataAuthor)
                        .textFieldStyle(.roundedBorder)
                }

                sectionBox("Layout & Typography") {
                    Picker("Font size", selection: $options.fontSize) {
                        ForEach(MarkdownPDFExportOptions.FontSize.allCases) { size in
                            Text(size.displayName).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Theme", selection: $options.theme) {
                        ForEach(MarkdownPDFExportOptions.Theme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }

                    Toggle("Scale tables to fit page width", isOn: $options.scaleTablesToFit)

                    if !options.scaleTablesToFit {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Table scale")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int(options.tableScalePercent.rounded()))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $options.tableScalePercent, in: 50...100, step: 5)
                        }
                    }

                    Toggle("Wrap long code lines", isOn: $options.wrapCodeLines)
                }

                sectionBox("Page Chrome & Links") {
                    Toggle("Page numbers", isOn: $options.showPageNumbers)
                    Toggle("Header with title", isOn: $options.showHeaderWithTitle)
                    Toggle("Show URLs as footnotes", isOn: $options.showURLsAsFootnotes)
                }

                Button("Reset to defaults") {
                    options = .default
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(18)
        }
        .background(.background)
    }

    private func sectionBox<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
        }
    }

    private func marginField(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            TextField(label, value: value, format: .number.precision(.fractionLength(0...2)))
                .textFieldStyle(.roundedBorder)
        }
    }

    private var previewPane: some View {
        ZStack(alignment: .topTrailing) {
            Color(nsColor: .underPageBackgroundColor)

            if let previewDocument = preview?.document {
                PaginatedPDFPreviewView(document: previewDocument)
            } else if !isGeneratingPreview {
                ContentUnavailableView(
                    "No Preview Available",
                    systemImage: "doc.richtext",
                    description: Text(errorMessage ?? "Adjust print options to render preview.")
                )
            }

            if let previewDocument = preview?.document {
                Text("\(previewDocument.pageCount) \(previewDocument.pageCount == 1 ? "page" : "pages")")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.regular, in: Capsule())
                    .padding(12)
            }

            if isGeneratingPreview {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        ProgressView(value: progressValue, total: 1.0)
                            .progressViewStyle(.linear)
                            .frame(width: 140)
                        Text(progressStatus.isEmpty ? "Rendering PDF…" : progressStatus)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Button("Cancel") {
                            cancelCurrentOperation()
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: Capsule())
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                    .padding(16)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var footerBar: some View {
        HStack {
            if let errorMessage, !errorMessage.isEmpty {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }

            Spacer()

            Button("Cancel") {
                onClose()
            }
            .keyboardShortcut(.cancelAction)

            Button("Print…") {
                printPreview()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(preview?.options != options)
        }
    }

    private func cancelCurrentOperation() {
        previewTask?.cancel()
        previewTask = nil
        isGeneratingPreview = false
    }

    private func schedulePreviewGeneration(immediate: Bool) {
        previewTask?.cancel()
        let currentOptions = options
        isGeneratingPreview = false
        if preview?.options == currentOptions {
            errorMessage = nil
            return
        }

        previewTask = Task { @MainActor in
            if !immediate {
                do {
                    try await Task.sleep(for: .milliseconds(220))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }

            errorMessage = nil
            isGeneratingPreview = true
            progressValue = 0.05
            progressStatus = "Preparing layout…"

            do {
                let data = try await MarkdownPDFExporter.generatePDFData(
                    markdown: markdown,
                    fileName: fileName,
                    baseDirectoryURL: baseDirectoryURL,
                    workspaceRootURL: workspaceRootURL,
                    allowedImageRoots: allowedImageRoots,
                    isInsideWorkspace: isInsideWorkspace,
                    loadRemoteImages: loadRemoteImages,
                    renderHTML: renderHTML,
                    options: currentOptions,
                    resolveImageURL: resolveImageURL,
                    resolveLinkMeta: resolveLinkMeta
                ) { progress, status in
                    progressValue = progress
                    progressStatus = status
                }
                guard !Task.isCancelled, options == currentOptions else { return }
                guard let document = PDFDocument(data: data) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                preview = (currentOptions, document)
                isGeneratingPreview = false
            } catch {
                guard !Task.isCancelled else { return }
                isGeneratingPreview = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func printPreview() {
        guard let preview, preview.options == options else { return }
        guard let operation = Self.makePrintOperation(document: preview.document, options: options, fileName: fileName) else {
            errorMessage = "Could not open the print dialog."
            return
        }
        if operation.run() {
            onClose()
        }
    }

    static func makePrintOperation(
        document: PDFDocument,
        options: MarkdownPDFExportOptions,
        fileName: String
    ) -> NSPrintOperation? {
        guard let printInfo = NSPrintInfo.shared.copy() as? NSPrintInfo else { return nil }
        printInfo.orientation = .portrait
        printInfo.paperSize = options.paperSize.portraitSize
        printInfo.orientation = options.orientation == .landscape ? .landscape : .portrait
        // The paginated PDF already contains the margins chosen in the preview.
        printInfo.topMargin = 0
        printInfo.bottomMargin = 0
        printInfo.leftMargin = 0
        printInfo.rightMargin = 0

        let operation = document.printOperation(for: printInfo, scalingMode: .pageScaleDownToFit, autoRotate: false)
        operation?.jobTitle = MarkdownPDFExporter.cleanTitleBaseName(from: fileName)
        operation?.showsPrintPanel = true
        operation?.showsProgressPanel = true
        return operation
    }
}

private struct PaginatedPDFPreviewView: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.delegate = PDFLinkGuard.shared
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.autoScales = true
        view.backgroundColor = .underPageBackgroundColor
        view.document = document
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document {
            view.document = document
            view.autoScales = true
        }
    }
}
