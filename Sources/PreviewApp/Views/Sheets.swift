import AppKit
import PDFKit
import PreviewCore
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

struct NewWorkspaceSheet: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss

    var onCreated: (Workspace) -> Void

    @State private var name = ""
    @State private var color: WorkspaceColor = .sage
    @State private var folderURL: URL?

    private var nameProblem: NamePolicy.Problem? { coordinator.nameProblem(name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text("📚")
                    .font(.title3)
                Text("New Workspace")
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("e.g., CS201 Algorithms", text: $name)
                    .textFieldStyle(.roundedBorder)
                NameProblemLabel(problem: nameProblem)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Color")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    ForEach(WorkspaceColor.allCases) { option in
                        Button {
                            color = option
                        } label: {
                            Circle()
                                .fill(option.swiftUIColor)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(color == option ? 0.85 : 0), lineWidth: 2)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(option.displayName)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Folder (Optional)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                HStack {
                    Text(folderURL?.path ?? "No folder selected")
                        .font(.caption)
                        .foregroundStyle(folderURL == nil ? .tertiary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.canCreateDirectories = true
                        if panel.runModal() == .OK {
                            folderURL = panel.url
                            if name.isEmpty, let chosen = panel.url {
                                name = NamePolicy.available(chosen.lastPathComponent, existing: coordinator.names())
                            }
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create") {
                    let created = coordinator.createWorkspace(name: name, color: color, rootURL: folderURL)
                    onCreated(created)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(
                    nameProblem != nil
                        || (name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && folderURL == nil)
                )
            }
        }
        .padding(20)
        .frame(width: 390)
    }
}

struct SlideInPagesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var session: WorkspaceSessionController

    @State private var sourceURL: URL?
    @State private var sourceDoc: PDFDocument?
    @State private var selectedIndices: Set<Int> = []
    @State private var insertAfterCurrentPage = true

    private let engine = PDFDocumentEngine()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Slide In Pages from Another PDF")
                    .font(.headline)
                Spacer()
                Button("Choose PDF…") {
                    pickSourcePDF()
                }
            }

            if let sourceURL, let sourceDoc {
                HStack {
                    Text("\(sourceURL.lastPathComponent) — \(sourceDoc.pageCount) pages")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Select All") {
                        selectedIndices = Set(0..<sourceDoc.pageCount)
                    }
                    .buttonStyle(.link)
                    Button("Clear") {
                        selectedIndices.removeAll()
                    }
                    .buttonStyle(.link)
                }

                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 12)], spacing: 12) {
                        ForEach(0..<sourceDoc.pageCount, id: \.self) { index in
                            pageTile(doc: sourceDoc, index: index)
                        }
                    }
                    .padding(4)
                }
                .frame(height: 290)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))

                Toggle("Insert right after current page", isOn: $insertAfterCurrentPage)
                    .font(.callout)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Pick a source PDF to preview and slide selected pages into the active document.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 220)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Slide In \(selectedIndices.count) Page(s)") {
                    if let sourceDoc {
                        session.slideInPages(
                            from: sourceDoc,
                            indices: IndexSet(selectedIndices),
                            afterCurrentPage: insertAfterCurrentPage
                        )
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedIndices.isEmpty || sourceDoc == nil)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            if sourceDoc == nil {
                pickSourcePDF()
            }
        }
    }

    private func pageTile(doc: PDFDocument, index: Int) -> some View {
        let isSelected = selectedIndices.contains(index)
        let thumb = engine.thumbnail(for: doc, pageIndex: index, size: CGSize(width: 110, height: 145))

        return Button {
            if isSelected {
                selectedIndices.remove(index)
            } else {
                selectedIndices.insert(index)
            }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    if let thumb {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(height: 115)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    } else {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.secondary.opacity(0.1))
                            .frame(width: 85, height: 115)
                    }

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .background(Circle().fill(.background))
                        .padding(4)
                }
                Text("Page \(index + 1)")
                    .font(.caption)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private func pickSourcePDF() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.pdf]
        panel.message = "Select source PDF to slide pages from"
        if panel.runModal() == .OK, let url = panel.url, let doc = try? engine.openDocument(at: url) {
            sourceURL = url
            sourceDoc = doc
            selectedIndices = []
        }
    }
}

enum NewDocumentType: String, CaseIterable, Identifiable {
    case markdown = "md"
    case pdf = "pdf"

    var id: String { rawValue }
}

