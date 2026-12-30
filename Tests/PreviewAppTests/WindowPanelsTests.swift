import AppKit
import BackgroundTestWindows
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
import PreviewPDF
import PreviewTerminal
import SwiftUI
import XCTest

/// The terminal panel, Picture in Picture and the PDF view button.
@MainActor
final class WindowPanelsTests: XCTestCase {
    private var folder: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!

    private var storedPlacement: String?

    override func setUp() async throws {
        storedPlacement = UserDefaults.standard.string(forKey: TerminalPanelModel.placementKey)
        UserDefaults.standard.removeObject(forKey: TerminalPanelModel.placementKey)
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Panels-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# Note\n\nSome #idea here".utf8).write(to: folder.appendingPathComponent("Note.md"))
        try Data("plain".utf8).write(to: folder.appendingPathComponent("Log.txt"))
        let pdf = PDFDocument()
        pdf.insert(PDFPage(), at: 0)
        pdf.insert(PDFPage(), at: 1)
        pdf.write(to: folder.appendingPathComponent("Paper.pdf"))
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Panels", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        coordinator = AppCoordinator(store: store)
        session = coordinator.session(for: workspace.id)
    }

    override func tearDown() async throws {
        session.closeAllPictures()
        session.closeAllTerminals()
        UserDefaults.standard.set(storedPlacement, forKey: TerminalPanelModel.placementKey)
        try? FileManager.default.removeItem(at: folder)
    }

    private func open(_ name: String) {
        session.openFile(folder.appendingPathComponent(name), inNewTab: true, allowOutsideWorkspacePrompt: false)
    }

    func testTerminalStartsInTheWorkspaceAndKeepsRunningWhileHidden() throws {
        XCTAssertFalse(session.isTerminalVisible)
        session.toggleTerminal()
        XCTAssertTrue(session.isTerminalVisible)
        XCTAssertEqual(session.terminals.count, 1)
        XCTAssertEqual(session.terminals.first?.directory.path, folder.path)
        let first = try XCTUnwrap(session.activeTerminal?.id)
        session.toggleTerminal()
        XCTAssertFalse(session.isTerminalVisible)
        session.toggleTerminal()
        XCTAssertEqual(session.activeTerminal?.id, first)
    }

    func testNewTerminalTabOpensThePanelOnceAndThenAddsShells() {
        session.openTerminalTab()
        XCTAssertTrue(session.isTerminalVisible)
        XCTAssertEqual(session.terminals.count, 1)
        session.openTerminalTab()
        XCTAssertEqual(session.terminals.count, 2)
        XCTAssertEqual(session.activeTerminal?.id, session.terminals.last?.id)
        session.closeAllTerminals()
        XCTAssertTrue(session.terminals.isEmpty)
    }

    func testMovedTerminalKeepsItsShellAndItsPlace() throws {
        session.uiState.isRightInspectorVisible = false
        session.showTerminal()
        let shell = try XCTUnwrap(session.activeTerminal?.id)
        session.moveTerminal(to: .right)
        XCTAssertEqual(session.activeTerminal?.id, shell)
        XCTAssertTrue(session.isTerminalVisible)
        XCTAssertFalse(session.isBottomTerminalVisible)
        XCTAssertTrue(session.uiState.isRightInspectorVisible)
        XCTAssertEqual(TerminalPanelModel().placement, .right, "new windows and launches start there")
        session.moveTerminal(to: .bottom)
        XCTAssertTrue(session.isBottomTerminalVisible)
        XCTAssertEqual(TerminalPanelModel().placement, .bottom)
    }

    func testRightClickingTheTerminalChoosesItsPlace() throws {
        session.showTerminal()
        let view = try XCTUnwrap(session.showActiveTerminal())
        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        for place in [TerminalPlacement.right, .bottom] {
            let menu = try XCTUnwrap(view.menu(for: click))
            let item = try XCTUnwrap(menu.items.first { $0.title == place.title })
            XCTAssertEqual(item.state, .off)
            menu.performActionForItem(at: menu.index(of: item))
            XCTAssertEqual(session.terminalPanel.placement, place)
            XCTAssertTrue(session.isTerminalVisible)
            XCTAssertEqual(view.menu(for: click)?.items.first { $0.title == place.title }?.state, .on)
        }
    }

