import AppKit
import PDFKit
import PreviewCore
import PreviewPDF
import SwiftUI

@MainActor
final class PreviewAppDelegate: NSObject, NSApplicationDelegate {
    private nonisolated(unsafe) var themeObserver: NSObjectProtocol?
    private nonisolated(unsafe) var appearanceObservation: NSKeyValueObservation?
    private static weak var coordinator: AppCoordinator?
    private static var pendingServiceURLs: [URL] = []
    private static var pendingFinderOpenURLs: [URL] = []
    private static var pendingDeepLinkURLs: [URL] = []
    private static var didHandleExternalOpen = false
    private static var suppressUntitledUntil: Date?

    static func markExternalOpenHandled() {
        didHandleExternalOpen = true
        suppressUntitledUntil = Date().addingTimeInterval(1.5)
    }

    static func attachCoordinator(_ coordinator: AppCoordinator) {
        self.coordinator = coordinator
        coordinator.onCLICommandHandled = {
            Self.markExternalOpenHandled()
        }
        let queuedFiles = pendingFinderOpenURLs
        pendingFinderOpenURLs.removeAll()
        if !queuedFiles.isEmpty {
            didHandleExternalOpen = true
            coordinator.openFilesFromFinder(queuedFiles)
        }
        let queuedLinks = pendingDeepLinkURLs
        pendingDeepLinkURLs.removeAll()
        if !queuedLinks.isEmpty {
            didHandleExternalOpen = true
            for url in queuedLinks {
                coordinator.handleDeepLinkURL(url)
            }
        }
        let queuedServices = pendingServiceURLs
        pendingServiceURLs.removeAll()
        if !queuedServices.isEmpty {
            didHandleExternalOpen = true
            coordinator.openFilesFromFinder(queuedServices)
        }
    }

    static func consumePendingFinderOpenURLs() -> [URL] {
        let queued = pendingFinderOpenURLs
        pendingFinderOpenURLs.removeAll()
        return queued
    }

    static func consumePendingDeepLinkURLs() -> [URL] {
        let queued = pendingDeepLinkURLs
        pendingDeepLinkURLs.removeAll()
        return queued
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        Self.syncApplicationIconWithSystemAppearance()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { _, _ in
            Task { @MainActor in
                Self.syncApplicationIconWithSystemAppearance()
            }
        }
        themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                Self.syncApplicationIconWithSystemAppearance()
                DispatchQueue.main.async {
                    Self.syncApplicationIconWithSystemAppearance()
                }
            }
        }

        if let coordinator = Self.coordinator {
            coordinator.processPendingCLICommands()
        }

        // Open initial workspace/countdown window only if cold launch had no Finder Open With or CLI window.
        DispatchQueue.main.async {
            guard let coordinator = Self.coordinator else { return }
            coordinator.processPendingCLICommands()
            if !coordinator.hasOpenWorkspaceWindows && !Self.didHandleExternalOpen {
                let id = coordinator.startupDefaultWindowID()
                coordinator.presentWindow(for: id)
            }
        }
    }

    deinit {
        appearanceObservation?.invalidate()
        if let themeObserver {
            DistributedNotificationCenter.default().removeObserver(themeObserver)
        }
    }

    @MainActor
    private static func syncApplicationIconWithSystemAppearance() {
        let isSystemDark: Bool
        if let match = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) {
            isSystemDark = (match == .darkAqua)
        } else {
            let style = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String
            isSystemDark = (style?.caseInsensitiveCompare("dark") == .orderedSame)
        }
        let iconName = isSystemDark ? "AppIcon-dark" : "AppIcon-light"
        if let iconURL = Bundle.main.url(forResource: iconName, withExtension: "icns"),
           let image = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = image
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.coordinator?.confirmQuit() != false else { return .terminateCancel }
        Self.coordinator?.recordOpenTemporarySessionsBeforeQuit()
        return .terminateNow
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let deepLinks = urls.filter { $0.scheme?.lowercased() == "previewplusplus" }
        let fileURLs = urls.filter(\.isFileURL)
        guard !deepLinks.isEmpty || !fileURLs.isEmpty else { return }
        Self.didHandleExternalOpen = true
        Self.suppressUntitledUntil = Date().addingTimeInterval(1.5)

        if let coordinator = Self.coordinator {
            for url in deepLinks {
                coordinator.handleDeepLinkURL(url)
            }
            if !fileURLs.isEmpty {
                coordinator.openFilesFromFinder(fileURLs)
            }
        } else {
            Self.pendingDeepLinkURLs.append(contentsOf: deepLinks)
            Self.pendingFinderOpenURLs.append(contentsOf: fileURLs)
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            Self.coordinator?.processPendingCLICommands()
            if let until = Self.suppressUntitledUntil, Date() < until {
                return false
            }
            if let coordinator = Self.coordinator, !coordinator.hasOpenWorkspaceWindows {
                let id = coordinator.startupDefaultWindowID()
                coordinator.presentWindow(for: id)
            }
            return false
        }
        return true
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
        Self.didHandleExternalOpen = true
        if let coordinator = Self.coordinator {
            coordinator.openFilesFromFinder(urls)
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
    private let coordinator: AppCoordinator

    init() {
        let coord = AppCoordinator()
        self.coordinator = coord
        PreviewAppDelegate.attachCoordinator(coord)
    }

    var body: some Scene {
        Settings {
            PreferencesSettingsView()
                .environment(coordinator)
        }
        .commands {
            PreviewCommands(coordinator: coordinator)
        }
    }
}

