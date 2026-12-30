import AppKit
import PreviewAI
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI

struct PreferencesSettingsView: View {
    @Environment(AppCoordinator.self) private var coordinator

    @State private var showsTextBoxSettings = false

    var body: some View {
        TabView {
            WorkspacesSettingsTab()
                .tabItem {
                    Label("Workspaces", systemImage: "folder.badge.gearshape")
                }

            PanelsSettingsTab()
                .tabItem {
                    Label("Panels", systemImage: "sidebar.squares.left")
                }

            ViewsSettingsTab(onShowTextBoxSettings: { showsTextBoxSettings = true })
                .tabItem {
                    Label("Views", systemImage: "eye")
                }

            MarkdownSettingsTab()
                .tabItem {
                    Label("Markdown", systemImage: "doc.text")
                }

            SearchSettingsTab()
                .tabItem {
                    Label("Search", systemImage: "magnifyingglass")
                }

            AISettingsTab()
                .tabItem {
                    Label("AI", systemImage: "sparkles")
                }

            HomebrewUpdatesSettingsTab()
                .tabItem {
                    Label("Updates", systemImage: "arrow.down.circle")
                }

            AboutPreviewSectionView()
                .tabItem {
                    Label("About", systemImage: "info.circle")
                }
        }
        .frame(minWidth: 760, minHeight: 520)
        .sheet(isPresented: $showsTextBoxSettings) {
            VStack {
                TextBoxSettingsView()
                Button("Done") { showsTextBoxSettings = false }
                    .keyboardShortcut(.defaultAction)
                    .padding(.bottom, 12)
            }
            .frame(width: 520, height: 400)
        }
    }
}

private struct MarkdownSettingsTab: View {
    @AppStorage("markdown.family") private var family = "System"
    @AppStorage("markdown.size") private var size = 16.0
    @AppStorage("markdown.width") private var width = 700.0
    @AppStorage("markdown.strictBreaks") private var strict = false
    @AppStorage("markdown.spelling") private var spelling = false
    @AppStorage(MarkdownLineNumbers.key) private var lineNumbers = MarkdownLineNumbers.off
    @AppStorage("markdown.vim") private var vim = false
    @AppStorage("markdown.title") private var title = true
    @AppStorage("markdown.breadcrumb") private var breadcrumb = true
    @AppStorage("markdown.status") private var status = true
    @Environment(AppCoordinator.self) private var coordinator

    private func setting(_ path: WritableKeyPath<AppSettings, String>) -> Binding<String> {
        Binding(
            get: { coordinator.appSettings[keyPath: path] },
            set: { value in coordinator.updateAppSettings { $0[keyPath: path] = value } }
        )
    }

