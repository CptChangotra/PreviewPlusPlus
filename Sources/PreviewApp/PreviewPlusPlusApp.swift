import AppKit
import PDFKit
import PreviewCore
import SwiftUI

@MainActor
final class PreviewAppDelegate: NSObject, NSApplicationDelegate {
    private nonisolated(unsafe) var themeObserver: NSObjectProtocol?
    private static var pendingServiceURLs: [URL] = []
    private static var onOpenServiceURLs: (([URL]) -> Void)?

    static func registerServiceHandler(_ handler: @escaping ([URL]) -> Void) {
        onOpenServiceURLs = handler
        let queued = pendingServiceURLs
        pendingServiceURLs.removeAll()
        if !queued.isEmpty {
            handler(queued)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        Self.syncApplicationIconWithSystemAppearance()
        themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                Self.syncApplicationIconWithSystemAppearance()
            }
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
    }

    deinit {
        if let themeObserver {
            DistributedNotificationCenter.default().removeObserver(themeObserver)
        }
    }

    @MainActor
    private static func syncApplicationIconWithSystemAppearance() {
        let style = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String
        let isSystemDark = (style?.caseInsensitiveCompare("dark") == .orderedSame)
        let iconName = isSystemDark ? "AppIcon-dark" : "AppIcon-light"
        if let iconURL = Bundle.main.url(forResource: iconName, withExtension: "icns"),
           let image = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = image
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// macOS Services handler invoked when the user right-clicks PDF / .md files in Finder -> Services -> Open in Preview++.
    @objc func openFilesService(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error errorString: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = Self.extractSupportedServiceURLs(from: pasteboard)
        guard !urls.isEmpty else {
            errorString.pointee = "No supported PDF or Markdown files were provided."
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        if let handler = Self.onOpenServiceURLs {
            handler(urls)
        } else {
            Self.pendingServiceURLs.append(contentsOf: urls)
        }
    }

    private static func extractSupportedServiceURLs(from pasteboard: NSPasteboard) -> [URL] {
        var collected: [URL] = []
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] {
            collected.append(contentsOf: urls)
        }
        let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        if let paths = pasteboard.propertyList(forType: filenamesType) as? [String] {
            for path in paths {
                collected.append(URL(fileURLWithPath: path))
            }
        }
        var seen = Set<String>()
        return collected.compactMap { url in
            let std = url.standardizedFileURL
            let kind = DocumentKind.detect(for: std)
            guard kind == .pdf || kind == .markdown else { return nil }
            guard seen.insert(std.path).inserted else { return nil }
            return std
        }
    }
}

@main
struct PreviewPlusPlusApp: App {
    @NSApplicationDelegateAdaptor(PreviewAppDelegate.self) private var appDelegate
    @State private var coordinator = AppCoordinator()

    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup(for: UUID.self) { $workspaceID in
            let session = coordinator.session(for: workspaceID)
            WorkspaceWindowView(session: session)
                .environment(coordinator)
                .preferredColorScheme(.dark)
                .frame(minWidth: 860, minHeight: 560)
                .onAppear {
                    coordinator.markSessionFocused(session)
                    PreviewAppDelegate.registerServiceHandler { urls in
                        for url in urls {
                            coordinator.openFileFromFinder(url)
                        }
                    }
                    coordinator.registerWindowOpener { id in
                        openWindow(value: id)
                    }
                    coordinator.processPendingCLICommands()
                }
                .onOpenURL { url in
                    coordinator.openFileFromFinder(url)
                }
        } defaultValue: {
            coordinator.startupDefaultWindowID()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            PreviewCommands(coordinator: coordinator)
        }
    }
}

