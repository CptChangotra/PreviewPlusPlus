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
    private var activeScopedURLs: [URL] = []

    private init() {}

    /// Restores any previously granted security-scoped folder/file bookmarks at launch.
    public func restoreSavedBookmarks() {
        let dict = UserDefaults.standard.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
        var updated = dict
        for (path, data) in dict {
            var isStale = false
            if let resolved = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                if resolved.startAccessingSecurityScopedResource() {
                    activeScopedURLs.append(resolved)
                }
                if isStale, let fresh = try? resolved.bookmarkData(
                    options: [.withSecurityScope],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                ) {
                    updated[path] = fresh
                }
            }
        }
        if updated != dict {
            UserDefaults.standard.set(updated, forKey: bookmarksKey)
        }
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

    public func clearDeclinedState(for url: URL) {
        declinedPathsThisSession.remove(url.standardizedFileURL.path)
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
        let hasAccess = isDirectory
            ? fs.checkDirectoryAccess(at: std)
            : fs.checkFileReadAccess(at: std)

        if hasAccess {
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