    func testRightIslandSwitchesBetweenToolsAndTerminal() {
        for isFullScreen in [false, true] {
            session.closeAllTerminals()
            session.isFullScreen = isFullScreen
            session.setRightIslandOpen(false)
            session.terminalPanel.placement = .right

            session.toggleTerminal()
            XCTAssertTrue(session.isTerminalVisible)
            session.toggleTools()
            XCTAssertTrue(session.areToolsVisible)
            XCTAssertFalse(session.isTerminalVisible)
            session.toggleTerminal()
            XCTAssertTrue(session.isTerminalVisible)

            // The island comes back with the terminal it was closed with.
            session.toggleRightInspector()
            XCTAssertFalse(session.isRightIslandOpen)
            XCTAssertFalse(session.isTerminalVisible)
            session.toggleRightInspector()
            XCTAssertTrue(session.isTerminalVisible)

            // Hiding the terminal itself leaves the island to the tools.
            session.toggleTerminal()
            XCTAssertFalse(session.isRightIslandOpen)
            session.toggleRightInspector()
            XCTAssertTrue(session.areToolsVisible)
            XCTAssertEqual(session.terminals.count, 1)
        }
        session.isFullScreen = false
    }

    func testEachSideHasItsOwnShortcut() throws {
        session.uiState.isRightInspectorVisible = false
        session.toggleTerminal(at: .right)
        XCTAssertTrue(session.rightIslandShowsTerminal)
        let shell = try XCTUnwrap(session.activeTerminal?.id)

        // ⌘J brings it down, and the island goes back to the tools.
        session.toggleTerminal(at: .bottom)
        XCTAssertTrue(session.isBottomTerminalVisible)
        XCTAssertTrue(session.areToolsVisible)
        XCTAssertEqual(TerminalPanelModel().placement, .bottom)

        session.toggleTerminal(at: .right)
        XCTAssertTrue(session.isTerminalVisible)
        XCTAssertFalse(session.isBottomTerminalVisible)
        XCTAssertEqual(TerminalPanelModel().placement, .right)
        session.toggleTerminal(at: .right)
        XCTAssertFalse(session.isTerminalVisible)
        XCTAssertFalse(session.isRightIslandOpen)

        // From hidden on the right, ⌘J opens it at the bottom and leaves the closed island closed.
        session.toggleTerminal(at: .bottom)
        XCTAssertTrue(session.isBottomTerminalVisible)
        XCTAssertFalse(session.isRightIslandOpen)
        session.toggleTerminal(at: .bottom)
        XCTAssertFalse(session.isTerminalVisible)
        XCTAssertEqual(session.terminals.map(\.id), [shell])
    }

