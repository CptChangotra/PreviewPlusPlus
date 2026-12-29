import Foundation

/// A translation tab has no file of its own. Its path names the original, percent-encoded inside a `previewpp:` address,
/// so nothing that looks a tab up by file path takes it for the original.
public enum TranslationTab {
    public static func path(for path: String) -> String {
        "previewpp://translation/of" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)
    }

    public static func title(for path: String) -> String {
        "\((path as NSString).lastPathComponent) (Translation)"
    }

    public static func originalPath(of tabPath: String) -> String? {
        let prefix = path(for: "")
        guard tabPath.hasPrefix(prefix) else { return nil }
        return String(tabPath.dropFirst(prefix.count)).removingPercentEncoding
    }
}

extension TabState {
    /// The file a translation tab reads.
    public var translatedPath: String? { kind == .translation ? TranslationTab.originalPath(of: filePath) : nil }
}

extension ClosedTabSnapshot {
    /// What has to exist on disk for the tab to reopen: the file, or the one a translation reads.
    public var requiredFileURL: URL {
        (kind == .translation ? TranslationTab.originalPath(of: filePath) : nil).map { URL(fileURLWithPath: $0) } ?? fileURL
    }

    /// The path of the tab once `file` is open again.
    public func tabPath(for file: URL) -> String {
        kind == .translation ? TranslationTab.path(for: file.path) : file.path
    }
}
