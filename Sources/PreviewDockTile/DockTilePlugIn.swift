import AppKit
import SQLite3

/// The Dock icon's workspace menu while Preview++ is closed. The Dock keeps this loaded in a process of its own,
/// so it stays tiny: it links none of the app's modules and reads the library only when the menu opens.
/// While the app runs, `PreviewAppDelegate.applicationDockMenu` provides the menu instead.
@objc(PreviewDockTilePlugIn)
@MainActor
final class DockTilePlugIn: NSObject, @MainActor NSDockTilePlugIn {
    static let libraryURL = URL.applicationSupportDirectory.appending(path: "PreviewPlusPlus/preview_plusplus.sqlite")

    /// Preview++.app/Contents/PlugIns/PreviewDockTile.docktileplugin
    private let appURL = Bundle(for: DockTilePlugIn.self).bundleURL
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    // The Dock doesn't keep the menu alive while it is open.
    private var menu: NSMenu?

    func setDockTile(_ dockTile: NSDockTile?) {}

    func dockMenu() -> NSMenu? {
        let isRunning = Bundle(url: appURL)?.bundleIdentifier.map {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        } ?? false
        menu = isRunning ? nil : makeMenu(libraryURL: Self.libraryURL)
        return menu
    }

    func makeMenu(libraryURL: URL) -> NSMenu? {
        let workspaces = Self.workspaces(in: libraryURL)
        guard !workspaces.isEmpty else { return nil }
        let menu = NSMenu()
        for workspace in workspaces {
            let item = NSMenuItem(title: workspace.name, action: #selector(open), keyEquivalent: "")
            item.target = self
            item.representedObject = Self.link(to: workspace.id)
            menu.addItem(item)
        }
        return menu
    }

    static func link(to workspaceID: String) -> URL? {
        URL(string: "previewplusplus://open-workspace?id=\(workspaceID)")
    }

    @objc private func open(_ item: NSMenuItem) {
        guard let link = item.representedObject as? URL else { return }
        NSWorkspace.shared.open([link], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The workspaces chosen in Settings, in their numbered order. Never creates or changes the library.
    static func workspaces(in libraryURL: URL) -> [(id: String, name: String)] {
        var library: OpaquePointer?, query: OpaquePointer?
        defer {
            sqlite3_finalize(query)
            sqlite3_close(library)
        }
        let sql = """
            SELECT id, name FROM workspaces
            WHERE instr((SELECT value FROM app_settings WHERE key = 'dock_workspace_ids'), id) > 0
            ORDER BY workspace_number, id;
            """
        guard sqlite3_open_v2(libraryURL.path, &library, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_busy_timeout(library, 200) == SQLITE_OK,
              sqlite3_prepare_v2(library, sql, -1, &query, nil) == SQLITE_OK else { return [] }
        var workspaces: [(id: String, name: String)] = []
        while sqlite3_step(query) == SQLITE_ROW {
            guard let id = sqlite3_column_text(query, 0), let name = sqlite3_column_text(query, 1) else { continue }
            workspaces.append((String(cString: id), String(cString: name)))
        }
        return workspaces
    }
}
