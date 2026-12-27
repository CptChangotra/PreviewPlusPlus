import AppKit
import PreviewCore

/// Whether this install still owes the person the tour. Only a brand-new library starts it,
/// so people who update are never interrupted. It stays pending until the tour is left, which covers
/// a first launch that opens a file from Finder.
struct OnboardingState {
    static let pendingKey = "onboardingPending"
    let defaults: UserDefaults

    var isPending: Bool { defaults.bool(forKey: Self.pendingKey) }

    func noteLaunch(isNewLibrary: Bool) {
        if isNewLibrary { defaults.set(true, forKey: Self.pendingKey) }
    }

    func finish() {
        defaults.removeObject(forKey: Self.pendingKey)
    }
}

/// The tour, in order. Each step asks for one thing in the practice workspace.
enum TutorialStep: Int, CaseIterable {
    case welcome, sidebar, tools, highlight, quote, switcher, split, peek, search, graph, picture, terminal, reopen, shortcuts, finish

    var title: String {
        switch self {
        case .welcome: "Studying just got easier"
        case .sidebar: "Your files, out of the way"
        case .tools: "Tools when you need them"
        case .highlight: "Highlight without breaking focus"
        case .quote: "Quotes that remember their page"
        case .split: "Slides and notes, side by side"
        case .switcher: "Switch tabs at a glance"
        case .peek: "Peek before you open"
        case .search: "Find it without digging"
        case .graph: "See how your notes connect"
        case .picture: "Keep a page in sight"
        case .terminal: "A terminal right here"
        case .reopen: "Nothing is lost"
        case .shortcuts: "Every shortcut, one key away"
        case .finish: "You are ready"
        }
    }

    var instruction: String {
        switch self {
        case .welcome: "Learn Preview++ by trying it, in a practice workspace with a sample PDF and notes. It takes about two minutes."
        case .sidebar: "Press ⌘B to hide the sidebar. Press it again to bring it back."
        case .tools: "Press ⌘⌥B to open the tools on the right. Press it again to close them."
        case .highlight: "Press ⌘⇧H, then drag across a sentence in the PDF. The highlighter stays on until you press Esc."
        case .quote: "Select a sentence and press ⌃⌘C. Click My Notes and paste with ⌘V: the link takes you back to the page."
        case .split: "Hold ⌃, press Tab until the other file is highlighted, then press S. Or drag its tab to one side of the page."
        case .switcher: "Hold ⌃ and press Tab to move between open files. Let go to open the highlighted one."
        case .peek: "Hold ⌘ and hover over Study Tips, in the sidebar or in My Notes."
        case .search: "Press ⌘⇧F and type “memory” to search every file here. Press Esc to close."
        case .graph: "Press ⌘⌥⇧G to see your notes as a graph of their links. Close it with ⌘W before going on."
        case .picture: "Press ⌃⌘P to float the document in a small window. Press it again to put it back."
        case .terminal: "Press ⌥⌘J for a terminal on the right. ⌘J puts it below instead."
        case .reopen: "Close a tab with ⌘W, then bring it back with ⌘⇧T."
        case .shortcuts: "Press ⌘K to see and search every shortcut. Press Esc to close."
        case .finish: "That is the tour. Take it again any time from Help → Take the Tour."
        }
    }

    /// What the step's shortcut changes. A change from its value when the step began means it was tried.
    @MainActor
    func signal(in session: WorkspaceSessionController) -> String {
        switch self {
        case .welcome, .quote, .peek, .finish: ""
        case .sidebar: "\(session.uiState.isLeftSidebarVisible) \(session.leftSidebarOverlay.isVisible)"
        case .tools: "\(session.areToolsVisible)"
        case .highlight: "\(session.pdfInteractionMode == .highlight)"
        case .split: "\(session.tabs.contains { $0.splitGroupID != nil })"
        case .switcher: "\(session.isTabSwitcherPresented)"
        case .search: "\(session.isWorkspaceContentSearchPresented)"
        case .graph: "\(session.activeTab?.kind == .graph)"
        case .picture: "\(session.pictures.isEmpty)"
        case .terminal: "\(session.isTerminalVisible)"
        case .reopen: "\(session.tabs.count)"
        case .shortcuts: "\(session.shortcutGuideEntries != nil)"
        }
    }
}

/// The sample files the tour works on. Existing ones are kept, with whatever was added to them.
enum TutorialFiles {
    static let pdfName = "Lecture - How Memory Works.pdf"
    static let notesName = "My Notes.md"
    static let tipsName = "Study Tips.md"

    static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "PreviewPlusPlus/Practice", directoryHint: .isDirectory)
    }

    static func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let notes = """
        # My Notes

        Paste a quote from the lecture below. See also [[Study Tips]].

        """
        let tips = """
        # Study Tips

        - Test your memory instead of rereading.
        - Space your reviews over several days.
        """
        for (name, data) in [(notesName, Data(notes.utf8)), (tipsName, Data(tips.utf8)), (pdfName, lecturePDF())] {
            let file = folder.appending(path: name)
            if !FileManager.default.fileExists(atPath: file.path) { try data.write(to: file, options: .atomic) }
        }
    }

    private static func lecturePDF() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        let pages = [
            ("How Memory Works", "Memory has three stages: encoding, storage and retrieval.\n\nEncoding turns what you see and hear into something the brain can keep. Paying attention makes it stronger.\n\nStorage holds it over time. Sleep helps new memories settle."),
            ("Remembering Better", "Retrieval practice means recalling an idea without looking. It builds memory better than rereading.\n\nSpacing your reviews over several days beats one long session the night before.")
        ]
        for (title, body) in pages {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            NSAttributedString(string: title, attributes: [.font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: NSColor.black])
                .draw(in: CGRect(x: 64, y: 720, width: 467, height: 50))
            NSAttributedString(string: body, attributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.black])
                .draw(in: CGRect(x: 64, y: 100, width: 467, height: 590))
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}

extension WorkspaceSessionController {
    /// Makes the practice workspace, or returns to it, and moves to the first step.
    func startTutorial(in folder: URL = TutorialFiles.defaultFolder) {
        setFocusMode(false)   // The first step is about the sidebar.
        do {
            try TutorialFiles.write(to: folder)
        } catch {
            showStatus("Could not make the practice files. \(error.localizedDescription)")
            return
        }
        let path = folder.standardizedFileURL.path
        let practice = coordinator.workspaces.first { $0.rootPath == path }
            ?? coordinator.createWorkspace(name: "Practice", color: .ocean, rootURL: folder)
        switchWorkspace(to: practice)
        if !uiState.isLeftSidebarVisible { toggleLeftSidebar() }
        sidebarSpace = .directory
        let pdf = folder.appending(path: TutorialFiles.pdfName)
        openFile(pdf, inNewTab: true, allowOutsideWorkspacePrompt: false)
        openFile(folder.appending(path: TutorialFiles.notesName), inNewTab: true, allowOutsideWorkspacePrompt: false)
        if let tab = tabs.first(where: { $0.fileURL.lastPathComponent == TutorialFiles.pdfName }) { selectTab(tab.id) }
        tutorialStep = .sidebar
    }

    func moveTutorial(by offset: Int) {
        guard let step = tutorialStep else { return }
        tutorialStep = TutorialStep(rawValue: step.rawValue + offset) ?? step
    }

    func endTutorial() {
        tutorialStep = nil
        coordinator.finishOnboarding()
    }

    func removeTutorialWorkspace() {
        endTutorial()
        if workspace.name == "Practice" { coordinator.deleteWorkspace(id: workspace.id) }
    }
}