    func testFocusedTerminalLeavesItsShortcutsToTheMenu() throws {
        session.showTerminal()
        let view = try XCTUnwrap(session.showActiveTerminal())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: true)
        window.contentView?.addSubview(view)
        XCTAssertTrue(window.makeFirstResponder(view))
        for modifiers in [NSEvent.ModifierFlags.command, [.command, .option]] {
            let press = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "j", charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38
            ))
            XCTAssertFalse(view.performKeyEquivalent(with: press))
        }
    }

    func testClosingTheLastShellLeavesOpenToolsAlone() throws {
        session.terminalPanel.placement = .right
        session.toggleTerminal()
        session.toggleTools()
        session.closeTerminal(try XCTUnwrap(session.activeTerminal?.id))
        XCTAssertTrue(session.areToolsVisible)
        session.toggleTerminal()
        session.closeTerminal(try XCTUnwrap(session.activeTerminal?.id))
        XCTAssertFalse(session.isRightIslandOpen)
    }

    func testTerminalOnTheRightLeavesTheDocumentRoom() {
        session.uiState.isLeftSidebarVisible = true
        session.uiState.leftSidebarWidth = 240
        XCTAssertEqual(session.rightTerminalWidth(420, in: 1400), 420)
        XCTAssertEqual(session.rightTerminalWidth(2000, in: 1600), 800)
        XCTAssertEqual(session.rightTerminalWidth(420, in: 1000), 300)
        XCTAssertEqual(session.rightTerminalWidth(420, in: 800), TerminalPanelModel.minimumWidth)
    }

    func testTerminalDropTargets() {
        let size = CGSize(width: 1200, height: 800)
        func target(_ from: TerminalPlacement, _ start: CGPoint, _ end: CGPoint) -> TerminalPlacement? {
            .dropTarget(from: from, start: start, at: end, in: size, rightWidth: 420)
        }
        let header = CGPoint(x: 600, y: 550)
        XCTAssertEqual(target(.bottom, header, CGPoint(x: 1100, y: 300)), .right)
        XCTAssertNil(target(.bottom, header, CGPoint(x: 700, y: 300)))
        XCTAssertNil(target(.bottom, CGPoint(x: 1100, y: 550), CGPoint(x: 1110, y: 545)), "a slip moves nothing")
        let right = CGPoint(x: 900, y: 60)
        XCTAssertEqual(target(.right, right, CGPoint(x: 500, y: 700)), .bottom)
        XCTAssertNil(target(.right, right, CGPoint(x: 500, y: 200)))
        XCTAssertNil(target(.right, right, CGPoint(x: 1000, y: 700)))
    }

    func testOnlyTheCurrentPlaceHoldsTheTerminalView() throws {
        session.showTerminal()
        let view = try XCTUnwrap(session.showActiveTerminal())
        let first = NSHostingView(rootView: TerminalSurface(view: view))
        first.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        first.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.isDescendant(of: first))
        let second = NSHostingView(rootView: TerminalSurface(view: view))
        second.frame = NSRect(x: 0, y: 0, width: 300, height: 500)
        second.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.isDescendant(of: second))
        first.rootView = TerminalSurface(view: view, isCurrent: false)
        first.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.isDescendant(of: second))
        XCTAssertEqual(view.frame.size, second.frame.size)
    }

    func testPictureStaysOpenAfterItsTabClosesAndTogglesOff() throws {
        open("Note.md")
        open("Log.txt")
        let log = try XCTUnwrap(session.activeTab)
        XCTAssertTrue(session.canShowPictureInPicture)
        session.togglePictureInPicture()
        XCTAssertEqual(session.pictures.count, 1)
        let window = try XCTUnwrap(session.activePicture?.window)
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertEqual(requestedWindowLevel(window), .floating)
        session.selectTab(session.tabs[0].id)
        XCTAssertFalse(session.isActiveDocumentInPicture)
        session.closeTab(log.id)
        XCTAssertEqual(session.pictures.map(\.text), ["plain"])
        session.togglePictureInPicture()
        XCTAssertEqual(session.pictures.count, 2)
        session.togglePictureInPicture()
        XCTAssertEqual(session.pictures.count, 1)
    }

    func testCopyWithSourceIsOffWhileAPictureHasTheKeyboard() throws {
        try Data().write(to: folder.appendingPathComponent("Book.epub"))
        open("Log.txt")
        session.togglePictureInPicture()
        let picture = try XCTUnwrap(session.pictures.first)
        let book = TabState(workspaceID: session.workspace.id, filePath: folder.appendingPathComponent("Book.epub").path)
        session.tabs.append(book)
        session.selectTab(book.id)
        XCTAssertTrue(session.canCopyWithSource)

        let note = Notification(name: NSWindow.didBecomeKeyNotification)
        picture.windowDidBecomeKey(note)
        XCTAssertFalse(session.canCopyWithSource)
        picture.windowDidResignKey(note)
        XCTAssertTrue(session.canCopyWithSource)

        picture.windowDidBecomeKey(note)
        session.closePicture(picture.id)
        XCTAssertTrue(session.canCopyWithSource, "closing the picture gives the command back")
    }

    func testOpenBackgroundTabInPictureWithoutSwitchingActiveTab() throws {
        open("Note.md")
        open("Log.txt")
        let note = session.tabs[0]
        let log = session.tabs[1]
        XCTAssertEqual(session.activeTab?.id, log.id)
        XCTAssertTrue(session.canShowPictureInPicture(for: note.id))
        XCTAssertFalse(session.isTabInPicture(note.id))

        session.togglePictureInPicture(for: note.id)
        XCTAssertEqual(session.activeTab?.id, log.id)
        XCTAssertTrue(session.isTabInPicture(note.id))
        XCTAssertFalse(session.isTabInPicture(log.id))
        XCTAssertEqual(session.pictures.count, 1)
        XCTAssertEqual(session.pictures.first?.tab.id, note.id)

        session.togglePictureInPicture(for: note.id)
        XCTAssertFalse(session.isTabInPicture(note.id))
        XCTAssertTrue(session.pictures.isEmpty)
    }

    func testOpenUnopenedSidebarFileInPictureAndToggleOff() throws {
        open("Note.md")
        let note = try XCTUnwrap(session.activeTab)
        let logURL = folder.appendingPathComponent("Log.txt")

        XCTAssertTrue(session.canShowPictureInPicture(for: logURL))
        XCTAssertFalse(session.isFileInPicture(logURL))

        session.togglePictureInPicture(for: logURL)
        XCTAssertEqual(session.activeTab?.id, note.id)
        XCTAssertTrue(session.isFileInPicture(logURL))
        XCTAssertEqual(session.pictures.count, 1)

        session.togglePictureInPicture(for: logURL)
        XCTAssertFalse(session.isFileInPicture(logURL))
        XCTAssertTrue(session.pictures.isEmpty)
    }

    func testChangeViewVisitsEveryPDFLayoutAndReturns() {
        open("Paper.pdf")
        let start = session.pdfDisplayMode
        var seen: [PDFDisplayMode] = []
        for _ in 0..<4 { session.cyclePDFDisplayMode(by: 1); seen.append(session.pdfDisplayMode) }
        XCTAssertEqual(Set(seen.map(\.rawValue)).count, 4)
        XCTAssertEqual(session.pdfDisplayMode, start)
        session.cyclePDFDisplayMode(by: -1)
        XCTAssertEqual(session.pdfDisplayMode, seen[2])
    }

    func testRightClickLayoutIsKeptByTheTabThatWasClicked() async throws {
        open("Paper.pdf")
        let paper = try XCTUnwrap(session.activeTab)
        let second = folder.appendingPathComponent("Second.pdf")
        try FileManager.default.copyItem(at: folder.appendingPathComponent("Paper.pdf"), to: second)
        open("Second.pdf")
        let other = try XCTUnwrap(session.activeTab)
        session.splitFocusedPane(withTabID: paper.id)
        session.focusPane(other.id)
        let otherLayout = session.pdfDisplayMode(for: other)

        let host = NSHostingView(rootView: WorkspaceWindowView(session: session).environment(coordinator))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_600, height: 900), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }

        func canvas() -> PDFView? {
            var pending: [NSView] = [host]
            while let view = pending.popLast() {
                if let pdf = view as? InteractivePDFView, pdf.document === session.pdfDocuments[paper.id] { return pdf }
                pending += view.subviews
            }
            return nil
        }
        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            host.layoutSubtreeIfNeeded()
        }
        // PDFKit translates the titles, so the items are found by their actions.
        func pick(_ action: String) throws {
            let view = try XCTUnwrap(canvas())
            let click = try XCTUnwrap(NSEvent.mouseEvent(
                with: .rightMouseDown, location: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            let item = try XCTUnwrap(view.menu(for: click)?.items.first { $0.action == Selector(action) })
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        }
        func layout(of tab: TabState) throws -> PDFDisplayMode {
            session.pdfDisplayMode(for: try XCTUnwrap(session.tabs.first { $0.id == tab.id }))
        }

        try await settle()
        try pick("_setDoublePage:")
        try await settle()
        session.updateTabPDFPosition(tabID: paper.id, pageIndex: 1, zoomScale: try XCTUnwrap(canvas()).scaleFactor)
        try await settle()
        XCTAssertEqual(canvas()?.displayMode, .twoUp)
        XCTAssertEqual(try layout(of: paper), .twoUp)
        XCTAssertEqual(try layout(of: other), otherLayout)

        // Fit Page shows one spread at a time, so asking for a continuous layout leaves it.
        session.updateTabZoomMode(.fitPage, for: paper.id)
        try await settle()
        try pick("_setSinglePageScrolling:")
        try await settle()
        XCTAssertEqual(canvas()?.displayMode, .singlePageContinuous)
        XCTAssertEqual(try layout(of: paper), .singlePageContinuous)
        XCTAssertEqual(session.tabs.first { $0.id == paper.id }?.zoomMode, .fitWidth)
    }

    func testOnlyOneSearchPanelIsOpen() {
        session.toggleWorkspaceContentSearch()
        XCTAssertTrue(session.isWorkspaceContentSearchPresented)
        session.focusQuickOpen()
        XCTAssertFalse(session.isWorkspaceContentSearchPresented)
        XCTAssertTrue(session.isQuickOpenPresented)
    }

    func testNewDocumentSharesTheSlotWithTheOtherPanels() {
        session.focusQuickOpen()
        session.presentNewDocumentPopup()
        XCTAssertTrue(session.isNewDocumentPanelPresented)
        XCTAssertFalse(session.isQuickOpenPresented)
        XCTAssertFalse(session.canDragWindow(at: .zero))

        session.toggleWorkspaceContentSearch()
        XCTAssertFalse(session.isNewDocumentPanelPresented)
        session.presentNewDocumentPopup()
        XCTAssertFalse(session.isWorkspaceContentSearchPresented)
        session.focusQuickOpen()
        XCTAssertFalse(session.isNewDocumentPanelPresented)
    }

    func testNewDocumentFieldTakesTheKeyboardAndCreatesOnce() async throws {
        session.presentNewDocumentPanel(.markdown, named: "Lecture 5")
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: SearchPaletteOverlay(width: NewDocumentPanel.width, onDismiss: {}) { [session = session!] in
            NewDocumentPanel(session: session)
        })
        window.layoutIfNeeded()
        for _ in 0..<50 where !(window.firstResponder is NSTextView) { try await Task.sleep(for: .milliseconds(20)) }
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertEqual(editor.string, "Lecture 5")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertFalse(session.isNewDocumentPanelPresented)
        XCTAssertEqual(session.tabs.filter { $0.title.hasPrefix("Lecture 5") }.count, 1)
    }

    func testSidebarButtonNamesFitTheNarrowestPane() {
        for space in SidebarSpace.allCases {
            let label = NSHostingView(rootView: HoverLabel(
                title: space.fullTitle, shortcut: "⌥\(space.shortcutKey)", isHighContrast: true
            ).fixedSize())
            XCTAssertGreaterThan(label.fittingSize.width, 0)
            XCTAssertLessThanOrEqual(label.fittingSize.width, 180, space.fullTitle)
        }
    }

    func testSidebarButtonNameLeavesTheButtonsInPlaceAndUncovered() throws {
        let plain = try sidebarButtonsPicture(hovered: nil)
        for (index, space) in SidebarSpace.allCases.enumerated() {
            let hovered = try sidebarButtonsPicture(hovered: space)
            for (other, button) in plain.enumerated() where other != index {
                XCTAssertEqual(hovered[other], button, "\(space.fullTitle) changes button \(other + 1)")
            }
            if space != session.visibleSidebarSpace {
                XCTAssertNotEqual(hovered[index], plain[index], "\(space.fullTitle) shows it is under the pointer")
            }
        }
    }

    /// The pixels of each button at the bottom of a 180-point left pane.
    private func sidebarButtonsPicture(hovered: SidebarSpace?) throws -> [[NSColor?]] {
        let host = NSHostingView(rootView: VStack(spacing: 0) {
            Spacer()
            SidebarSpaceSwitcher(session: session, spaces: SidebarSpace.allCases, hoveredSpace: hovered, namedSpace: hovered)
        }.frame(width: 180, height: 90))
        host.frame = NSRect(x: 0, y: 0, width: 180, height: 90)
        host.layoutSubtreeIfNeeded()
        let picture = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        let scale = picture.pixelsWide / 180
        return (0..<5).map { index in
            let left = 13 + index * 32
            return (0..<24 * 26).map { point in
                picture.colorAt(x: (left + point % 26) * scale, y: (58 + point / 26) * scale)
            }
        }
    }

    func testButtonNameStaysInTheWindowAndOffItsButton() {
        let window = CGSize(width: 600, height: 400)
        let label = CGSize(width: 200, height: 30)
        for button in [
            CGRect(x: 0, y: 0, width: 28, height: 24), CGRect(x: 572, y: 0, width: 28, height: 24),
            CGRect(x: 300, y: 40, width: 28, height: 24), CGRect(x: 572, y: 376, width: 28, height: 24)
        ] {
            let frame = CGRect(origin: HoverLabelLayout.origin(of: label, for: button, in: window), size: label)
            XCTAssertTrue(CGRect(origin: .zero, size: window).contains(frame), "\(button)")
            XCTAssertFalse(frame.intersects(button), "\(button)")
        }
    }

    func testDimmedButtonInAClippedBarIsNamedBelowTheBar() throws {
        func opacity(isHovered: Bool, scale: Int) throws -> (bar: [CGFloat], below: [CGFloat]) {
            let host = NSHostingView(rootView: VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button("", systemImage: "terminal") {}
                        .buttonStyle(.plain)
                        .disabled(true)
                        .frame(width: 28, height: 24)
                        .modifier(HoverLabelSource(title: "Terminal", shortcut: "⌘J", detail: nil, named: isHovered ? "Terminal" : nil))
                }
                .frame(height: 24)
                .clipped()
                Spacer()
            }
            .frame(width: 200, height: 80)
            .showsHoverLabels())
            host.frame = NSRect(x: 0, y: 0, width: 200, height: 80)
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 200 * scale, pixelsHigh: 80 * scale, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            image.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: image)
            func row(_ y: Int) -> [CGFloat] { (0..<200).map { image.colorAt(x: $0 * scale, y: y * scale)?.alphaComponent ?? 0 } }
            return ((0..<24).flatMap(row), (30..<56).flatMap(row))
        }
        func largestChange(_ before: [CGFloat], _ after: [CGFloat]) -> CGFloat {
            zip(before, after).map { abs($0 - $1) }.max() ?? 0
        }
        for scale in [1, 2] {
            let plain = try opacity(isHovered: false, scale: scale)
            let hovered = try opacity(isHovered: true, scale: scale)
            // Only the edge of the label's soft shadow may reach the bar.
            XCTAssertLessThan(largestChange(plain.bar, hovered.bar), 0.1, "at \(scale)x")
            XCTAssertGreaterThan(largestChange(plain.below, hovered.below), 0.9, "at \(scale)x")
        }
    }

    func testButtonIsNamedOnlyAfterThePointerRestsOnIt() async throws {
        struct Probe: View {
            @Bindable var pointer: HoverLabelTestPointer
            var body: some View { Color.clear.modifier(HoverLabelDelay(hovered: pointer.hovered, named: $pointer.named)) }
        }
        let resting = HoverLabelTestPointer(), passing = HoverLabelTestPointer()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: VStack { Probe(pointer: resting); Probe(pointer: passing) })
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))

        let clock = ContinuousClock(), start = clock.now
        resting.hovered = "Terminal"
        passing.hovered = "Terminal"
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(resting.named)
        passing.hovered = nil
        while resting.named == nil, clock.now - start < .seconds(10) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(resting.named, "Terminal")
        XCTAssertGreaterThanOrEqual(clock.now - start, .seconds(1.5))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(passing.named, "The pointer left before the name was due")

        resting.hovered = nil
        for _ in 0..<50 where resting.named != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(resting.named, "The name goes away with the pointer")
    }

    func testScrollBarsAreNarrow() {
        XCTAssertEqual(ThinScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy), 9)
        XCTAssertLessThan(ThinScroller.width, NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy))
    }

    func testFullScreenBarOpensNearTheTopAndStaysWhileInUse() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: true)
        let model = FullScreenNavigationModel()
        // Far from the real pointer, which `track` also reads.
        model.track(window, region: CGRect(x: 50_000, y: 900, width: 1000, height: 66))
        defer { model.stop() }
        XCTAssertFalse(model.isOpen)
        for y in stride(from: 100, through: 890, by: 10) { model.pointerMoved(to: CGPoint(x: 50_500, y: CGFloat(y))) }
        XCTAssertFalse(model.isOpen, "moving over the document leaves the bar hidden")
        model.pointerMoved(to: CGPoint(x: 50_500, y: 905))
        XCTAssertTrue(model.isOpen)
        model.pointerMoved(to: CGPoint(x: 50_500, y: 960))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(model.isOpen, "the whole bar keeps it open")
        model.pointerMoved(to: CGPoint(x: 50_500, y: 800))
        model.setHovering(true, over: "tabs")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(model.isOpen, "crossing to the tab list keeps it open")
        model.setHovering(false, over: "tabs")
        XCTAssertTrue(model.isOpen, "waits a moment, so the pointer can cross the seam between bar and list")
        // Shared CI machines can run the closing step late, so wait for it instead of a fixed time.
        for _ in 0..<100 where model.isOpen { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(model.isOpen)
    }
}

@MainActor @Observable private final class HoverLabelTestPointer {
    var hovered: String?
    var named: String?
}