/// Shown in a `SearchPaletteOverlay`, because glass only picks up the document behind it inside the same window.
struct NewDocumentPanel: View {
    static let width: CGFloat = 370
    let session: WorkspaceSessionController

    @State private var selectedType: NewDocumentType = .markdown
    @State private var fileName: String = ""
    @State private var pdfStyle: PDFBlankPageStyle = .ruled
    @State private var focusRequest = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("New Document")
                    .font(.headline)
                Spacer()
                if let vaultName = session.workspace.rootURL?.lastPathComponent {
                    Label(vaultName, systemImage: "folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 10) {
                documentTypeCard(
                    type: .markdown,
                    extensionLabel: ".md",
                    title: "Markdown Note",
                    icon: "doc.text"
                )
                documentTypeCard(
                    type: .pdf,
                    extensionLabel: ".pdf",
                    title: "PDF Document",
                    icon: "doc.richtext"
                )
            }

            if selectedType == .pdf {
                VStack(spacing: 8) {
                    Picker("Page Style", selection: $pdfStyle) {
                        ForEach(PDFBlankPageStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)

                    PDFPageStyleLivePreview(style: pdfStyle)
                        .frame(height: 86)
                }
            }

            // The palettes' field, which takes the keyboard from a PDF or an editor underneath.
            QuickOpenSearchField(
                text: $fileName,
                placeholder: selectedType == .markdown ? "Note name (e.g., Lecture 5)" : "PDF name (e.g., Scratchpad)",
                focusRequest: focusRequest,
                isPresented: { session.isNewDocumentPanelPresented },
                onStep: { _ in },
                onSubmit: { _ in createAndDismiss() },
                onCancel: dismiss
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack {
                Spacer()
                Button("Cancel", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                Button("Create .\(selectedType.rawValue)") {
                    createAndDismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .background(NewDocumentTabKeyMonitor {
            selectedType = selectedType == .markdown ? .pdf : .markdown
            focusRequest += 1
        })
        .onAppear {
            selectedType = (session.preferredNewDocumentType == .pdf) ? .pdf : .markdown
            if !session.pendingNewDocumentName.isEmpty {
                fileName = session.pendingNewDocumentName
            }
        }
        .onDisappear {
            session.preferredNewDocumentType = .markdown
            session.pendingNewDocumentName = ""
        }
    }

    private func documentTypeCard(
        type: NewDocumentType,
        extensionLabel: String,
        title: String,
        icon: String
    ) -> some View {
        let isSelected = selectedType == type
        return Button {
            selectedType = type
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(isSelected ? session.workspace.color.swiftUIColor : .secondary)
                Text(extensionLabel)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? session.workspace.color.swiftUIColor.opacity(0.14) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? session.workspace.color.swiftUIColor.opacity(0.7) : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func dismiss() { session.isNewDocumentPanelPresented = false }

    private func createAndDismiss() {
        // Return can reach both the field and the default button.
        guard session.isNewDocumentPanelPresented else { return }
        let targetName = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = targetName.isEmpty ? "Untitled" : targetName
        dismiss()
        switch selectedType {
        case .markdown:
            session.createNewMarkdownNote(named: resolvedName)
        case .pdf:
            session.createNewPDFDocument(named: resolvedName, style: pdfStyle)
        }
    }
}

private struct NewDocumentTabKeyMonitor: NSViewRepresentable {
    let onTab: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onTab = onTab
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.onTab = onTab
    }

    final class MonitorView: NSView {
        var onTab: (() -> Void)?
        nonisolated(unsafe) private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let modifiers = event.modifierFlags.intersection([.command, .option, .control])
                guard let self, let window = self.window, event.window === window,
                      event.keyCode == 48, modifiers.isEmpty else { return event }
                if !event.isARepeat { self.onTab?() }
                return nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

enum GroupScopeChoice: String, CaseIterable, Identifiable {
    case inWorkspace
    case independent

    var id: String { rawValue }
}

struct NewGroupSheet: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @Bindable var session: WorkspaceSessionController

    @State private var name = ""
    @State private var color: WorkspaceColor = .ocean
    @State private var scope: GroupScopeChoice = .inWorkspace
    @State private var selectedWorkspaceID: UUID?
    @State private var includeOpenTabs = true
    @FocusState private var isNameFocused: Bool

    private var nameProblem: NamePolicy.Problem? { coordinator.nameProblem(name) }

    private var isIndependentContext: Bool {
        session.isTemporaryWindow || session.activeGroup?.isIndependent == true
            || !coordinator.isPersistedWorkspace(session.workspace.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 8) {
                Image(systemName: "t.square")
                    .font(.title3)
                Text("New Group")
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Group Name")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("e.g., Midterm Review or Reading List", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($isNameFocused)
                    .onSubmit { createGroup() }
                NameProblemLabel(problem: nameProblem)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(isIndependentContext ? "Workspace" : "Scope")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                if isIndependentContext {
                    Picker("Workspace", selection: $selectedWorkspaceID) {
                        Text(NamePolicy.soloName).tag(nil as UUID?)
                        ForEach(coordinator.workspaces) { workspace in
                            Text(workspace.name).tag(Optional(workspace.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                } else {
                    Picker("Scope", selection: $scope) {
                        Text("Inside \(session.workspace.name)").tag(GroupScopeChoice.inWorkspace)
                        Text("Solo Group").tag(GroupScopeChoice.independent)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Text(
                        scope == .inWorkspace
                            ? "Shows as \(session.workspace.name) >> \(name.isEmpty ? "Group" : name)"
                            : "Solo group — shows as \(name.isEmpty ? "Group" : name) only"
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Color")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    ForEach(WorkspaceColor.allCases) { option in
                        Button {
                            color = option
                        } label: {
                            Circle()
                                .fill(option.swiftUIColor)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(color == option ? 0.85 : 0), lineWidth: 2)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(option.displayName)
                    }
                }
            }

            if !session.tabs.isEmpty {
                Toggle("Include currently open tabs (\(session.tabs.count))", isOn: $includeOpenTabs)
                    .font(.callout)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create Group") {
                    createGroup()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || nameProblem != nil)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            color = session.workspace.color
            isNameFocused = true
        }
    }

    private func createGroup() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, nameProblem == nil else { return }
        guard !session.tabs.isEmpty else {
            dismiss()
            session.showStatus("Tabs require atleast 1 tab", duration: 3.0)
            return
        }
        let targetWorkspaceID = isIndependentContext
            ? coordinator.workspaces.first { $0.id == selectedWorkspaceID }?.id
            : (scope == .inWorkspace ? session.workspace.id : nil)
        let initialFiles = includeOpenTabs ? session.tabs.map(\.filePath) : []
        guard !initialFiles.isEmpty else {
            session.showStatus("Tabs require atleast 1 tab", duration: 3.0)
            return
        }
        let created = coordinator.createGroup(
            name: trimmed,
            workspaceID: targetWorkspaceID,
            color: color,
            filePaths: initialFiles
        )
        dismiss()
        session.switchToGroup(created)
    }
}

struct NameProblemLabel: View {
    let problem: NamePolicy.Problem?

    var body: some View {
        if let problem {
            Text(problem.message)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }
}

private struct PDFPageStyleLivePreview: View {
    let style: PDFBlankPageStyle

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(red: 0.99, green: 0.985, blue: 0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                )

            GeometryReader { geo in
                Canvas { ctx, size in
                    let lineColor = Color(red: 0.65, green: 0.74, blue: 0.85, opacity: 0.45)
                    switch style {
                    case .blank:
                        break
                    case .ruled:
                        var y: CGFloat = 14
                        while y < size.height - 8 {
                            var path = Path()
                            path.move(to: CGPoint(x: 10, y: y))
                            path.addLine(to: CGPoint(x: size.width - 10, y: y))
                            ctx.stroke(path, with: .color(lineColor), lineWidth: 0.75)
                            y += 12
                        }
                    case .grid:
                        var y: CGFloat = 10
                        while y < size.height - 6 {
                            var path = Path()
                            path.move(to: CGPoint(x: 8, y: y))
                            path.addLine(to: CGPoint(x: size.width - 8, y: y))
                            ctx.stroke(path, with: .color(lineColor), lineWidth: 0.6)
                            y += 12
                        }
                        var x: CGFloat = 10
                        while x < size.width - 6 {
                            var path = Path()
                            path.move(to: CGPoint(x: x, y: 6))
                            path.addLine(to: CGPoint(x: x, y: size.height - 6))
                            ctx.stroke(path, with: .color(lineColor), lineWidth: 0.6)
                            x += 12
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Text(style.displayName)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .glassEffect(.regular, in: Capsule())
        }
    }
}
