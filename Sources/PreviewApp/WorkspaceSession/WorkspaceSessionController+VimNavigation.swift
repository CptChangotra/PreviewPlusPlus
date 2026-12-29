import AppKit
import PreviewCore
import PreviewImage
import PreviewMarkdown
import PreviewPDF

/// What Vim's keys do in a list in the left pane.
enum SidebarKey: Equatable {
    case down, up, top, bottom, collapse, expand, open

    /// The row a moving key leads to, or nil for a key that acts on the current row.
    static func step<ID: Equatable>(_ key: SidebarKey, from current: ID?, in rows: [ID]) -> ID? {
        guard !rows.isEmpty else { return nil }
        let index = current.flatMap { rows.firstIndex(of: $0) }
        return switch key {
        case .down: rows[min(rows.count - 1, (index ?? -1) + 1)]
        case .up: rows[max(0, (index ?? 0) - 1)]
        case .top: rows[0]
        case .bottom: rows[rows.count - 1]
        case .collapse, .expand, .open: nil
        }
    }
}

struct SidebarKeyPress: Equatable {
    let id = UUID()
    let key: SidebarKey
}

enum VimPaneDirection {
    case left, right, down, next, previous
}

/// Vim's window commands and list keys, for everything around the text editor.
///
/// They sit in the window because the keyboard can be in a PDF, a book, the left pane or nowhere when one is
/// pressed. SwiftUI's `onKeyPress` only hears keys while a focusable SwiftUI view has the focus.
extension WorkspaceSessionController {
    static let vimKey = "markdown.vim"

    var isVimEnabled: Bool { UserDefaults.standard.bool(forKey: Self.vimKey) }

    private var isPaletteOpen: Bool {
        shortcutGuideEntries != nil || isEntryPanelOpen || isWorkspaceContentSearchPresented
            || isTabSwitcherPresented || isWorkspaceSwitcherPresented || isWorkspaceAutoOpenActive
            || renamingSidebarPath != nil || pendingSidebarDraft != nil
    }

    /// Returns the event to carry on with, which can be an arrow key in place of a letter, or nil once handled.
    func handleVimKey(_ event: NSEvent, in window: NSWindow) -> NSEvent? {
        // Globe-Control letters are macOS's window shortcuts, such as Fill, not Vim's ⌃F. Arrow keys always
        // carry the Globe flag, so only letters are told apart by it.
        if event.modifierFlags.isSuperset(of: [.function, .control]), event.specialKey == nil { return event }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        guard isVimEnabled, window.attachedSheet == nil, !isPaletteOpen,
              !modifiers.contains(.command),
              !MarkdownEditorController.isTyping(in: window.firstResponder) else {
            pendingVimPrefix = nil
            return event
        }
        let key = event.charactersIgnoringModifiers ?? ""
        if pendingVimPrefix == "w" {
            pendingVimPrefix = nil
            runVimPaneCommand(key, in: window)
            return nil
        }
        if modifiers == .control, key == "w" {
            pendingVimPrefix = "w"
            return nil
        }
        if isSidebarFocused {
            guard modifiers.isEmpty else { return event }
            if pendingVimPrefix == "g" {
                pendingVimPrefix = nil
                if key == "g" { pressSidebarKey(.top) }
                return nil
            }
            switch key {
            case "j", Self.arrow(NSDownArrowFunctionKey): pressSidebarKey(.down)
            case "k", Self.arrow(NSUpArrowFunctionKey): pressSidebarKey(.up)
            case "h", Self.arrow(NSLeftArrowFunctionKey): pressSidebarKey(.collapse)
            case "l", Self.arrow(NSRightArrowFunctionKey): pressSidebarKey(.expand)
            case "\r", "o": pressSidebarKey(.open)
            case "G": pressSidebarKey(.bottom)
            case "g": pendingVimPrefix = "g"
            case "\u{1B}": focusDocument()
            default: return event
            }
            return nil
        }

        let responder = window.firstResponder
        if MarkdownEditorController.runsVim(in: responder) { return event }
        if let text = responder as? NSTextView, text.isEditable { return event }
        if (responder as? InteractivePDFView)?.handlesTextBoxKeyboardEvents == true || responder is NSControl { return event }
        // After a tab switch the keyboard is nowhere. Hand it to the text, which then gets this key.
        if responder === window, key != "\u{1B}", let view = activeMarkdownController?.vimTextView, view.window === window,
           MarkdownEditorController.runsVim(in: view) {
            pendingVimPrefix = nil
            window.makeFirstResponder(view)
            return event
        }
        return scrollDocument(key, modifiers, event, in: window)
    }

    // MARK: - Documents without a cursor

