import AppKit
import Observation
import PreviewCore
import PreviewTerminal

/// Where the terminal is docked.
enum TerminalPlacement: String {
    case bottom, right

    /// The order menus list them in.
    static let choices: [Self] = [.right, .bottom]

    var title: String { self == .right ? "Dock on the Right" : "Dock at the Bottom" }
    var shortcut: String { self == .right ? "⌥⌘J" : "⌘J" }
    var symbolName: String { self == .right ? "rectangle.trailingthird.inset.filled" : "rectangle.bottomthird.inset.filled" }

    /// Where letting go of the dragged terminal would put it. `nil` leaves it where it is.
    static func dropTarget(
        from current: Self, start: CGPoint, at point: CGPoint, in size: CGSize, rightWidth: CGFloat
    ) -> Self? {
        // The header of the bottom panel already reaches into the right side, so a small slip moves nothing.
        guard hypot(point.x - start.x, point.y - start.y) >= 40 else { return nil }
        switch current {
        case .bottom: return point.x >= size.width - min(rightWidth, size.width / 4) ? .right : nil
        case .right: return point.x < size.width - rightWidth && point.y > size.height / 2 ? .bottom : nil
        }
    }
}

/// The shells of one window and the panel that shows them.
@MainActor
@Observable
final class TerminalPanelModel {
    struct Item: Identifiable {
        let session: TerminalSession
        /// A window can move between workspaces. Each keeps its own shells, and they keep running meanwhile.
        let workspaceID: UUID
        let directory: URL
        var id: UUID { session.id }
    }

    static let heightKey = "terminal.height"
    static let minimumHeight: CGFloat = 120

    static let placementKey = "terminal.placement"
    static let widthKey = "terminal.width"
    static let minimumWidth: CGFloat = 240

    struct Drag {
        var location: CGPoint
        var target: TerminalPlacement?
    }

    /// The terminal is chosen. On the right it shares the island with the tools, which can also be closed.
    var isVisible = false
    var placement = UserDefaults.standard.string(forKey: placementKey).flatMap(TerminalPlacement.init) ?? .bottom
    /// Set while the terminal is dragged to another side.
    var drag: Drag?
    /// Its own width, because a terminal needs more room than the tools.
    var width: CGFloat = {
        let stored = UserDefaults.standard.double(forKey: widthKey)
        return stored >= minimumWidth ? stored : 420
    }()
    var height: CGFloat = {
        let stored = UserDefaults.standard.double(forKey: heightKey)
        return stored >= minimumHeight ? stored : 260
    }()
    /// The height it has in this window, which can be too short for the chosen one.
    var shownHeight: CGFloat = 0
    var items: [Item] = []
    /// The terminal in front, per workspace.
    var activeIDs: [UUID: UUID] = [:]
    @ObservationIgnored var view: TerminalView?
    @ObservationIgnored weak var previousResponder: NSView?
}

extension WorkspaceSessionController {
    var terminals: [TerminalPanelModel.Item] {
        terminalPanel.items.filter { $0.workspaceID == uiState.workspaceID }
    }

    var activeTerminal: TerminalPanelModel.Item? {
        let all = terminals
        return all.first { $0.id == terminalPanel.activeIDs[uiState.workspaceID] } ?? all.last
    }

    /// Shells start in the workspace folder, or beside the open file when the window has no workspace.
    var terminalDirectory: URL {
        if let root = workspace.rootURL { return root }
        if let tab = activeTab, !tab.isUntitled, tab.kind != .graph { return tab.fileURL.deletingLastPathComponent() }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// The folder in the app that holds the `ppp` tool, so shells and coding agents can always call it.
    static var commandLineToolDirectory: URL? {
        guard let folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent(),
              FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent("ppp").path) else { return nil }
        return folder
    }

    /// The width a terminal on the right gets: up to half the window, leaving the document's toolbar room.
    func rightTerminalWidth(_ width: CGFloat, in windowWidth: CGFloat) -> CGFloat {
        let left = !isFullScreen && uiState.isLeftSidebarVisible ? CGFloat(uiState.leftSidebarWidth) : 0
        let most = min(floor(windowWidth / 2), windowWidth - left - 460)
        return min(max(TerminalPanelModel.minimumWidth, width), max(TerminalPanelModel.minimumWidth, most))
    }

    /// The shortcut of one side: brings the terminal there from wherever it is, or hides it when it already is there.
    func toggleTerminal(at placement: TerminalPlacement) {
        if terminalPanel.placement == placement { toggleTerminal() } else { moveTerminal(to: placement) }
    }

    var isBottomTerminalVisible: Bool { terminalPanel.isVisible && terminalPanel.placement == .bottom }

    /// The right island holds the terminal rather than the tools. A workspace without shells falls back to the tools.
    var rightIslandShowsTerminal: Bool {
        terminalPanel.isVisible && terminalPanel.placement == .right && !terminals.isEmpty
    }

