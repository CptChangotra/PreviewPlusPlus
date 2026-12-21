import AppKit
import PreviewEPUB
import PreviewMarkdown
import QuickLookUI

/// Finder's space-bar preview for Markdown and EPUB. Info.plist names this class as the extension's principal class.
@objc(PreviewViewController)
final class PreviewViewController: NSViewController, QLPreviewingController {
    /// Math and diagrams arrive after the text, and links are checked on each click. Both stop if the preview is released.
    private var preview: AnyObject?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 900))
        preferredContentSize = view.frame.size
    }

    func preparePreviewOfFile(at url: URL) async throws {
        if url.pathExtension.lowercased() == "epub" {
            let preview = EPUBFilePreview()
            self.preview = preview
            show(preview.view)
            try await preview.load(url)
        } else {
            let preview = MarkdownFilePreview()
            self.preview = preview
            show(preview.view)
            try await preview.load(url)
        }
    }

    private func show(_ content: NSView) {
        view.subviews.forEach { $0.removeFromSuperview() }
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }
}
