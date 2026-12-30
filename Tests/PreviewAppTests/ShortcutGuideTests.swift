import AppKit
import PreviewCore
@testable import PreviewApp
import XCTest

@MainActor
final class ShortcutGuideTests: XCTestCase {
    func testReadsNestedAndDisabledMenuCommandsButSkipsHiddenItemsAndDuplicates() {
        let root = NSMenu()
        let view = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
        root.addItem(view)
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        view.submenu = submenu
        let formats = NSMenuItem(title: "Formats", action: nil, keyEquivalent: "")
        submenu.addItem(formats)
        let nested = NSMenu()
        nested.autoenablesItems = false
        formats.submenu = nested

        for _ in 0..<2 {
            let item = NSMenuItem(title: "PDF Dark Mode", action: nil, keyEquivalent: "d")
            item.keyEquivalentModifierMask = [.control, .command, .shift]
            item.isEnabled = false
            nested.addItem(item)
        }

        let hidden = NSMenuItem(title: "Hidden Command", action: nil, keyEquivalent: "h")
        hidden.isHidden = true
        submenu.addItem(hidden)
        submenu.addItem(.separator())
        submenu.addItem(NSMenuItem(title: "No Shortcut", action: nil, keyEquivalent: ""))

        let entries = ShortcutGuideCatalog.entries(from: root)
        XCTAssertEqual(entries.filter { $0.section == "View" }, [
            ShortcutGuideEntry(section: "View", title: "PDF Dark Mode", keys: "⌃⇧⌘D"),
            ShortcutGuideEntry(section: "View", title: "No Shortcut", keys: "")
        ])
        // Found by searching, but not in the way while browsing.
        XCTAssertFalse(ShortcutGuideCatalog.sections(for: entries, matching: "").flatMap(\.entries).contains { $0.keys.isEmpty })
        XCTAssertEqual(ShortcutGuideCatalog.sections(for: entries, matching: "no short").flatMap(\.entries).map(\.title), ["No Shortcut"])
        XCTAssertTrue(entries.contains { $0.title == "Open the Selected Result in a Split" && $0.keys == "⌘↩" })
    }

    func testConditionalCommandUsesLiveMenuShortcutWhenPresent() {
        let root = NSMenu()
        let file = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        root.addItem(file)
        let submenu = NSMenu()
        file.submenu = submenu

        XCTAssertTrue(ShortcutGuideCatalog.entries(from: root).contains { $0.title == "Export as PDF…" })

        let export = NSMenuItem(title: "Export Current PDF…", action: nil, keyEquivalent: "e")
        export.keyEquivalentModifierMask = [.shift, .command]
        submenu.addItem(export)
        XCTAssertEqual(ShortcutGuideCatalog.entries(from: root).filter { $0.keys == "⇧⌘E" }.map(\.title), [
            "Export Current PDF…"
        ])
    }