struct PreviewCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let coordinator: AppCoordinator
    @FocusedValue(\.activeWorkspaceSession) private var focusedSession

    private var activeSession: WorkspaceSessionController? {
        focusedSession ?? coordinator.activeSession
    }

    private var activeKind: DocumentKind? {
        activeSession?.activeTab?.kind
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Window") {
                let id = coordinator.createEmptyWindowID()
                openWindow(value: id)
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("New Independent Window") {
                let id = coordinator.createTemporaryWindowID()
                openWindow(value: id)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("New Document (.md or .pdf)…") {
                activeSession?.presentNewDocumentPopup()
            }
            .keyboardShortcut("n", modifiers: [.command, .option])

            Button("Open File…") {
                activeSession?.openFilePanel()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Open Workspace Folder…") {
                activeSession?.openFolderPanel()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Divider()

            Button("Quick Open in Workspace…") {
                activeSession?.isQuickOpenPresented.toggle()
            }
            .keyboardShortcut("t", modifiers: .command)

            if activeSession?.activeGroup == nil {
                Button("New Group…") {
                    activeSession?.isNewGroupSheetPresented = true
                }
                .keyboardShortcut("g", modifiers: [.command, .control])
            } else {
                Button("Exit Group") {
                    activeSession?.exitGroup()
                }
            }
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                activeSession?.saveActiveDocument()
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(activeSession?.activeTab == nil)

            Button("Save As…") {
                activeSession?.saveActiveDocumentAs()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(activeSession?.activeTab == nil)

            Button("Export as PDF…") {
                activeSession?.exportActiveDocumentAsPDF()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf && activeKind != .markdown)

            Divider()

            Button("Close Tab") {
                if let tabID = activeSession?.activeTab?.id {
                    activeSession?.requestCloseTab(tabID)
                }
            }
            .keyboardShortcut("w", modifiers: .command)
            .disabled(activeSession?.activeTab == nil)
        }

        CommandGroup(replacing: .printItem) {
            Button("Print…") {
                activeSession?.printActiveDocument()
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(activeSession?.activeTab == nil)
        }

        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                activeSession?.undoActiveDocument()
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!(activeSession?.canUndoActiveDocument ?? false))

            Button("Redo") {
                activeSession?.redoActiveDocument()
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!(activeSession?.canRedoActiveDocument ?? false))
        }

        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find…") {
                activeSession?.openFind()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .markdown)

            Button("Find Next") {
                activeSession?.findNext()
            }
            .keyboardShortcut("g", modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .markdown)

            Button("Find Previous") {
                activeSession?.findPrevious()
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf && activeKind != .markdown)
        }

        CommandGroup(after: .sidebar) {
            Button("Toggle Folder Pane") {
                activeSession?.toggleLeftSidebar()
            }
            .keyboardShortcut("b", modifiers: .command)

            Button("Toggle Tools Inspector") {
                activeSession?.toggleRightInspector()
            }
            .keyboardShortcut("b", modifiers: [.command, .option])

            Button("Toggle PDF Thumbnails") {
                activeSession?.isPDFThumbnailsVisible.toggle()
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Divider()

            Button("Sidebar: Files") {
                activeSession?.selectSidebarSpace(.directory)
            }
            .keyboardShortcut("1", modifiers: .option)

            Button("Sidebar: Pages Grid") {
                activeSession?.selectSidebarSpace(.pdfPages)
            }
            .keyboardShortcut("2", modifiers: .option)

            Button("Sidebar: Highlights & Notes") {
                activeSession?.selectSidebarSpace(.notes)
            }
            .keyboardShortcut("3", modifiers: .option)

            Button("Sidebar: Table of Sections") {
                activeSession?.selectSidebarSpace(.outline)
            }
            .keyboardShortcut("4", modifiers: .option)

            Divider()

            Button("Split Pane") {
                activeSession?.splitFocusedPane()
            }
            .keyboardShortcut("\\", modifiers: .command)
            .disabled(activeSession?.tabs.isEmpty ?? true)

            Button("Close Split Pane") {
                if let focused = activeSession?.uiState.focusedPaneID {
                    activeSession?.closeSplitPane(focused)
                }
            }
            .keyboardShortcut("\\", modifiers: [.command, .shift])
            .disabled((activeSession?.panes.count ?? 0) <= 1)
        }

        CommandMenu("PDF Tools") {
            Button("Highlight (Apply / Arm Selection)") {
                activeSession?.triggerPDFMarkup(.highlight)
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf)

            Button("Underline (Apply / Arm Selection)") {
                activeSession?.triggerPDFMarkup(.underline)
            }
            .keyboardShortcut("u", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf)

            Button("Strikethrough (Apply / Arm Selection)") {
                activeSession?.triggerPDFMarkup(.strikeOut)
            }
            .keyboardShortcut("x", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf)

            Divider()

            Button("Sticky Note") {
                activeSession?.togglePDFInteractionMode(.stickyNote)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf)

            Button("Text Box") {
                activeSession?.togglePDFInteractionMode(.freeText)
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf)

            Button("Freehand Draw (Ink)") {
                activeSession?.togglePDFInteractionMode(.ink)
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf)

            Button("Sign PDF") {
                activeSession?.toggleSignatureTool()
            }
            .keyboardShortcut("g", modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Divider()

            Button("Insert Image…") {
                activeSession?.pickAndEmbedImageOnCurrentPage()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf)

            Button("Add Blank Page") {
                activeSession?.addStyledPage(.blank)
            }
            .keyboardShortcut("1", modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Button("Add Ruled Page") {
                activeSession?.addStyledPage(.ruled)
            }
            .keyboardShortcut("2", modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Button("Add Grid Page") {
                activeSession?.addStyledPage(.grid)
            }
            .keyboardShortcut("3", modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Button("Slide In Pages from PDF…") {
                activeSession?.isSlideInSheetPresented = true
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Button("Merge PDF at End…") {
                activeSession?.mergePDFPanel()
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Divider()

            Button("Delete Current Page") {
                activeSession?.deleteCurrentPDFPage()
            }
            .keyboardShortcut(.delete, modifiers: [.command, .option])
            .disabled(activeKind != .pdf)
        }

        CommandMenu("Markdown") {
            Button("Cycle View Mode (Edit / Split / Preview)") {
                activeSession?.cycleMarkdownViewMode()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(activeKind != .markdown)

            Button("Auto-Format Document") {
                activeSession?.autoFormatActiveMarkdown()
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(activeKind != .markdown)

            Divider()

            Button("Bold (Apply / Arm Selection)") {
                activeSession?.triggerMarkdownFormat(.bold)
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
            .disabled(activeKind != .markdown)

            Button("Italic (Apply / Arm Selection)") {
                activeSession?.triggerMarkdownFormat(.italic)
            }
            .keyboardShortcut("i", modifiers: .command)
            .disabled(activeKind != .markdown)

            Button("Inline Code (Apply / Arm Selection)") {
                activeSession?.triggerMarkdownFormat(.inlineCode)
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(activeKind != .markdown)

            Divider()

            Button("Heading (## )") {
                activeSession?.markdownController.insertPrefixAtCurrentLine("## ")
            }
            .keyboardShortcut("h", modifiers: [.command, .option])
            .disabled(activeKind != .markdown)

            Button("Checklist (- [ ] )") {
                activeSession?.markdownController.insertPrefixAtCurrentLine("- [ ] ")
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(activeKind != .markdown)

            Button("Insert Table") {
                activeSession?.markdownController.insertSnippet("\n| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n")
            }
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .disabled(activeKind != .markdown)
        }

        CommandMenu("View & Go") {
            Button("Zoom In") {
                activeSession?.zoomActiveDocument(by: 0.25)
            }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .image)

            Button("Zoom Out") {
                activeSession?.zoomActiveDocument(by: -0.25)
            }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .image)

            Button("Actual Size (100%)") {
                activeSession?.zoomActiveDocument(by: nil, reset: true)
            }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .image)

            Button("Zoom to Fit") {
                activeSession?.zoomActiveDocument(by: nil, fit: true)
            }
            .keyboardShortcut("0", modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .image)

            Divider()

            Button("Previous View Mode") {
                activeSession?.cyclePDFDisplayMode(by: -1)
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Button("Next View Mode") {
                activeSession?.cyclePDFDisplayMode(by: 1)
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Button("Single Page") {
                activeSession?.pdfDisplayMode = .singlePage
            }
            .disabled(activeKind != .pdf)

            Button("Continuous Scroll") {
                activeSession?.pdfDisplayMode = .singlePageContinuous
            }
            .disabled(activeKind != .pdf)

            Button("Two Pages") {
                activeSession?.pdfDisplayMode = .twoUp
            }
            .disabled(activeKind != .pdf)

            Button("Two Pages Continuous") {
                activeSession?.pdfDisplayMode = .twoUpContinuous
            }
            .disabled(activeKind != .pdf)

            Divider()

            ForEach(0..<9, id: \.self) { index in
                Button("Tab \(index + 1)") {
                    activeSession?.selectTab(at: index)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                .disabled((activeSession?.tabs.count ?? 0) <= index)
            }

            Divider()

            Button("Previous Page") {
                activeSession?.stepPDFPage(by: -1)
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(activeKind != .pdf)

            Button("Next Page") {
                activeSession?.stepPDFPage(by: 1)
            }
            .keyboardShortcut(.downArrow, modifiers: .command)
            .disabled(activeKind != .pdf)

            Divider()

            Button("Rotate Left") {
                activeSession?.rotateActiveDocument(by: -90)
            }
            .keyboardShortcut("l", modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .image)

            Button("Rotate Right") {
                activeSession?.rotateActiveDocument(by: 90)
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .image)

            Divider()

            Button("Tag: Todo") {
                activeSession?.setTagForActiveDocument(.todo)
            }
            .keyboardShortcut("1", modifiers: .control)
            .disabled(activeSession?.activeTab == nil)

            Button("Tag: Doing") {
                activeSession?.setTagForActiveDocument(.doing)
            }
            .keyboardShortcut("2", modifiers: .control)
            .disabled(activeSession?.activeTab == nil)

            Button("Tag: Done") {
                activeSession?.setTagForActiveDocument(.done)
            }
            .keyboardShortcut("3", modifiers: .control)
            .disabled(activeSession?.activeTab == nil)

            Divider()

            Button("Disarm Active Tool") {
                activeSession?.disarmAllTools()
            }

            Button(coordinator.appSettings.isAIEnabled ? "Disable All AI Features" : "Enable AI Features") {
                coordinator.toggleAIEnabled()
            }
        }
    }
}