    var body: some View {
        Form {
            Section("Editor") {
                Picker("Body font", selection: $family) {
                    ForEach(["System", "New York", "Monospace"], id: \.self) { Text($0) }
                }
                Slider(value: $size, in: 12...24, step: 1) { Text("Size (\(Int(size)) pt)") }
                Slider(value: $width, in: 480...1100, step: 10) { Text("Readable width (\(Int(width)) pt)") }
                Toggle("Strict line breaks", isOn: $strict)
                Toggle("Check spelling while typing", isOn: $spelling)
                Picker("Line numbers", selection: $lineNumbers) {
                    ForEach(MarkdownLineNumbers.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .help("Hybrid shows the current line's number and counts the other lines from it.")
                Toggle("Vim motions", isOn: $vim)
                    .help("For notes, text, RTF and JSON files. The same keys scroll PDFs, books and images, and move between panes. ⌘K lists every key.")
                Toggle("Show inline title", isOn: $title)
                Toggle("Show breadcrumb", isOn: $breadcrumb)
                Toggle("Show status bar", isOn: $status)
            }
            Section("Pasted Images") {
                Picker(
                    "Image paste folder",
                    selection: Binding(
                        get: { coordinator.appSettings.imagePasteFolderMode },
                        set: { mode in
                            coordinator.updateAppSettings { $0.imagePasteFolderMode = mode }
                        }
                    )
                ) {
                    ForEach(AttachmentFolderMode.imagePasteCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }

            Section("Workspace Attachments") {
                Picker(
                    "Attachment folder",
                    selection: Binding(
                        get: { coordinator.appSettings.attachmentFolderMode },
                        set: { mode in
                            coordinator.updateAppSettings { $0.attachmentFolderMode = mode }
                        }
                    )
                ) {
                    ForEach([AttachmentFolderMode.rootAttachments, .customFolder, .sameAsNote]) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                if coordinator.appSettings.attachmentFolderMode == .customFolder {
                    TextField(
                        "Folder name",
                        text: Binding(
                            get: { coordinator.appSettings.customAttachmentFolderName },
                            set: { value in
                                coordinator.updateAppSettings { $0.customAttachmentFolderName = value }
                            }
                        )
                    )
                }

                Picker(
                    "Link format",
                    selection: Binding(
                        get: { coordinator.appSettings.markdownLinkFormat },
                        set: { format in
                            coordinator.updateAppSettings { $0.markdownLinkFormat = format }
                        }
                    )
                ) {
                    ForEach(MarkdownAttachmentLinkFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
            }

            Section("Daily Notes & Templates") {
                TextField("Daily note name", text: setting(\.dailyNoteFormat), prompt: Text(AppSettings.standardDailyNoteFormat))
                    .help("YYYY, MM and DD stand for the date. A slash makes a folder, as in YYYY/MM/YYYY-MM-DD.")
                TextField("Daily notes folder", text: setting(\.dailyNoteFolder), prompt: Text("Workspace folder"))
                TextField("Templates folder", text: setting(\.templatesFolder), prompt: Text("Templates"))
                TextField("Daily note template", text: setting(\.dailyNoteTemplate), prompt: Text("None"))
                    .help("The name of a note in the templates folder. {{title}}, {{date}} and {{time}} are filled in.")
            }

            Section("Recordings") {
                TranscriptLanguagePicker(coordinator: coordinator)
                    .help("The language spoken in your recordings. Transcripts are made on this Mac.")
            }

            Section("Rendering & Privacy") {
                Picker(
                    "Content width",
                    selection: Binding(
                        get: { coordinator.appSettings.defaultMarkdownContentWidth },
                        set: { width in
                            coordinator.updateAppSettings { $0.defaultMarkdownContentWidth = width }
                        }
                    )
                ) {
                    ForEach(MarkdownContentWidth.allCases) { width in
                        Text(width.displayName).tag(width)
                    }
                }
                Toggle(
                    "Render HTML in Markdown",
                    isOn: Binding(
                        get: { coordinator.appSettings.renderHTMLInMarkdown },
                        set: { enabled in
                            coordinator.updateAppSettings { $0.renderHTMLInMarkdown = enabled }
                        }
                    )
                )
                Toggle(
                    "Live preview in edit mode",
                    isOn: Binding(
                        get: { coordinator.appSettings.livePreviewImagesInEditMode },
                        set: { enabled in
                            coordinator.updateAppSettings { $0.livePreviewImagesInEditMode = enabled }
                        }
                    )
                )
                Toggle(
                    "Load remote content (images & media)",
                    isOn: Binding(
                        get: { coordinator.appSettings.loadRemoteMarkdownImages },
                        set: { enabled in
                            coordinator.updateAppSettings { $0.loadRemoteMarkdownImages = enabled }
                        }
                    )
                )
                Text("Remote images and media are disabled by default to prevent tracking pixels in notes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

private struct SearchSettingsTab: View {
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        Form {
            Section("Search") {
                ForEach(DocumentKind.searchableKinds, id: \.self) { kind in
                    Toggle(
                        isOn: Binding(
                            get: { coordinator.appSettings.searchKinds.contains(kind) },
                            set: { enabled in
                                coordinator.updateAppSettings { settings in
                                    if enabled { settings.searchKinds.insert(kind) }
                                    else { settings.searchKinds.remove(kind) }
                                }
                            }
                        )
                    ) {
                        HStack(spacing: 10) {
                            Image(systemName: kind.systemImage)
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kind.searchLabel)
                                Text(extensionSummary(for: kind))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if coordinator.appSettings.searchKinds.isEmpty {
                    Label("No formats selected — Quick Open will return empty results.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("Choose which file formats show up in workspace, group, and Solo Mac-wide search (⌘T).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if coordinator.appSettings.searchKinds != DocumentKind.defaultSearchKinds {
                    Button("Reset to Defaults (PDF, Markdown, EPUB)") {
                        coordinator.updateAppSettings { settings in
                            settings.searchKinds = DocumentKind.defaultSearchKinds
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func extensionSummary(for kind: DocumentKind) -> String {
        let exts = kind.filenameExtensions.prefix(4).map { ".\($0)" }
        if kind.filenameExtensions.count > 4 {
            return exts.joined(separator: ", ") + ", …"
        }
        return exts.joined(separator: ", ")
    }
}

private struct WorkspacesSettingsTab: View {
    @Environment(AppCoordinator.self) private var coordinator

    @State private var selectedWorkspaceID: UUID?
    @State private var draftName: String = ""
    @State private var isNewWorkspaceSheetPresented = false

    private var selectedWorkspace: Workspace? {
        if let id = selectedWorkspaceID,
           let match = coordinator.workspaces.first(where: { $0.id == id }) {
            return match
        }
        return coordinator.workspaces.first
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                List(selection: Binding(
                    get: { selectedWorkspace?.id },
                    set: { selectedWorkspaceID = $0 }
                )) {
                    ForEach(coordinator.workspaces) { ws in
                        HStack(spacing: 8) {
                            Text(ws.number.map(String.init) ?? "–")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 16, height: 16)
                                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                            Circle()
                                .fill(ws.color.swiftUIColor)
                                .frame(width: 8, height: 8)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(ws.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Text(ws.rootURL?.lastPathComponent ?? "No folder")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .tag(ws.id)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)

                Divider().opacity(0.45)

                HStack(spacing: 6) {
                    Button {
                        isNewWorkspaceSheetPresented = true
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 20, height: 18)
                    }
                    .buttonStyle(.borderless)
                    .help("New Workspace")

                    if let ws = selectedWorkspace {
                        Button {
                            coordinator.moveWorkspace(id: ws.id, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                                .frame(width: 20, height: 18)
                        }
                        .buttonStyle(.borderless)
                        .disabled(coordinator.workspaces.first?.id == ws.id)
                        .help("Move Up")

                        Button {
                            coordinator.moveWorkspace(id: ws.id, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                                .frame(width: 20, height: 18)
                        }
                        .buttonStyle(.borderless)
                        .disabled(coordinator.workspaces.last?.id == ws.id)
                        .help("Move Down")
                    }

                    Spacer()

                    if let ws = selectedWorkspace {
                        Button {
                            if coordinator.confirmAndDeleteWorkspace(ws) {
                                selectedWorkspaceID = coordinator.workspaces.first?.id
                            }
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.red)
                                .frame(width: 20, height: 18)
                        }
                        .buttonStyle(.borderless)
                        .help("Delete Workspace")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .padding(6)
            .frame(width: 200)
            .overlay {
                RoundedRectangle(cornerRadius: AppGlassLayout.islandCornerRadius, style: .continuous)
                    .strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: AppGlassLayout.islandCornerRadius, style: .continuous))
            .glassEffect(
                .regular,
                in: RoundedRectangle(cornerRadius: AppGlassLayout.islandCornerRadius, style: .continuous)
            )
            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)

            Divider().opacity(0.45)

            if let ws = selectedWorkspace {
                workspaceEditor(for: ws)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ContentUnavailableView(
                    "No Workspaces",
                    systemImage: "folder",
                    description: Text("Click + below to create a workspace.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .onAppear {
            selectedWorkspaceID = coordinator.appSettings.lastActiveWorkspaceID ?? coordinator.workspaces.first?.id
            draftName = selectedWorkspace?.name ?? ""
        }
        .onChange(of: selectedWorkspace?.id) { _, _ in
            draftName = selectedWorkspace?.name ?? ""
        }
        .sheet(isPresented: $isNewWorkspaceSheetPresented) {
            NewWorkspaceSheet { created in
                selectedWorkspaceID = created.id
                draftName = created.name
            }
        }
    }

    private func workspaceEditor(for ws: Workspace) -> some View {
        let groupCount = coordinator.groups(in: ws.id).count
        return Form {
            Section("Identity") {
                let nameProblem = coordinator.nameProblem(draftName, excluding: ws.id)
                let isUnchanged = draftName.trimmingCharacters(in: .whitespacesAndNewlines) == ws.name
                HStack {
                    TextField("Name", text: $draftName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { saveName(for: ws) }
                    Button("Save") {
                        saveName(for: ws)
                    }
                    .disabled(
                        draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || isUnchanged || nameProblem != nil
                    )
                }
                NameProblemLabel(problem: isUnchanged ? nil : nameProblem)

                LabeledContent("Color") {
                    WorkspaceColorDots(selected: ws.color, size: 16, spacing: 8, ringOpacity: 0.9) { color in
                        var updated = ws
                        updated.color = color
                        coordinator.updateWorkspace(updated)
                    }
                }

                Toggle("Show in Dock's Right Click for Quick Access", isOn: Binding(
                    get: { coordinator.appSettings.dockWorkspaceIDs.contains(ws.id) },
                    set: { coordinator.setShowsInDock($0, workspaceID: ws.id) }
                ))
            }

            Section("Folder & Contents") {
                LabeledContent("Linked Folder") {
                    Text(ws.rootPath ?? "None")
                        .font(.caption)
                        .foregroundStyle(ws.rootPath == nil ? .tertiary : .secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }

                HStack(spacing: 8) {
                    Button(ws.rootPath == nil ? "Link Folder…" : "Change Folder…") {
                        chooseFolder(for: ws)
                    }
                    if let url = ws.rootURL {
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        Button("Unlink") {
                            var updated = ws
                            updated.rootPath = nil
                            coordinator.updateWorkspace(updated)
                        }
                    }
                }

                LabeledContent("Groups") {
                    Text("\(groupCount) workspace \(groupCount == 1 ? "group" : "groups")")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                HStack {
                    Button("Open Workspace") {
                        coordinator.openWorkspaceByID(ws.id, newWindow: false)
                    }
                    Button("Open in New Window") {
                        coordinator.openWorkspaceByID(ws.id, newWindow: true)
                    }
                    Spacer()
                    Button("Delete Workspace…", role: .destructive) {
                        if coordinator.confirmAndDeleteWorkspace(ws) {
                            selectedWorkspaceID = coordinator.workspaces.first?.id
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func saveName(for ws: Workspace) {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ws.name,
              coordinator.nameProblem(trimmed, excluding: ws.id) == nil else { return }
        var updated = ws
        updated.name = trimmed
        coordinator.updateWorkspace(updated)
    }

    private func chooseFolder(for ws: Workspace) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Link Folder"
        if panel.runModal() == .OK, let url = panel.url {
            var updated = ws
            updated.rootPath = url.standardizedFileURL.path
            coordinator.updateWorkspace(updated)
        }
    }
}

private struct PanelsSettingsTab: View {
    @Environment(AppCoordinator.self) private var coordinator

    private var settingsBinding: AppSettings {
        coordinator.appSettings
    }

    var body: some View {
        Form {
            Section("Default Pane Visibility") {
                Toggle("Show Left Pane by Default", isOn: coordinator.settingBinding(\.defaultShowLeftSidebar))
                Toggle("Show Right Tools Inspector by Default", isOn: coordinator.settingBinding(\.defaultShowRightInspector))
            }

            Section("Left Pane") {
                ForEach(SidebarSpace.allCases) { space in
                    Toggle(isOn: sidebarVisibility(space)) {
                        Label(space.title, systemImage: space.symbolName)
                    }
                }
            }

            if !settingsBinding.visibleSidebarSpaces.isEmpty {
                Section("Default Left Pane Space") {
                    sidebarSpacePicker("Workspaces", keyPath: \.defaultWorkspaceSidebarSpace)
                    sidebarSpacePicker("Solo Windows", keyPath: \.defaultIndependentSidebarSpace)
                }
            }

            SidebarContentFilterSettings()

            ApplyDefaultsSection { coordinator.applyPanelDefaultsToOpenWindows() }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func sidebarVisibility(_ space: SidebarSpace) -> Binding<Bool> {
        Binding(
            get: { !settingsBinding.hiddenSidebarSpaces.contains(space) },
            set: { visible in
                coordinator.updateAppSettings { settings in
                    if visible {
                        settings.hiddenSidebarSpaces.remove(space)
                    } else {
                        settings.hiddenSidebarSpaces.insert(space)
                    }
                }
            }
        )
    }

    private func sidebarSpacePicker(_ title: String, keyPath: WritableKeyPath<AppSettings, SidebarSpace>) -> some View {
        Picker(title, selection: Binding(
            get: {
                let preferred = settingsBinding[keyPath: keyPath]
                return settingsBinding.visibleSidebarSpace(preferred: preferred) ?? preferred
            },
            set: { space in coordinator.updateAppSettings { $0[keyPath: keyPath] = space } }
        )) {
            ForEach(settingsBinding.visibleSidebarSpaces) { space in
                Label(space.title, systemImage: space.symbolName).tag(space)
            }
        }
    }
}

private struct ViewsSettingsTab: View {
    @AppStorage(PDFPageAppearance.defaultsKey) private var pdfAppearance = DocumentAppearance.alwaysLight
    @AppStorage(DocumentAppearance.markdownKey) private var markdownAppearance = DocumentAppearance.followSystem
    @AppStorage(DocumentAppearance.textKey) private var textAppearance = DocumentAppearance.followSystem
    @AppStorage(DocumentAppearance.imageKey) private var imageAppearance = DocumentAppearance.followSystem
    let onShowTextBoxSettings: () -> Void
    @Environment(AppCoordinator.self) private var coordinator

    private func appearancePicker(_ title: String, selection: Binding<DocumentAppearance>) -> some View {
        Picker(title, selection: selection) {
            ForEach(DocumentAppearance.allCases) { appearance in Text(appearance.title).tag(appearance) }
        }
        .pickerStyle(.segmented)
    }

    var body: some View {
        Form {
            Section("Default Document Views") {
                Picker("Markdown View Mode", selection: coordinator.settingBinding(\.defaultMarkdownViewMode)) {
                    ForEach(MarkdownViewMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Picker("PDF Page Layout", selection: coordinator.settingBinding(\.defaultPDFDisplayMode)) {
                    ForEach(DefaultPDFDisplayMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Toggle("Show PDF Page Thumbnails Rail by Default", isOn: coordinator.settingBinding(\.defaultShowPDFThumbnails))
            }

            Section("Appearance") {
                appearancePicker("PDF pages", selection: $pdfAppearance)
                appearancePicker("Markdown", selection: $markdownAppearance)
                appearancePicker("Text, RTF and JSON", selection: $textAppearance)
                appearancePicker("Images", selection: $imageAppearance)
                appearancePicker("EPUB books", selection: Binding(
                    get: { coordinator.epubDefaultAppearance },
                    set: { coordinator.epubDefaultAppearance = $0 }
                ))
                Text("A PDF tab or book whose look you changed keeps it. For images this is the space around the picture.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Default PDF Open Zoom") {
                Picker("Portrait", selection: coordinator.settingBinding(\.portraitPDFOpenZoom)) {
                    ForEach(PDFOpenZoom.allCases) { zoom in Text(zoom.title).tag(zoom) }
                }
                Picker("Landscape", selection: coordinator.settingBinding(\.landscapePDFOpenZoom)) {
                    ForEach(PDFOpenZoom.allCases) { zoom in Text(zoom.title).tag(zoom) }
                }
                Text("Original Size estimates the page’s physical size on this display.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Annotations") {
                Button("Text Box Defaults…", action: onShowTextBoxSettings)
            }

            ApplyDefaultsSection { coordinator.applyViewDefaultsToOpenWindows() }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

private struct AISettingsTab: View {
    @Environment(AppCoordinator.self) private var coordinator
    @State private var clearedTranslations = false

    var body: some View {
        Form {
            Section("AI Features") {
                Toggle("Enable AI Features", isOn: Binding(
                    get: { coordinator.appSettings.isAIEnabled },
                    set: { coordinator.setAskEnabled($0) }
                ))
                if coordinator.appSettings.isAIEnabled {
                    Picker("Ask opens", selection: Binding(
                        get: { coordinator.askProvider ?? .chatGPT },
                        set: { coordinator.chooseAskProvider($0) }
                    )) {
                        ForEach(AskProvider.allCases) { provider in Text(provider.displayName).tag(provider) }
                    }
                }
                LabeledContent("Saved translations") {
                    Button("Clear") {
                        coordinator.clearSavedTranslations()
                        clearedTranslations = true
                    }
                    .disabled(clearedTranslations)
                }
                Text("Documents are translated on your Mac. Text that was translated once is kept in the app's database, so it opens faster next time.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Ask copies your document, or the chapter if it is long, together with the text you selected, and opens the site in your browser. Nothing is sent until you paste it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

private struct ApplyDefaultsSection: View {
    let apply: () -> Void
    @State private var appliedBanner = false

    var body: some View {
        Section {
            HStack {
                Button("Apply Defaults to Open Windows") {
                    apply()
                    appliedBanner = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        appliedBanner = false
                    }
                }
                if appliedBanner {
                    Text("Applied")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
        }
    }
}

private extension AppCoordinator {
    func settingBinding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.appSettings[keyPath: keyPath] },
            set: { newValue in
                self.updateAppSettings { $0[keyPath: keyPath] = newValue }
            }
        )
    }
}

private struct HomebrewUpdatesSettingsTab: View {
    @AppStorage(HomebrewUpdateService.automaticUpdatesEnabledKey) private var automaticUpdatesEnabled = true
    @AppStorage(HomebrewUpdateService.pendingUpdateKey) private var hasPendingUpdate = false

    var body: some View {
        Form {
            Section("Automatic Updates") {
                Toggle("Automatically check for and install updates via Homebrew", isOn: $automaticUpdatesEnabled)
                    .onChange(of: automaticUpdatesEnabled) { _, enabled in
                        if enabled {
                            HomebrewUpdateService.checkForUpdates(force: true)
                        }
                    }
                Text("Checks at launch. Available updates install when you quit and are ready for the next launch. This applies to Homebrew cask installs only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if automaticUpdatesEnabled && hasPendingUpdate {
                    Label("Update found; it will install when you quit.", systemImage: "arrow.down.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

struct AboutPreviewSectionView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.3.0"
    }

    private var buildNumber: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    private var resolvedAppIcon: NSImage? {
        let iconName = (colorScheme == .dark) ? "AppIcon-dark" : "AppIcon-light"
        if let url = Bundle.main.url(forResource: iconName, withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApp.applicationIconImage
    }

    private func linked(_ title: String, _ address: String) -> AttributedString {
        var text = AttributedString(title)
        text.link = URL(string: address)
        return text
    }

    /// One credit line. The list is written out here, not fetched, so About works offline.
    private func contributor(_ name: String, _ profile: String, _ work: AttributedString) -> some View {
        Text(AttributedString("\u{2022}  ") + linked(name, profile) + AttributedString(": ") + work)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 4)

            if let icon = resolvedAppIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 92, height: 92)
                    .shadow(color: .black.opacity(0.32), radius: 14, y: 6)
            }

            VStack(spacing: 4) {
                Text("Preview++")
                    .font(.system(size: 22, weight: .bold, design: .rounded))

                Text("v\(appVersion) (Build \(buildNumber))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }

            VStack(spacing: 3) {
                Text("Built by Vaasu Changotra")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("and Contributors:")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                contributor("Eugene Moy", "https://github.com/wushugene",
                            AttributedString("translation, pods, and intense bug hunting"))
                contributor("Akram", "https://github.com/M-Akram-H",
                            AttributedString("maintaining the ")
                                + linked("Windows and Linux version", "https://github.com/M-Akram-H/PreviewPlusPlus-Rust"))
            }

            VStack(spacing: 4) {
                if let websiteURL = URL(string: "https://cptchangotra.github.io") {
                    Link("cptchangotra.github.io", destination: websiteURL)
                        .font(.caption)
                }

                if let repoURL = URL(string: "https://github.com/CptChangotra/PreviewPlusPlus") {
                    Link("github.com/CptChangotra/PreviewPlusPlus", destination: repoURL)
                        .font(.caption)
                }
            }

            Spacer(minLength: 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
