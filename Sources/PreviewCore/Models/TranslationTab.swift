import Foundation

/// A translation tab has no file of its own. Its path names the PDF, percent-encoded inside a `previewpp:` address,
/// so nothing that looks a tab up by file path takes it for the PDF.
public enum TranslationTab {
    public static func path(forPDF path: String) -> String {
        "previewpp://translation/of" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)
    }

    public static func title(forPDF path: String) -> String {
        "\((path as NSString).lastPathComponent) (Translation)"
    }

    public static func pdfPath(of tabPath: String) -> String? {
        let prefix = path(forPDF: "")
        guard tabPath.hasPrefix(prefix) else { return nil }
        return String(tabPath.dropFirst(prefix.count)).removingPercentEncoding
    }
}

extension TabState {
    /// The PDF a translation tab reads.
    public var translatedPDFPath: String? { kind == .translation ? TranslationTab.pdfPath(of: filePath) : nil }
}

extension ClosedTabSnapshot {
    /// What has to exist on disk for the tab to reopen: the file, or the PDF a translation reads.
    public var requiredFileURL: URL {
        (kind == .translation ? TranslationTab.pdfPath(of: filePath) : nil).map { URL(fileURLWithPath: $0) } ?? fileURL
    }

    /// The path of the tab once `file` is open again.
    public func tabPath(for file: URL) -> String {
        kind == .translation ? TranslationTab.path(forPDF: file.path) : file.path
    }
}
