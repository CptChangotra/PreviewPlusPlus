import AppKit
import PDFKit

/// Opens links that come from inside a document. Anyone can write a document, so only web and mail links leave
/// the app. Others, such as `file:` or `smb:`, could start a program or connect to a stranger's server.
@MainActor
public enum DocumentLink {
    /// Tests replace this so they never open anything.
    static var opener: @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }

    public nonisolated static func isAllowed(_ url: URL) -> Bool {
        ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "")
    }

    /// Beeps when the link is not allowed, so a click never seems to be ignored.
    @discardableResult
    public static func open(_ url: URL) -> Bool {
        guard isAllowed(url) else {
            NSSound.beep()
            return false
        }
        return opener(url)
    }
}

/// For PDF views without a delegate of their own. PDFKit opens every kind of link when nothing handles the click.
@MainActor
public final class PDFLinkGuard: NSObject, @preconcurrency PDFViewDelegate {
    /// Views hold their delegate weakly, so one shared guard stays alive for all of them.
    public static let shared = PDFLinkGuard()

    public func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        DocumentLink.open(url)
    }
}
