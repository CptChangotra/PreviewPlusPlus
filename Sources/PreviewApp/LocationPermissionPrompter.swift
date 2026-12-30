import AppKit
import Foundation
import PreviewCore

/// Proactively re-prompts the user with a native picker or Privacy Settings link
/// whenever macOS denies file/folder access for a location, and persists security-scoped bookmarks.
@MainActor
public final class LocationPermissionPrompter {
    public static let shared = LocationPermissionPrompter()

    private let bookmarksKey = "PreviewPlusPlus.SecurityBookmarks"
    private var declinedPathsThisSession: Set<String> = []
    private(set) var activeScopedURLs: [URL] = []
    /// Saved at an earlier launch and not restored yet.
    private var pendingBookmarks: [String: Data] = [:]

    private init() {}

    /// Restores any previously granted security-scoped folder/file bookmarks at launch.
    ///
    /// In the background: for a file in iCloud, macOS asks iCloud first and waits for the answer, which delayed the
    /// first window by up to a second.
    @discardableResult
    func restoreSavedBookmarks(defaults: UserDefaults = .standard) -> Task<Void, Never> {
        let saved = defaults.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
        pendingBookmarks = saved
        let work = Task.detached(priority: .userInitiated) { Self.restore(saved) }
        return Task {
            let restored = await work.value
            pendingBookmarks = [:]
            activeScopedURLs += restored.urls
            guard !restored.refreshed.isEmpty else { return }
            var current = defaults.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
            // One saved again in the meantime is newer.
            for (path, data) in restored.refreshed where current[path] == saved[path] { current[path] = data }
            defaults.set(current, forKey: bookmarksKey)
        }
    }

    /// Files that are gone are passed over: macOS waits longest for those. They stay saved, as their disk may be back
    /// next time.
    private nonisolated static func restore(_ saved: [String: Data]) -> (urls: [URL], refreshed: [String: Data]) {
        var urls: [URL] = [], refreshed: [String: Data] = [:]
        for (path, data) in saved where exists(path, data) {
            var isStale = false
            guard let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) else { continue }
            if url.startAccessingSecurityScopedResource() { urls.append(url) }
            if isStale {
                refreshed[path] = try? url.bookmarkData(
                    options: [.withSecurityScope],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            }
        }
        return (urls, refreshed)
    }

    /// Where it was saved for, or where it had moved to when macOS last looked.
    private nonisolated static func exists(_ path: String, _ data: Data) -> Bool {
        if FileManager.default.fileExists(atPath: path) { return true }
        let known = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?.path
        return known.map(FileManager.default.fileExists(atPath:)) ?? false
    }

    /// For something needed before the background restore is through: whether a saved bookmark covers it.
    func restorePendingBookmarks(covering url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let covering = pendingBookmarks.filter { path == $0.key || path.hasPrefix($0.key + "/") }
        guard !covering.isEmpty else { return false }
        covering.keys.forEach { pendingBookmarks[$0] = nil }
        let urls = Self.restore(covering).urls
        activeScopedURLs += urls
        return !urls.isEmpty
    }

    public func saveBookmark(for url: URL) {
        let std = url.standardizedFileURL
        if let data = try? std.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            var dict = UserDefaults.standard.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
            dict[std.path] = data
            UserDefaults.standard.set(dict, forKey: bookmarksKey)
        }
        if std.startAccessingSecurityScopedResource() {
            activeScopedURLs.append(std)
        }
    }

    /// Checks access for `url`, and if denied, prompts the user directly to re-authorize it via `NSOpenPanel`
    /// or jump straight to macOS Privacy Settings.
    @discardableResult
    public func requestAccessIfNeeded(
        for url: URL,
        isDirectory: Bool,
        reason: String,
        forcePrompt: Bool = false
    ) -> URL? {
        let std = url.standardizedFileURL
        let fs = FileSystemService()
        func hasAccess() -> Bool {
            isDirectory ? fs.checkDirectoryAccess(at: std) : fs.checkFileReadAccess(at: std)
        }

        if hasAccess() || (restorePendingBookmarks(covering: std) && hasAccess()) {
            return std
        }

        if !forcePrompt && declinedPathsThisSession.contains(std.path) {
            return nil
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Permission Needed for “\(std.lastPathComponent)”"
        alert.informativeText = """
        \(reason)

        macOS denied access to:
        \(std.path)

        Click “Grant Access…” to re-select and authorize this \(isDirectory ? "folder" : "file"), or open System Settings directly.
        """
        alert.addButton(withTitle: "Grant Access…")
        alert.addButton(withTitle: "Open Privacy Settings")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            if let granted = openRegrantPanel(for: std, isDirectory: isDirectory) {
                declinedPathsThisSession.remove(std.path)
                saveBookmark(for: granted)
                return granted
            }
            return nil

        case .alertSecondButtonReturn:
            openPrivacyFilesAndFoldersSettings()
            return nil

        default:
            declinedPathsThisSession.insert(std.path)
            return nil
        }
    }

    /// Prompts directly via `NSOpenPanel` (skipping the intermediate alert when the user clicked a "Grant Access" button).
    public func promptWithOpenPanel(for url: URL, isDirectory: Bool) -> URL? {
        let std = url.standardizedFileURL
        if let granted = openRegrantPanel(for: std, isDirectory: isDirectory) {
            declinedPathsThisSession.remove(std.path)
            saveBookmark(for: granted)
            return granted
        }
        return nil
    }

    public func openPrivacyFilesAndFoldersSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    private func openRegrantPanel(for targetURL: URL, isDirectory: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !isDirectory
        panel.canChooseDirectories = isDirectory
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = isDirectory
        panel.prompt = "Allow Access"
        panel.message = "Select “\(targetURL.lastPathComponent)” to grant Preview++ permission."
        panel.directoryURL = isDirectory ? targetURL : targetURL.deletingLastPathComponent()

        guard panel.runModal() == .OK, let chosen = panel.url else {
            return nil
        }
        return chosen.standardizedFileURL
    }
}