    public var isTerminalVisible: Bool {
        isBottomTerminalVisible || (rightIslandShowsTerminal && isRightIslandOpen)
    }

    public func toggleTerminal() {
        if isTerminalVisible { hideTerminal() } else { showTerminal() }
    }

    /// Docks the terminal on another side, where it stays for every later window and launch.
    func moveTerminal(to placement: TerminalPlacement) {
        guard terminalPanel.placement != placement else { return }
        terminalPanel.placement = placement
        UserDefaults.standard.set(placement.rawValue, forKey: TerminalPanelModel.placementKey)
        showTerminal()
    }

    func showTerminal() {
        let responder = coordinator.window(forSession: self)?.firstResponder as? NSView
        if let responder, !(responder is TerminalView) { terminalPanel.previousResponder = responder }
        if terminals.isEmpty { addTerminal() }
        terminalPanel.isVisible = true
        if terminalPanel.placement == .right { setRightIslandOpen(true) }
        focusTerminal()
    }

    func hideTerminal() {
        if terminalPanel.isVisible, terminalPanel.placement == .right { setRightIslandOpen(false) }
        terminalPanel.isVisible = false
        returnFocusFromTerminal()
    }

    func returnFocusFromTerminal() {
        guard let view = terminalPanel.view, let window = view.window, window.firstResponder === view else { return }
        let previous = terminalPanel.previousResponder
        window.makeFirstResponder(previous?.window === window ? previous : nil)
    }

    /// A fresh shell, opening the panel if it is hidden.
    func openTerminalTab() {
        if !terminals.isEmpty { addTerminal() }
        showTerminal()
    }

    @discardableResult
    func addTerminal() -> TerminalSession {
        let directory = terminalDirectory
        let session = TerminalSession(directory: directory, toolDirectory: Self.commandLineToolDirectory)
        let item = TerminalPanelModel.Item(session: session, workspaceID: uiState.workspaceID, directory: directory)
        session.onExit = { [weak self, id = session.id] in self?.removeTerminal(id) }
        terminalPanel.items.append(item)
        selectTerminal(session.id)
        return session
    }

    func selectTerminal(_ id: UUID) {
        terminalPanel.activeIDs[uiState.workspaceID] = id
        showActiveTerminal()
        focusTerminal()
    }

    /// Points the one terminal view at whichever shell is in front.
    @discardableResult
    func showActiveTerminal() -> TerminalView? {
        guard let item = activeTerminal else { return nil }
        let view = terminalPanel.view ?? TerminalView(session: item.session)
        view.show(item.session)
        view.startDirectory = item.directory.path
        view.onCloseRequest = { [weak self] in
            guard let self, let active = activeTerminal else { return }
            closeTerminal(active.id)
        }
        view.menuChoices = { [weak self] in
            TerminalPlacement.choices.map { place in
                .init(title: place.title, symbol: place.symbolName, isOn: self?.terminalPanel.placement == place) {
                    self?.moveTerminal(to: place)
                }
            }
        }
        view.onOpenFile = { [weak self] url in
            guard let self else { return }
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                openFile(url, inNewTab: true)
            }
        }
        terminalPanel.view = view
        return view
    }

    func focusTerminal() {
        isSidebarFocused = false
        // The panel may still have to be added to the window.
        DispatchQueue.main.async { [weak self] in
            guard let self, terminalPanel.isVisible, let view = terminalPanel.view else { return }
            view.window?.makeFirstResponder(view)
        }
    }

    /// Closes a shell. Asks first when something is still running in it.
    func closeTerminal(_ id: UUID) {
        guard let item = terminalPanel.items.first(where: { $0.id == id }) else { return }
        if let command = item.session.runningCommand, canPresentAlerts {
            let alert = NSAlert()
            alert.messageText = "Stop “\(command)”?"
            alert.informativeText = "It is still running in this terminal. Closing the terminal stops it."
            alert.addButton(withTitle: "Stop and Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        removeTerminal(id)
    }

    private func removeTerminal(_ id: UUID) {
        guard let index = terminalPanel.items.firstIndex(where: { $0.id == id }) else { return }
        let item = terminalPanel.items.remove(at: index)
        item.session.onExit = nil
        item.session.terminate()
        guard item.workspaceID == uiState.workspaceID else { return }
        if let next = terminals.last {
            if terminalPanel.activeIDs[uiState.workspaceID] == id { selectTerminal(next.id) }
        } else {
            hideTerminal()
            terminalPanel.view = nil
        }
    }

    func closeAllTerminals() {
        for item in terminalPanel.items {
            item.session.onExit = nil
            item.session.terminate()
        }
        terminalPanel.items = []
        terminalPanel.isVisible = false
        terminalPanel.view = nil
    }
}