    /// `12G` is typed in three keys, so the count and a first `g` wait in `pendingVimPrefix`.
    private func scrollDocument(_ key: String, _ modifiers: NSEvent.ModifierFlags, _ event: NSEvent, in window: NSWindow) -> NSEvent? {
        guard let tab = activeTab, [.pdf, .epub, .image, .markdown, .text, .rtf, .json, .graph].contains(tab.kind) else {
            pendingVimPrefix = nil
            return event
        }
        let typed = pendingVimPrefix ?? ""
        pendingVimPrefix = nil
        let count = Int(typed.filter(\.isNumber))
        if modifiers == .control, tab.kind != .graph {
            switch key {
            case "d": scroll(byScreens: 0.5, tab, event, in: window)
            case "u": scroll(byScreens: -0.5, tab, event, in: window)
            case "f": scroll(byScreens: 1, tab, event, in: window)
            case "b": scroll(byScreens: -1, tab, event, in: window)
            default: return event
            }
            return nil
        }
        guard modifiers.isEmpty else { return event }
        if typed.hasSuffix("g") {
            if key == "g" { scroll(toEnd: false, count, tab, event, in: window) }
            return nil
        }
        switch key {
        case "j", "k", "h", "l":
            return step(key, count ?? 1, tab, event, in: window)
        case "g" where tab.kind != .graph:
            pendingVimPrefix = typed + "g"
        case "G" where tab.kind != .graph:
            scroll(toEnd: true, count, tab, event, in: window)
        case "/" where tab.kind != .graph && tab.kind != .epub:
            openFind()
        case "n" where isFindPresented:
            findNext()
        case "N" where isFindPresented:
            findPrevious()
        case "1"..."9" where key.count == 1 && tab.kind != .graph, "0" where count != nil:
            // Enough for any page number, and too short to overflow.
            pendingVimPrefix = String((typed + key).prefix(6))
        default:
            return event
        }
        return nil
    }

    private func step(_ key: String, _ count: Int, _ tab: TabState, _ event: NSEvent, in window: NSWindow) -> NSEvent? {
        let isVertical = key == "j" || key == "k", sign: CGFloat = key == "j" || key == "l" ? 1 : -1
        if tab.kind != .pdf, let scroll = documentScrollView(for: tab, in: window) {
            // Nothing here has a cursor to move, so the keys scroll.
            let distance = 60 * CGFloat(count) * sign
            scroll.scrollReading(by: CGSize(width: isVertical ? 0 : distance, height: isVertical ? distance : 0))
            return nil
        }
        if count > 1 {
            switch (tab.kind, isVertical) {
            case (.pdf, true):
                if pdfDisplayMode(for: tab).readingLayout(for: tab.zoomMode).isContinuous {
                    documentScrollView(for: tab, in: window)?.scrollReading(by: CGSize(width: 0, height: 60 * CGFloat(count) * sign))
                } else {
                    stepPDFPage(by: count * Int(sign))
                }
                return nil
            case (.pdf, false): stepPDFPage(by: count * Int(sign)); return nil
            case (.epub, false): stepEPUBChapter(by: count * Int(sign)); return nil
            default: break
            }
        }
        // Every other document already scrolls and turns pages with the arrow keys.
        let arrow: (key: Int, code: UInt16) = switch key {
        case "j": (NSDownArrowFunctionKey, 125)
        case "k": (NSUpArrowFunctionKey, 126)
        case "h": (NSLeftArrowFunctionKey, 123)
        default: (NSRightArrowFunctionKey, 124)
        }
        let press = Self.functionKey(arrow.key, arrow.code, like: event)
        if let press { for _ in 1..<min(count, 100) { window.sendEvent(press) } }
        return press ?? event
    }

    private func scroll(byScreens screens: CGFloat, _ tab: TabState, _ event: NSEvent, in window: NSWindow) {
        if tab.kind == .epub {
            // The book's page answers these keys itself. With ⌥ they move half a screen.
            let key = screens > 0 ? (NSPageDownFunctionKey, UInt16(121)) : (NSPageUpFunctionKey, UInt16(116))
            if let press = Self.functionKey(key.0, key.1, like: event, abs(screens) < 1 ? .option : []) { window.sendEvent(press) }
            return
        }
        guard let scroll = documentScrollView(for: tab, in: window) else { return }
        let clip = scroll.contentView
        // A line or two stays on screen, so the place is easy to find again.
        let height = max(60, clip.bounds.height - clip.contentInsets.top - 40)
        if !scroll.scrollReading(by: CGSize(width: 0, height: height * screens)), tab.kind == .pdf {
            stepPDFPage(by: screens > 0 ? 1 : -1)
        }
    }

