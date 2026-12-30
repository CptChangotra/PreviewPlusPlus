import AppKit
import PDFKit
import PreviewAI
import PreviewCore
import PreviewPDF
import SwiftUI

struct PreviewCommands: Commands {
    let coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PDFPageAppearance.defaultsKey) private var pdfPageAppearance = PDFPageAppearance.defaultAppearance
    @FocusedValue(\.activeWorkspaceSession) private var focusedSession

    private var commandSession: WorkspaceSessionController? {
        focusedSession ?? coordinator.activeSession
    }

    private var activeSession: WorkspaceSessionController? {
        if let guide = coordinator.shortcutGuideWindow, guide.isKeyWindow { return nil }
        guard let session = commandSession, session.shortcutGuideEntries == nil else { return nil }
        return session
    }

    private var activeKind: DocumentKind? {
        activeSession?.activeTab?.kind
    }

    private var isCurrentPageBookmarked: Bool {
        guard let session = activeSession, let tab = session.activeTab, tab.kind == .pdf else { return false }
        return session.isPDFPageBookmarked(tab.pdfPageIndex, in: tab.id)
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

    @CommandsBuilder
    var body: some Commands {
        CommandGroup(before: .help) {
            Button("Keyboard Shortcuts") {
                coordinator.toggleShortcutGuide(in: commandSession)
            }
            .keyboardShortcut("k", modifiers: .command)

            Button("Take the Tour") {
                coordinator.offerTutorial(from: commandSession)
            }
        }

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

            Button("New Solo Window") {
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

            Button("Open Today’s Daily Note") {
                activeSession?.openDailyNote()
            }
            .disabled(activeSession?.canCreateNotes != true)

            Button("Open File or Workspace…") {
                coordinator.openFileOrWorkspacePanel(from: activeSession)
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Menu("Open Recent") {
                let recents = coordinator.recentDocuments
                let titles = AppCoordinator.recentDocumentTitles(for: recents)
                ForEach(Array(zip(recents, titles)), id: \.0) { url, title in
                    Button(title) { activeSession?.openRecentDocument(url) }
                }
                Divider()
                Button("Clear Menu") { coordinator.clearRecentDocuments() }
                    .disabled(recents.isEmpty)
            }
            .disabled(activeSession == nil)

            Divider()

            Button("Quick Open in Workspace…") {
                if coordinator.shortcutGuideWindow?.isKeyWindow != true {
                    commandSession?.focusQuickOpen()
                }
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
            if activeKind == .rtf {
                Group {
                    Button("Save") { activeSession?.saveActiveDocument() }
                        .keyboardShortcut("s", modifiers: .command)
                    Button("Save As…") { activeSession?.saveActiveDocumentAs() }
                        .keyboardShortcut("s", modifiers: [.command, .shift])
                }
                .disabled(activeSession?.canEditActiveRTF != true)
            } else {
                Button("Save") { activeSession?.saveActiveDocument() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(activeSession?.canSaveActiveDocument != true)
                if activeKind != .markdown {
                    Button("Export as PDF…") {
                        activeSession?.exportActiveDocumentAsPDF()
                    }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(activeKind != .pdf)
                }
            }

            if coordinator.appSettings.isAIEnabled {
                Button("Translate") { activeSession?.translateActiveDocument() }
                    .disabled(activeSession?.canTranslate != true)
            }

            Button("Convert PDF to Markdown…") {
                activeSession?.convertActivePDFToMarkdown()
            }
            .disabled(activeKind != .pdf)

            Divider()

            Button(activeSession?.activeTab == nil ? "Close Window" : "Close Tab") {
                if let guide = coordinator.shortcutGuideWindow, guide.isKeyWindow {
                    guide.close()
                } else if let session = commandSession, session.shortcutGuideEntries != nil {
                    session.shortcutGuideEntries = nil
                } else if let tabID = activeSession?.activeTab?.id {
                    activeSession?.requestCloseTab(tabID)
                } else if let targetWindow = NSApp.keyWindow ?? NSApp.mainWindow {
                    targetWindow.performClose(nil)
                }
            }
            .keyboardShortcut("w", modifiers: .command)
            .disabled(activeSession?.activeTab == nil && NSApp.keyWindow == nil && NSApp.mainWindow == nil)
        }

        CommandGroup(replacing: .printItem) {
            Button(activeKind == .epub ? "Print Chapter…" : "Print…") {
                activeSession?.printActiveDocument()
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(activeKind == nil || activeKind == .graph || activeKind == .translation || activeKind == .unsupported)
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
            .disabled(activeKind?.supportsDocumentFind != true)

            Button("Find and Replace…") {
                activeSession?.openReplace()
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            .disabled(activeSession?.canReplaceInActiveDocument != true)

            Button("Find in Workspace…") {
                activeSession?.toggleWorkspaceContentSearch()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(activeSession == nil)

            Button("Find Next") {
                activeSession?.findNext()
            }
            .keyboardShortcut("g", modifiers: .command)
            .disabled(activeKind?.supportsDocumentFind != true)

            Button("Find Previous") {
                activeSession?.findPrevious()
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(activeKind?.supportsDocumentFind != true)
        }

        CommandMenu("Panes") {
            Toggle("Focus Mode", isOn: Binding(
                get: { activeSession?.isFocusMode ?? false },
                set: { activeSession?.setFocusMode($0) }
            ))
            .keyboardShortcut("b", modifiers: [.control, .command])
            .disabled(activeSession.map { $0.isFullScreen || $0.isWorkspaceAutoOpenActive } ?? true)

            Button("Toggle Folder Pane") {
                activeSession?.toggleLeftSidebar()
            }
            .keyboardShortcut("b", modifiers: .command)

            Button("Toggle Right Island") {
                activeSession?.toggleRightInspector()
            }
            .keyboardShortcut("b", modifiers: [.command, .option])

            Button("Toggle Terminal at the Bottom") {
                activeSession?.toggleTerminal(at: .bottom)
            }
            .keyboardShortcut("j", modifiers: .command)
            .disabled(activeSession == nil)

            Button("Toggle Terminal on the Right") {
                activeSession?.toggleTerminal(at: .right)
            }
            .keyboardShortcut("j", modifiers: [.command, .option])
            .disabled(activeSession == nil)

            TerminalPlacementPicker(session: activeSession)
                .disabled(activeSession == nil)

            Button("New Terminal Tab") {
                activeSession?.openTerminalTab()
            }
            .keyboardShortcut("t", modifiers: [.command, .option])
            .disabled(activeSession == nil)

            Button("Picture in Picture") {
                activeSession?.togglePictureInPicture()
            }
            .keyboardShortcut("p", modifiers: [.control, .command])
            .disabled(activeSession?.canShowPictureInPicture != true)

            Button("Toggle PDF Thumbnails") {
                activeSession?.isPDFThumbnailsVisible.toggle()
            }
            .disabled(activeKind != .pdf)

            Divider()

            ForEach(SidebarSpace.allCases) { space in
                Button("Sidebar: \(space.fullTitle)") {
                    activeSession?.selectSidebarSpace(space)
                }
                .keyboardShortcut(KeyEquivalent(space.shortcutKey), modifiers: .option)
                .disabled(coordinator.appSettings.hiddenSidebarSpaces.contains(space))
            }

            Divider()

            Button("Graph View") {
                activeSession?.openGraphTab()
            }
            .keyboardShortcut("g", modifiers: [.command, .option, .shift])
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

        documentCommands
    }

    // The macOS 26 CommandsBuilder accepts up to ten top-level commands.
    @CommandsBuilder
    private var documentCommands: some Commands {
        CommandMenu("PDF Tools") {
            Button("Copy with Source") {
                guard let session = activeSession, let tab = session.activeTab else { return }
                if tab.kind == .epub {
                    // Starts now, so a click right after the shortcut cannot change what is copied.
                    Task.immediate { await session.copyEPUBSelection(in: tab) }
                } else if let selection = session.activePDFSelection {
                    session.copyPDFSelection(selection, in: tab)
                }
            }
            .keyboardShortcut("c", modifiers: [.control, .command])
            .disabled(activeSession?.canCopyWithSource != true)
            Divider()

            Button("Highlight (Apply / Arm Selection)") {
                activeSession?.triggerAnnotationTool(.highlight)
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf && activeKind != .epub)

            Button("Underline (Apply / Arm Selection)") {
                activeSession?.triggerAnnotationTool(.underline)
            }
            .keyboardShortcut("u", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf && activeKind != .epub)

            Button("Strikethrough (Apply / Arm Selection)") {
                activeSession?.triggerAnnotationTool(.strikeOut)
            }
            .keyboardShortcut("x", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf && activeKind != .epub)

            Divider()

            Button("Sticky Note") {
                activeSession?.triggerAnnotationTool(.stickyNote)
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf && activeKind != .epub)

            Button("Text Box") {
                activeSession?.togglePDFInteractionMode(.freeText)
            }
            .keyboardShortcut("t", modifiers: [.control, .command])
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

            Button("Eraser") {
                activeSession?.togglePDFInteractionMode(.eraseInk)
            }
            .keyboardShortcut("e", modifiers: .control)
            .disabled(activeKind != .pdf || activeSession?.isActivePDFReadOnly == true)

            Button("Export Flattened PDF…") {
                activeSession?.exportActiveDocumentAsPDF(flattenAnnotations: true)
            }
            .disabled(activeKind != .pdf)

            Button("Mark Redaction") {
                activeSession?.togglePDFInteractionMode(.redact)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(activeKind != .pdf || activeSession?.isActivePDFReadOnly == true)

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

            Button("Rotate Image Left") {
                activeSession?.rotateSelectedPDFImage(clockwise: false)
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            .disabled(activeKind != .pdf || activeSession?.activeTab.flatMap { activeSession?.selectedPDFImageAnnotation(in: $0.id) } == nil)

            Button("Rotate Image Right") {
                activeSession?.rotateSelectedPDFImage(clockwise: true)
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(activeKind != .pdf || activeSession?.activeTab.flatMap { activeSession?.selectedPDFImageAnnotation(in: $0.id) } == nil)

            Button(isCurrentPageBookmarked ? "Remove Bookmark" : "Add Bookmark") {
                activeSession?.toggleBookmarkOnCurrentPDFPage()
            }
            .keyboardShortcut("b", modifiers: [.control, .command, .shift])
            .disabled(activeKind != .pdf || activeSession?.isActivePDFReadOnly == true)

            Button("Add Blank Page") {
                activeSession?.addStyledPage(.blank)
            }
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

        CommandMenu(activeKind == .rtf ? "Rich Text" : "Markdown") {
            if activeKind == .rtf {
                Group {
                    Button("Bold") { activeSession?.formatRTF(.bold) }
                        .keyboardShortcut("b", modifiers: [.command, .shift])
                    Button("Italic") { activeSession?.formatRTF(.italic) }
                        .keyboardShortcut("i", modifiers: .command)
                    Button("Underline") { activeSession?.formatRTF(.underline) }
                        .keyboardShortcut("u", modifiers: .command)
                    Divider()
                    Button("Show Fonts") { activeSession?.formatRTF(.fonts) }
                    Button("Text Color…") { activeSession?.formatRTF(.color) }
                }
                .disabled(activeSession?.canEditActiveRTF != true)
            } else {
                markdownCommands
            }
        }

        CommandGroup(after: .toolbar) {
            Toggle("Dark Pages in This Tab", isOn: Binding(
                get: {
                    activeSession?.usesDarkPDFPages(
                        for: activeSession?.activeTab, default: pdfPageAppearance, systemIsDark: colorScheme == .dark
                    ) ?? false
                },
                set: { activeSession?.setActivePDFDarkPages($0) }
            ))
            .keyboardShortcut("d", modifiers: [.control, .command, .shift])
            .disabled(activeKind != .pdf)

            Divider()

            Button("Zoom In") {
                activeSession?.zoomActiveDocument(by: 0.25)
            }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(activeSession?.canZoomActiveDocument != true)

            Button("Zoom Out") {
                activeSession?.zoomActiveDocument(by: -0.25)
            }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(activeSession?.canZoomActiveDocument != true)

            Button(activeKind == .epub || activeKind == .markdown ? "Actual Size (100%)" : "Fit Width") {
                if activeKind == .epub || activeKind == .markdown { activeSession?.zoomActiveDocument(by: nil, reset: true) }
                else { activeSession?.zoomToFitWidth() }
            }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(activeSession?.canZoomActiveDocument != true)

            Button("Fit Height") {
                activeSession?.zoomToFitHeight()
            }
            .keyboardShortcut("0", modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .image)

            Button("Actual Size (100%)") {
                activeSession?.zoomActiveDocument(by: nil, reset: true)
            }
            .disabled(activeSession?.canZoomActiveDocument != true)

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

            Button(activeSession?.activeMarkdownContentWidth == .fullWidth ? "Readable Width" : "Full Width") {
                activeSession?.toggleActiveMarkdownContentWidth()
            }
            .keyboardShortcut("w", modifiers: [.control, .command])
            .disabled(activeKind != .markdown)

            Divider()

            Button("Previous View Mode") {
                if activeKind == .markdown { activeSession?.cycleMarkdownViewMode(by: -1) }
                else { activeSession?.cyclePDFDisplayMode(by: -1) }
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .markdown)

            Button("Next View Mode") {
                if activeKind == .markdown { activeSession?.cycleMarkdownViewMode(by: 1) }
                else { activeSession?.cyclePDFDisplayMode(by: 1) }
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(activeKind != .pdf && activeKind != .markdown)

            Button("Single Page") {
                activeSession?.setPDFDisplayMode(.singlePage)
            }
            .disabled(activeKind != .pdf)

            Button("Continuous Scroll") {
                activeSession?.setPDFDisplayMode(.singlePageContinuous)
            }
            .disabled(activeKind != .pdf)

            Button("Two Pages") {
                activeSession?.setPDFDisplayMode(.twoUp)
            }
            .disabled(activeKind != .pdf)

            Button("Two Pages Continuous") {
                activeSession?.setPDFDisplayMode(.twoUpContinuous)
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

            Button("Previous Tab") {
                activeSession?.selectAdjacentTab(by: -1)
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled((activeSession?.tabs.count ?? 0) < 2)

            Button("Next Tab") {
                activeSession?.selectAdjacentTab(by: 1)
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled((activeSession?.tabs.count ?? 0) < 2)

            ForEach(0..<9, id: \.self) { index in
                Button("Tab \(index + 1)") {
                    activeSession?.selectTab(at: index)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                .disabled((activeSession?.tabs.count ?? 0) <= index)
            }

            Divider()

            Button("Go to Page…") {
                activeSession?.goToPageRequest += 1
            }
            .keyboardShortcut("g", modifiers: .control)
            .disabled(activeKind != .pdf)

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

            Button("Crop Image") {
                activeSession?.toggleImageCropping()
            }
            .disabled(activeSession?.canEditActiveImage != true)

            Divider()

            Button("Tag: Todo") {
                activeSession?.setTagForActiveDocument(.todo)
            }
            .keyboardShortcut("1", modifiers: [.command, .shift])
            .disabled(activeSession?.activeTab == nil)

            Button("Tag: Doing") {
                activeSession?.setTagForActiveDocument(.doing)
            }
            .keyboardShortcut("2", modifiers: [.command, .shift])
            .disabled(activeSession?.activeTab == nil)

            Button("Tag: Done") {
                activeSession?.setTagForActiveDocument(.done)
            }
            .keyboardShortcut("3", modifiers: [.command, .shift])
            .disabled(activeSession?.activeTab == nil)

            Divider()

            Button("Disarm Active Tool") {
                activeSession?.disarmAllTools()
            }

            ForEach(coordinator.askChoices) { provider in
                Button("Ask \(provider.displayName)") {
                    coordinator.chooseAskProvider(provider)
                    activeSession?.ask(provider)
                }
                .disabled(activeSession == nil || activeSession?.askBlockedReason != nil
                          || activeSession?.isWorkspaceContentSearchPresented == true)
            }
        }
    }

    @ViewBuilder
    private var markdownCommands: some View {
        Button("Toggle Edit / Read Only") {
            activeSession?.cycleMarkdownViewMode()
        }
        .keyboardShortcut("p", modifiers: [.command, .shift])
        .disabled(activeKind != .markdown)

        Button("Auto-Format Document") {
            activeSession?.autoFormatActiveMarkdown()
        }
        .keyboardShortcut("f", modifiers: [.command, .option, .shift])
        .disabled(activeSession?.canEditActiveMarkdown != true && activeKind != .json)

        Divider()

        Button("Bold (Apply / Arm Selection)") {
            activeSession?.triggerMarkdownFormat(.bold)
        }
        .keyboardShortcut("b", modifiers: [.command, .shift])
        .disabled(activeSession?.canEditActiveMarkdown != true)

        Button("Italic (Apply / Arm Selection)") {
            activeSession?.triggerMarkdownFormat(.italic)
        }
        .keyboardShortcut("i", modifiers: .command)
        .disabled(activeSession?.canEditActiveMarkdown != true)

        Button("Inline Code (Apply / Arm Selection)") {
            activeSession?.triggerMarkdownFormat(.inlineCode)
        }
        .keyboardShortcut("c", modifiers: [.command, .shift])
        .disabled(activeSession?.canEditActiveMarkdown != true)

        Divider()

        Button("Checklist (- [ ] )") {
            activeSession?.activeMarkdownController?.insertPrefixAtCurrentLine("- [ ] ")
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])
        .disabled(activeSession?.canEditActiveMarkdown != true)

        Button("Insert Table") {
            activeSession?.activeMarkdownController?.insertSnippet("\n| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n")
        }
        .keyboardShortcut("k", modifiers: [.command, .shift])
        .disabled(activeSession?.canEditActiveMarkdown != true)

        Menu("Insert Template") {
            let templates = activeSession?.templates ?? []
            ForEach(templates, id: \.self) { template in
                Button(template.deletingPathExtension().lastPathComponent) { activeSession?.insertTemplate(template) }
            }
            if templates.isEmpty {
                Button("Add notes to the “\(coordinator.appSettings.templatesFolder)” folder to use them here") {}.disabled(true)
            }
        }
        .disabled(activeSession?.canEditActiveMarkdown != true)

        Button("Move Selection to New Note") {
            activeSession?.extractSelectionToNote()
        }
        .disabled(activeSession?.canEditActiveMarkdown != true)

        Divider()

        Button(coordinator.recorder.recording == nil ? "Record Audio" : "Stop Recording") {
            activeSession?.toggleRecording()
        }
        .keyboardShortcut("r", modifiers: [.control, .command])
        .disabled(activeSession == nil || (coordinator.recorder.recording == nil && activeKind != .markdown))
        Button("Transcribe Recording") { activeSession?.transcribeRecording() }
            .disabled(activeKind != .markdown)
        Button("Present as Slides") { activeSession?.startSlides() }
            .keyboardShortcut("p", modifiers: [.option, .command])
            .disabled(activeKind != .markdown)

        Divider()

        Button("Fold or Unfold Heading") { activeSession?.activeMarkdownController?.toggleFold() }
            .disabled(activeKind != .markdown)
        Button("Fold All Headings") { activeSession?.activeMarkdownController?.foldAll() }
            .disabled(activeKind != .markdown)
        Button("Unfold All Headings") { activeSession?.activeMarkdownController?.unfoldAll() }
            .disabled(activeKind != .markdown)
    }
}
