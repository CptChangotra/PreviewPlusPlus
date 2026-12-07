import AppKit
import PreviewCore
import Quartz
import SwiftUI

public enum InlineImageContextAction: Sendable {
    case openInNewTab(URL)
    case copyPath(URL)
    case revealInFinder(URL)
    case selectSourceRange(NSRange)
}

@MainActor
final class InlineImageQuickLookController: NSObject, QLPreviewPanelDataSource {
    static let shared = InlineImageQuickLookController()
    nonisolated(unsafe) private var previewURL: URL?

    func preview(_ url: URL) {
        previewURL = url.standardizedFileURL
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURL == nil ? 0 : 1
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURL as NSURL?
    }
}

/// Lightweight AppKit view rendered directly beneath inline image lines in Edit/Source live-preview mode.
@MainActor
final class InlineMarkdownImageCardView: NSView {
    private let imageView = NSImageView()
    private let placeholderStack = NSStackView()
    private let placeholderIcon = NSImageView()
    private let placeholderLabel = NSTextField(labelWithString: "")

    private(set) var resolvedURL: URL?
    private(set) var syntaxRange: NSRange = NSRange(location: 0, length: 0)
    private(set) var loadedCacheKey: String = ""
    private var isBlockedRemote = false
    private var isSelected = false {
        didSet { updateFocusBorder() }
    }

    var onSelectCard: ((InlineMarkdownImageCardView, NSRange) -> Void)?
    var onContextAction: ((InlineImageContextAction) -> Void)?

    private var loadTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.animates = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.isHidden = true
        addSubview(imageView)

        placeholderIcon.image = NSImage(systemSymbolName: "photo.badge.exclamationmark", accessibilityDescription: "Missing image")
        placeholderIcon.contentTintColor = .secondaryLabelColor
        placeholderIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            placeholderIcon.widthAnchor.constraint(equalToConstant: 16),
            placeholderIcon.heightAnchor.constraint(equalToConstant: 16)
        ])

        placeholderLabel.font = .systemFont(ofSize: 12, weight: .medium)
        placeholderLabel.textColor = .secondaryLabelColor
        placeholderLabel.lineBreakMode = .byTruncatingMiddle

        placeholderStack.orientation = .horizontal
        placeholderStack.alignment = .centerY
        placeholderStack.spacing = 8
        placeholderStack.translatesAutoresizingMaskIntoConstraints = false
        placeholderStack.addArrangedSubview(placeholderIcon)
        placeholderStack.addArrangedSubview(placeholderLabel)
        addSubview(placeholderStack)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),

            placeholderStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            placeholderStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            placeholderStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(
        resolvedURL: URL?,
        missingLabel: String?,
        isBlockedRemote: Bool,
        syntaxRange: NSRange,
        displaySize: CGSize,
        isSelected: Bool,
        backingScale: CGFloat
    ) {
        self.resolvedURL = resolvedURL
        self.syntaxRange = syntaxRange
        self.isBlockedRemote = isBlockedRemote
        self.isSelected = isSelected

        if isBlockedRemote || resolvedURL == nil {
            loadTask?.cancel()
            loadTask = nil
            loadedCacheKey = ""
            imageView.image = nil
            imageView.isHidden = true
            placeholderStack.isHidden = false
            placeholderIcon.image = NSImage(
                systemSymbolName: isBlockedRemote ? "lock.shield" : "photo.badge.exclamationmark",
                accessibilityDescription: nil
            )
            placeholderLabel.stringValue = isBlockedRemote
                ? "Remote image blocked (enable in Settings → Markdown)"
                : "Missing image: \(missingLabel ?? "image")"
            layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.55).cgColor
            updateFocusBorder()
            return
        }

        guard let resolvedURL else { return }
        placeholderStack.isHidden = true
        imageView.isHidden = false
        imageView.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        layer?.backgroundColor = NSColor.clear.cgColor

        let meta = MarkdownImageCache.shared.metadata(at: resolvedURL)
        let targetMaxPx = Int(ceil(max(displaySize.width, displaySize.height) * max(1, backingScale)))
        let key = "\(resolvedURL.path)#\(meta?.mtime ?? 0)#\(meta?.fileSize ?? 0)#\(targetMaxPx)#\(imageView.animates ? 1 : 0)"
        guard key != loadedCacheKey || imageView.image == nil else {
            updateFocusBorder()
            return
        }
        loadedCacheKey = key
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            let image = await MarkdownImageCache.shared.loadImage(
                at: resolvedURL,
                maxPixelDimension: targetMaxPx,
                respectReduceMotion: true
            )
            guard !Task.isCancelled, let self, self.loadedCacheKey == key else { return }
            self.imageView.image = image
        }
        updateFocusBorder()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        loadedCacheKey = ""
        imageView.image = nil
    }

    private func updateFocusBorder() {
        if isSelected {
            layer?.borderWidth = 2
            layer?.borderColor = NSColor.controlAccentColor.cgColor
        } else if isBlockedRemote || resolvedURL == nil {
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        } else {
            layer?.borderWidth = 0
            layer?.borderColor = nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        if resolvedURL == nil {
            onContextAction?(.selectSourceRange(syntaxRange))
            return
        }
        onSelectCard?(self, syntaxRange)
        if event.clickCount == 2, let resolvedURL {
            InlineImageQuickLookController.shared.preview(resolvedURL)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu(title: "Image")
        if let url = resolvedURL {
            if let img = imageView.image ?? NSImage(contentsOf: url) {
                let copyImage = NSMenuItem(title: "Copy Image", action: #selector(handleCopyImage), keyEquivalent: "")
                copyImage.target = self
                copyImage.representedObject = img
                menu.addItem(copyImage)
            }
            let openTab = NSMenuItem(title: "Open in New Tab", action: #selector(handleOpenInNewTab), keyEquivalent: "")
            openTab.target = self
            menu.addItem(openTab)

            let reveal = NSMenuItem(title: "Reveal in Finder", action: #selector(handleRevealInFinder), keyEquivalent: "")
            reveal.target = self
            menu.addItem(reveal)

            let copyPath = NSMenuItem(title: "Copy Path", action: #selector(handleCopyPath), keyEquivalent: "")
            copyPath.target = self
            menu.addItem(copyPath)

            menu.addItem(.separator())
        }
        let selectSyntax = NSMenuItem(title: "Select Markdown Syntax", action: #selector(handleSelectSyntax), keyEquivalent: "")
        selectSyntax.target = self
        menu.addItem(selectSyntax)
        return menu
    }

    @objc private func handleCopyImage(_ sender: NSMenuItem) {
        guard let image = sender.representedObject as? NSImage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    @objc private func handleOpenInNewTab() {
        guard let resolvedURL else { return }
        onContextAction?(.openInNewTab(resolvedURL))
    }

    @objc private func handleRevealInFinder() {
        guard let resolvedURL else { return }
        onContextAction?(.revealInFinder(resolvedURL))
    }

    @objc private func handleCopyPath() {
        guard let resolvedURL else { return }
        onContextAction?(.copyPath(resolvedURL))
    }

    @objc private func handleSelectSyntax() {
        onContextAction?(.selectSourceRange(syntaxRange))
    }
}