    private func scroll(toEnd: Bool, _ count: Int?, _ tab: TabState, _ event: NSEvent, in window: NSWindow) {
        if tab.kind == .epub {
            let key = toEnd ? (NSEndFunctionKey, UInt16(119)) : (NSHomeFunctionKey, UInt16(115))
            if let press = Self.functionKey(key.0, key.1, like: event) { window.sendEvent(press) }
            return
        }
        if let (pdf, document) = activePDFDocument(), tab.kind == .pdf {
            let page = min(max(0, count.map { $0 - 1 } ?? (toEnd ? document.pageCount - 1 : 0)), document.pageCount - 1)
            if pdf.pdfPageIndex != page {
                goToPDFPage(page)
                return
            }
            if count != nil, let target = document.page(at: page) {
                registeredPDFView(for: tab.id)?.go(to: target)
                return
            }
        }
        documentScrollView(for: tab, in: window)?
            .scrollReading(by: CGSize(width: 0, height: toEnd ? CGFloat(10_000_000) : -10_000_000))
    }

    private func documentScrollView(for tab: TabState, in window: NSWindow) -> NSScrollView? {
        switch tab.kind {
        case .pdf: registeredPDFView(for: tab.id)?.documentView?.enclosingScrollView
        case .image: window.contentView.flatMap { DocumentImageView.find(tab.fileURL, in: $0) }?.enclosingScrollView
        default: activeMarkdownController?.textView?.enclosingScrollView
        }
    }