struct PreviewCommands: Commands {
    let coordinator: AppCoordinator
    @FocusedValue(\.activeWorkspaceSession) private var focusedSession

    private var activeSession: WorkspaceSessionController? {
        focusedSession ?? coordinator.activeSession
    }

    private var activeKind: DocumentKind? {
        activeSession?.activeTab?.kind
    }

    private var canPerformUndo: Bool {
        _ = activeSession?.undoStateVersion
        if let tv = NSApp.keyWindow?.firstResponder as? NSTextView,
           tv.isEditable,
           tv.undoManager?.canUndo == true {
            return true
        }
        return activeSession?.canUndoActiveDocument ?? false
    }

    private var canPerformRedo: Bool {
        _ = activeSession?.undoStateVersion
        if let tv = NSApp.keyWindow?.firstResponder as? NSTextView,
           tv.isEditable,
           tv.undoManager?.canRedo == true {
            return true
        }
        return activeSession?.canRedoActiveDocument ?? false
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Preview++") {
                coordinator.showAboutWindow()
            }
        }

        CommandGroup(replacing: .newItem) {
            Button("New Window") {
                let id = coordinator.createEmptyWindowID()
                coordinator.presentWindow(for: id)
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("New Independent Window") {
                let id = coordinator.createTemporaryWindowID()
                coordinator.presentWindow(for: id)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("New Document (.md or .pdf)…") {
                activeSession?.presentNewDocumentPopup()
            }
            .keyboardShortcut("n", modifiers: [.command, .option])

            Button("New Untitled Markdown Note") {
                activeSession?.createUntitledMarkdownNote()
            }
            .disabled(activeSession == nil)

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

            Button(coordinator.restoreClosedMenuTitle) {
                coordinator.restoreLastClosed(preferringSession: activeSession)
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(!coordinator.canRestoreClosedEntry)

            if activeSession?.activeGroup == nil {
                Button("New Group…") {
                    activeSession?.requestNewGroup()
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

            Button(activeSession?.activeTab == nil ? "Close Window" : "Close Tab") {
                if let tabID = activeSession?.activeTab?.id {
                    activeSession?.requestCloseTab(tabID)
                } else if let targetWindow = NSApp.keyWindow ?? NSApp.mainWindow {
                    targetWindow.performClose(nil)
                }
            }
            .keyboardShortcut("w", modifiers: .command)
            .disabled(activeSession?.activeTab == nil && NSApp.keyWindow == nil && NSApp.mainWindow == nil)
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
                if let tv = NSApp.keyWindow?.firstResponder as? NSTextView,
                   tv.isEditable,
                   let manager = tv.undoManager,
                   manager.canUndo {
                    manager.undo()
                    activeSession?.notifyUndoStateChanged()
                } else {
                    activeSession?.undoActiveDocument()
                }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!canPerformUndo)

            Button("Redo") {
                if let tv = NSApp.keyWindow?.firstResponder as? NSTextView,
                   tv.isEditable,
                   let manager = tv.undoManager,
                   manager.canRedo {
                    manager.redo()
                    activeSession?.notifyUndoStateChanged()
                } else {
                    activeSession?.redoActiveDocument()
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!canPerformRedo)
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
            .disabled(coordinator.appSettings.hiddenSidebarSpaces.contains(.directory))

            Button("Sidebar: Pages Grid") {
                activeSession?.selectSidebarSpace(.pdfPages)
            }
            .keyboardShortcut("2", modifiers: .option)
            .disabled(coordinator.appSettings.hiddenSidebarSpaces.contains(.pdfPages))

            Button("Sidebar: Highlights & Notes") {
                activeSession?.selectSidebarSpace(.notes)
            }
            .keyboardShortcut("3", modifiers: .option)
            .disabled(coordinator.appSettings.hiddenSidebarSpaces.contains(.notes))

            Button("Sidebar: Table of Sections") {
                activeSession?.selectSidebarSpace(.outline)
            }
            .keyboardShortcut("4", modifiers: .option)
            .disabled(coordinator.appSettings.hiddenSidebarSpaces.contains(.outline))

            Button("Sidebar: Vertical Tabs") {
                activeSession?.selectSidebarSpace(.verticalTabs)
            }
            .keyboardShortcut("5", modifiers: .option)
            .disabled(coordinator.appSettings.hiddenSidebarSpaces.contains(.verticalTabs))

            Divider()

            Button("Graph View") {
                activeSession?.openGraphTab()
            }
            .keyboardShortcut("g", modifiers: [.control, .shift])
            .disabled(activeSession?.isWorkspaceGraphEnabled != true)
            .help("Open a workspace to use the graph")

            Divider()

            Button("Split Pane") {
                activeSession?.splitFocusedPane()
            }
            .keyboardShortcut("\\", modifiers: .command)
            .disabled(!(activeSession?.canSplitFocusedPane ?? false))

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
            .keyboardShortcut("t", modifiers: [.command, .option])
            .disabled(activeKind != .pdf)

            Button("Freehand Draw (Ink)") {
                activeSession?.togglePDFInteractionMode(.ink)
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf)

            Menu("Shapes") {
                ForEach([PDFInteractionMode.rectangle, .ellipse, .line, .arrow], id: \.self) { mode in
                    Button(mode.displayLabel) { activeSession?.togglePDFInteractionMode(mode) }
                }
            }
            .disabled(activeKind != .pdf)

            Button("Erase Ink") {
                activeSession?.togglePDFInteractionMode(.eraseInk)
            }
            .disabled(activeKind != .pdf)

            Button("Export Flattened PDF…") {
                activeSession?.exportActiveDocumentAsPDF(flattenAnnotations: true)
            }
            .disabled(activeKind != .pdf)

            Button("Mark Redaction") {
                activeSession?.armPDFInteractionMode(.redact)
            }
            .disabled(activeKind != .pdf)

            Button("Export Redacted Copy…") {
                if let session = activeSession, let tabID = session.activeTab?.id {
                    session.exportRedactedPDF(for: tabID)
                }
            }
            .disabled(activeSession?.activeTab.map { activeSession?.pdfRedactions[$0.id]?.isEmpty != false } ?? true)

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
                activeSession?.activeMarkdownController?.insertPrefixAtCurrentLine("## ")
            }
            .keyboardShortcut("h", modifiers: [.command, .option])
            .disabled(activeKind != .markdown)

            Button("Checklist (- [ ] )") {
                activeSession?.activeMarkdownController?.insertPrefixAtCurrentLine("- [ ] ")
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(activeKind != .markdown)

            Button("Insert Table") {
                activeSession?.activeMarkdownController?.insertSnippet("\n| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n")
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

            Button("Fit Width") {
                activeSession?.zoomToFitWidth()
            }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .image)

            Button("Fit Page") {
                activeSession?.zoomToFitHeight()
            }
            .keyboardShortcut("0", modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .image)

            Button("Actual Size (100%)") {
                activeSession?.zoomActiveDocument(by: nil, reset: true)
            }
            .keyboardShortcut("1", modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .image)

            Button("Fit Width (Alias)") {
                activeSession?.zoomToFitWidth()
            }
            .keyboardShortcut("w", modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .image)

            Button("Fit Height (Alias)") {
                activeSession?.zoomToFitHeight()
            }
            .keyboardShortcut("h", modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .image)

            Divider()

            Button(activeKind == .epub ? "Previous Chapter" : "Previous View Mode") {
                if activeKind == .epub { activeSession?.stepEPUBChapter(by: -1) }
                else { activeSession?.cyclePDFDisplayMode(by: -1) }
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .epub)

            Button(activeKind == .epub ? "Next Chapter" : "Next View Mode") {
                if activeKind == .epub { activeSession?.stepEPUBChapter(by: 1) }
                else { activeSession?.cyclePDFDisplayMode(by: 1) }
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .epub)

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

            Button("Back") {
                activeSession?.navigateBack()
            }
            .disabled(!(activeSession?.canGoBack ?? false))

            Button("Forward") {
                activeSession?.navigateForward()
            }
            .disabled(!(activeSession?.canGoForward ?? false))

            Divider()

            ForEach(0..<9, id: \.self) { index in
                Button("Tab \(index + 1)") {
                    activeSession?.selectTab(at: index)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                .disabled((activeSession?.tabs.count ?? 0) <= index)
            }

            Divider()

            Button(activeKind == .epub ? "Previous Chapter" : "Previous Page") {
                if activeKind == .epub { activeSession?.stepEPUBChapter(by: -1) }
                else { activeSession?.stepPDFPage(by: -1) }
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .epub)

            Button(activeKind == .epub ? "Next Chapter" : "Next Page") {
                if activeKind == .epub { activeSession?.stepEPUBChapter(by: 1) }
                else { activeSession?.stepPDFPage(by: 1) }
            }
            .keyboardShortcut(.downArrow, modifiers: .command)
            .disabled(activeKind != .pdf && activeKind != .epub)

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

            Button("AI Features (coming soon! let vaasu know you want it!)") {}
                .disabled(true)
        }
    }
}