    func testEntriesRunTheirMenuCommand() async throws {
        // Menus only perform their commands through the app object.
        _ = NSApplication.shared
        let root = NSMenu(), item = NSMenuItem(title: "Markdown", action: nil, keyEquivalent: "")
        root.addItem(item)
        let submenu = NSMenu()
        item.submenu = submenu
        let target = MenuTarget()
        for title in ["Fold All", "Off"] {
            let command = NSMenuItem(title: title, action: #selector(MenuTarget.run(_:)), keyEquivalent: "")
            command.target = target
            submenu.addItem(command)
        }
        var unavailable = 0
        for entry in ShortcutGuideCatalog.entries(from: root) where entry.section == "Markdown" && entry.keys.isEmpty {
            ShortcutGuideCatalog.run(entry, in: root) { unavailable += 1 }
        }
        for _ in 0..<100 where unavailable == 0 || target.ran.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(target.ran, ["Fold All"])
        XCTAssertEqual(unavailable, 1)
        XCTAssertNil(ShortcutGuideCatalog.menuItem(for: ShortcutGuideEntry(section: "Graph", title: "Open the Selected Note", keys: "↩"), in: root))
    }

    func testGuideReusesOnePanelAfterClosing() throws {
        _ = NSApplication.shared
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        coordinator.toggleShortcutGuide()
        let panel = try XCTUnwrap(coordinator.shortcutGuideWindow)
        defer { panel.close() }

        XCTAssertEqual(panel.title, "Keyboard Shortcuts")
        XCTAssertFalse(panel.isRestorable)
        panel.close()
        coordinator.toggleShortcutGuide()
        XCTAssertTrue(coordinator.shortcutGuideWindow === panel)
    }

    func testWorkspaceGuideAndQuickOpenShareThePresentationSlot() throws {
        _ = NSApplication.shared
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = coordinator.session(for: coordinator.createTemporaryWindowID())
        let window = ShortcutGuideTestWindow()
        window.isReleasedWhenClosed = false
        coordinator.registerWindow(window, forSession: session)

        session.focusQuickOpen()
        coordinator.toggleShortcutGuide(in: session)
        XCTAssertNotNil(session.shortcutGuideEntries)
        XCTAssertFalse(session.isQuickOpenPresented)
        XCTAssertNil(coordinator.shortcutGuideWindow)

        session.focusQuickOpen()
        XCTAssertNil(session.shortcutGuideEntries)
        XCTAssertTrue(session.isQuickOpenPresented)

        coordinator.toggleShortcutGuide(in: session)
        coordinator.toggleShortcutGuide(in: session)
        XCTAssertNil(session.shortcutGuideEntries)
    }

    func testPaletteFeaturesCommonShortcutsWithoutDuplicatesAndSearchesAllSections() {
        let open = ShortcutGuideEntry(section: "File", title: "Open File…", keys: "⌘O")
        let find = ShortcutGuideEntry(section: "Edit", title: "Find", keys: "⌘F")
        let rotate = ShortcutGuideEntry(section: "View", title: "Rotate Left", keys: "⌘L")
        let entries = [rotate, find, open]

        let browsing = ShortcutGuideCatalog.sections(for: entries, matching: " ")
        XCTAssertEqual(browsing.map(\.title), ["Common Shortcuts", "View"])
        XCTAssertEqual(browsing.first?.entries, [open, find])
        XCTAssertEqual(Set(browsing.flatMap(\.entries)), Set(entries))
        XCTAssertEqual(browsing.flatMap(\.entries).count, entries.count)

        let matching = ShortcutGuideCatalog.sections(for: entries, matching: " cmd+o ")
        XCTAssertEqual(matching.map(\.title), ["File"])
        XCTAssertEqual(matching.first?.entries, [open])
    }

    func testKeycapsKeepMultiCharacterKeysTogether() {
        XCTAssertEqual(KeycapShortcutView.tokens(for: "⌥⌘Page Up"), ["⌥", "⌘", "Page Up"])
        XCTAssertEqual(KeycapShortcutView.tokens(for: "⇧ + Arrow Keys"), ["⇧", "Arrow Keys"])
        XCTAssertEqual(KeycapShortcutView.tokens(for: "⌘K"), ["⌘", "K"])
        XCTAssertEqual(KeycapShortcutView.tokens(for: "Space"), ["Space"])
    }

    func testFormatsMenuKeyEquivalentsAndSearchesByNameOrChord() {
        let arrow = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        XCTAssertEqual(ShortcutGuideCatalog.keyLabel(for: arrow, modifiers: [.control, .shift]), "⌃⇧←")
        XCTAssertEqual(ShortcutGuideCatalog.keyLabel(for: "\u{7F}", modifiers: [.command, .option]), "⌥⌘⌫")
        XCTAssertEqual(ShortcutGuideCatalog.keyLabel(for: "P", modifiers: .command), "⇧⌘P")

        let guide = ShortcutGuideEntry(section: "Help", title: "Keyboard Shortcuts", keys: "⌘K")
        XCTAssertTrue(guide.matches("KEYBOARD shortcut"))
        XCTAssertTrue(guide.matches("help"))
        XCTAssertTrue(guide.matches("cmd+k"))
        XCTAssertTrue(guide.matches("⌘K"))
        XCTAssertFalse(guide.matches("ctrl+k"))

        let search = ShortcutGuideEntry(section: "Edit", title: "Find in Workspace", keys: "⇧⌘F")
        XCTAssertFalse(search.matches("cmd+k"))
        XCTAssertTrue(search.matches("command+shift+f"))
        XCTAssertTrue(search.matches("⌘⇧F"))
        XCTAssertTrue(search.matches("workspace"))

        let zoom = ShortcutGuideEntry(section: "View", title: "Zoom In", keys: "⌘+")
        XCTAssertTrue(zoom.matches("cmd++"))
        XCTAssertTrue(zoom.matches("+"))
    }
}

private final class ShortcutGuideTestWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

@MainActor
private final class MenuTarget: NSObject, NSMenuItemValidation {
    var ran: [String] = []
    @objc func run(_ sender: NSMenuItem) { ran.append(sender.title) }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { item.title != "Off" }
}