    private static func functionKey(_ key: Int, _ code: UInt16, like event: NSEvent, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown, location: event.locationInWindow, modifierFlags: modifiers.union([.numericPad, .function]),
            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
            characters: arrow(key), charactersIgnoringModifiers: arrow(key), isARepeat: event.isARepeat, keyCode: code
        )
    }

    private static func arrow(_ key: Int) -> String { String(UnicodeScalar(UInt16(key))!) }

    private func runVimPaneCommand(_ key: String, in window: NSWindow) {
        switch key {
        case "h", Self.arrow(NSLeftArrowFunctionKey): moveVimFocus(.left)
        case "l", Self.arrow(NSRightArrowFunctionKey): moveVimFocus(.right)
        case "j", Self.arrow(NSDownArrowFunctionKey): moveVimFocus(.down)
        case "k", Self.arrow(NSUpArrowFunctionKey): break
        case "w": moveVimFocus(.next)
        case "W": moveVimFocus(.previous)
        case "v", "s": splitFocusedPane()
        case "c", "q": if panes.count > 1 { closeSplitPane(uiState.focusedPaneID ?? workspace.id); focusDocument() }
        case "o": if let group = activeTab?.splitGroupID { breakSplitGroup(group) }
        case "=": if let group = activeTab?.splitGroupID { equalizeSplitPaneSizes(in: group) }
        default: break
        }
    }

    /// Moves between the left pane, the split panes and the terminal, in the order they are on screen.
    func moveVimFocus(_ direction: VimPaneDirection) {
        let panes = panes.compactMap(\.tabID)
        let hasSidebar = hidesChrome ? leftSidebarOverlay.isVisible : uiState.isLeftSidebarVisible
        if direction == .down {
            if isTerminalVisible { focusTerminal() }
            return
        }
        // The left pane is the place before the first document.
        let places: [UUID?] = (hasSidebar ? [nil] : []) + panes
        guard !places.isEmpty else { return }
        let current = isSidebarFocused ? 0 : places.firstIndex(of: uiState.focusedPaneID) ?? 0
        if direction == .right, current == places.count - 1, rightIslandShowsTerminal, isRightIslandOpen {
            focusTerminal()
            return
        }
        let target: Int = switch direction {
        case .left: max(0, current - 1)
        case .right: min(places.count - 1, current + 1)
        case .next: (current + 1) % places.count
        case .previous: (current + places.count - 1) % places.count
        case .down: current
        }
        guard target != current || direction == .left || direction == .right else { return }
        if let pane = places[target] {
            focusDocument(pane)
        } else {
            focusSidebar()
        }
    }

    // MARK: - Focus

    /// Gives the keyboard to the left pane.
    func focusSidebar() {
        if hidesChrome { leftSidebarOverlay = .pinned }
        coordinator.window(forSession: self)?.makeFirstResponder(nil)
        isSidebarFocused = true
        isSidebarInteractionActive = true
        guard visibleSidebarSpace == .directory else { return }
        let rows = visibleSidebarNodePaths()
        if lastSelectedSidebarPath.map({ rows.contains($0) && selectedSidebarPaths.contains($0) }) != true {
            let start = activeSidebarPath.flatMap { rows.contains($0) ? $0 : nil } ?? rows.first
            if let start { selectSidebarPaths([start]) }
        }
        revealScrollTargetPath = lastSelectedSidebarPath
    }

    /// Gives the keyboard to a document, by default the one in front.
    func focusDocument(_ tabID: UUID? = nil) {
        guard let tabID = tabID ?? activeTab?.id, let tab = tabs.first(where: { $0.id == tabID }) else {
            isSidebarFocused = false
            return
        }
        let window = coordinator.window(forSession: self)
        // A PDF or book takes the keyboard by itself once no text field holds it.
        window?.makeFirstResponder(nil)
        isSidebarFocused = false
        focusPane(tabID)
        guard let window else { return }
        Task { [weak self] in
            // A pane that was parked or behind another tab still has to appear.
            for _ in 0..<20 {
                guard let self, activeTab?.id == tabID, !isSidebarFocused else { return }
                let controller = tab.kind.isEditableText ? markdownController(for: tabID) : nil
                let view: NSView? = tab.kind.isEditableText
                    ? controller?.textView ?? controller?.vimTextView
                    : registeredPDFView(for: tabID)
                if let view, view.window === window {
                    window.makeFirstResponder(view)
                    return
                }
                if !tab.kind.isEditableText, tab.kind != .pdf { return }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    // MARK: - Lists in the left pane

    func pressSidebarKey(_ key: SidebarKey) {
        switch visibleSidebarSpace {
        case .directory: moveThroughFolders(key)
        case .verticalTabs: moveThroughTabs(key)
        case .pdfPages:
            switch key {
            case .down, .expand: stepPDFPage(by: 1)
            case .up, .collapse: stepPDFPage(by: -1)
            case .top: goToPDFPage(0)
            case .bottom: goToPDFPage(.max)
            case .open: focusDocument()
            }
        // These lists know their own rows.
        case .outline, .notes: sidebarKeyPress = SidebarKeyPress(key: key)
        case nil: break
        }
    }

    private func moveThroughTabs(_ key: SidebarKey) {
        guard !tabs.isEmpty else { return }
        let current = activeTabIndex ?? 0
        let target: Int
        switch key {
        case .down: target = min(tabs.count - 1, current + 1)
        case .up: target = max(0, current - 1)
        case .top: target = 0
        case .bottom: target = tabs.count - 1
        case .open, .expand: focusDocument(); return
        case .collapse: return
        }
        guard target != current else { return }
        selectTab(tabs[target].id)
        isSidebarFocused = true
    }

    private func moveThroughFolders(_ key: SidebarKey) {
        let rows = visibleSidebarRows()
        guard !rows.isEmpty else { return }
        func select(_ path: String) {
            selectSidebarPaths([path])
            revealScrollTargetPath = path
        }
        let selected = lastSelectedSidebarPath.flatMap { selectedSidebarPaths.contains($0) ? $0 : nil }
        if let next = SidebarKey.step(key, from: selected, in: rows.map(\.id)) {
            select(next)
            return
        }
        guard let index = rows.firstIndex(where: { $0.id == selected }) else { return }
        let row = rows[index]
        switch key {
        case .collapse:
            if row.node.isDirectory, isFolderExpanded(row.node.url), uiState.activeTagFilter == nil {
                setFolderExpanded(false, at: row.node.url)
            } else if let parent = rows[..<index].lastIndex(where: { $0.depth < row.depth }) {
                select(rows[parent].id)
            }
        case .expand, .open:
            if row.node.isDirectory {
                if !isFolderExpanded(row.node.url) {
                    setFolderExpanded(true, at: row.node.url)
                } else if key == .open, uiState.activeTagFilter == nil {
                    setFolderExpanded(false, at: row.node.url)
                } else if key == .expand, !row.node.children.isEmpty {
                    select(rows[index + 1].id)
                }
            } else if row.node.canOpen {
                openFile(row.node.url, inNewTab: false)
                focusDocument()
            } else {
                showStatus("Preview++ can’t open this file type")
            }
        case .down, .up, .top, .bottom: break
        }
    }
}

extension NSScrollView {
    /// Scrolls the document by a distance, stopping at its ends. Returns false when it was already there.
    @discardableResult
    func scrollReading(by distance: CGSize) -> Bool {
        let clip = contentView, start = clip.bounds
        let y = clip.isFlipped ? distance.height : -distance.height
        let target = clip.constrainBoundsRect(start.offsetBy(dx: distance.width, dy: y)).origin
        guard abs(target.x - start.minX) > 0.5 || abs(target.y - start.minY) > 0.5 else { return false }
        clip.scroll(to: target)
        reflectScrolledClipView(clip)
        return true
    }
}
