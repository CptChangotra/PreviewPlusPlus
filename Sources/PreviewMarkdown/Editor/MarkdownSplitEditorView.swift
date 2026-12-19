import AppKit
import PreviewCore
import SwiftUI
import WebKit

/// `WKWebView` subclass for unified split scrolling: passes vertical scroll-wheel gestures directly
/// to the enclosing `NSScrollView` so Edit + Preview share a single native macOS scrollbar, while
/// letting horizontal gestures scroll wide `<pre>` code blocks and tables inside the preview.
final class NonScrollingMarkdownWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX), let scrollView = enclosingScrollView {
            scrollView.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }
}

/// Flipped document view inside a single `NSScrollView`, laying out the Markdown editor on the left,
/// a crisp 1 pt divider in the center, and the non-scrolling WebKit preview on the right.
final class MarkdownSplitContentView: NSView {
    let textView: MarkdownNSTextView
    let webView: NonScrollingMarkdownWebView
    private(set) var measuredPreviewHeight: CGFloat = 0
    private var isUpdatingLayout = false

    override var isFlipped: Bool { true }

    init(textView: MarkdownNSTextView, webView: NonScrollingMarkdownWebView) {
        self.textView = textView
        self.webView = webView
        super.init(frame: .zero)
        wantsLayer = true
        textView.autoresizingMask = []
        textView.isVerticallyResizable = false
        webView.autoresizingMask = []
        addSubview(textView)
        addSubview(webView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func updatePreviewHeight(_ height: CGFloat) {
        let clamped = max(0, ceil(height))
        guard abs(clamped - measuredPreviewHeight) > 0.5 else { return }
        measuredPreviewHeight = clamped
        updateLayout()
    }

    func updateLayout() {
        guard !isUpdatingLayout, let scrollView = enclosingScrollView else { return }
        isUpdatingLayout = true
        defer { isUpdatingLayout = false }

        let viewportSize = scrollView.contentView.bounds.size
        let totalWidth = max(200, viewportSize.width)
        let leftWidth = floor((totalWidth - 1) / 2)
        let rightWidth = max(0, totalWidth - leftWidth - 1)

        if abs(textView.frame.width - leftWidth) > 0.5 {
            textView.setFrameSize(NSSize(width: leftWidth, height: max(viewportSize.height, textView.frame.height)))
        }
        let editorHeight: CGFloat
        if let layout = textView.layoutManager, let container = textView.textContainer {
            container.containerSize = NSSize(
                width: max(0, leftWidth - textView.textContainerInset.width * 2),
                height: .greatestFiniteMagnitude
            )
            layout.ensureLayout(for: container)
            let used = layout.usedRect(for: container).height
            editorHeight = ceil(used + textView.textContainerInset.height * 2 + 24)
        } else {
            editorHeight = viewportSize.height
        }

        let targetHeight = max(viewportSize.height, editorHeight, measuredPreviewHeight)
        if abs(frame.width - totalWidth) > 0.5 || abs(frame.height - targetHeight) > 0.5 {
            setFrameSize(NSSize(width: totalWidth, height: targetHeight))
        }
        let leftFrame = NSRect(x: 0, y: 0, width: leftWidth, height: targetHeight)
        if textView.frame != leftFrame {
            textView.frame = leftFrame
        }
        let rightFrame = NSRect(x: leftWidth + 1, y: 0, width: rightWidth, height: targetHeight)
        if webView.frame != rightFrame {
            webView.frame = rightFrame
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
        let dividerX = floor((bounds.width - 1) / 2)
        let dividerRect = NSRect(x: dividerX, y: dirtyRect.minY, width: 1, height: dirtyRect.height)
        NSColor.separatorColor.setFill()
        dividerRect.fill()
    }
}

/// Unified Split (Edit + Preview) view powered by a single native `NSScrollView` and scrollbar.
struct MarkdownSplitEditorView: NSViewRepresentable {
    let editor: MarkdownEditorView
    let preview: MarkdownWebPreviewView

    func makeCoordinator() -> Coordinator {
        Coordinator(editorCoordinator: editor.makeCoordinator(), previewCoordinator: preview.makeCoordinator())
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let textView = editor.makeConfiguredTextView(coordinator: context.coordinator.editorCoordinator)
        context.coordinator.editorCoordinator.textView = textView
        context.coordinator.editorCoordinator.clickMonitor = DocumentClickMonitor(view: textView, onClick: editor.onDocumentClick)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let imageHandler = MarkdownLocalImages()
        imageHandler.setAllowedRoots(preview.effectiveAllowedRoots)
        context.coordinator.previewCoordinator.imageHandler = imageHandler
        config.setURLSchemeHandler(imageHandler, forURLScheme: MarkdownLocalImages.scheme)
        MarkdownCodeCopy().install(in: config.userContentController)
        context.coordinator.previewCoordinator.installDetailsStateHandler(in: config.userContentController)
        context.coordinator.previewCoordinator.installSplitHeightHandler(in: config.userContentController)
        context.coordinator.previewCoordinator.controller = preview.controller

        let webView = NonScrollingMarkdownWebView(frame: .zero, configuration: config)
        context.coordinator.previewCoordinator.clickMonitor = DocumentClickMonitor(view: webView, onClick: preview.onDocumentClick)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator.previewCoordinator
        preview.controller?.webView = webView
        context.coordinator.previewCoordinator.pdfEmbeds.attach(to: webView)

        let contentView = MarkdownSplitContentView(textView: textView, webView: webView)
        scrollView.documentView = contentView
        context.coordinator.contentView = contentView

        context.coordinator.editorCoordinator.onContentHeightChanged = { [weak contentView] in
            contentView?.updateLayout()
        }
        context.coordinator.previewCoordinator.onMeasuredContentHeight = { [weak contentView] height in
            contentView?.updatePreviewHeight(height)
        }
        context.coordinator.observeViewportResize(in: scrollView)
        context.coordinator.editorCoordinator.observeScrollView(scrollView)
        context.coordinator.editorCoordinator.observeUndoManager(textView.isolatedUndoManager)

        var splitPreview = preview
        splitPreview.isUnifiedSplit = true
        splitPreview.configurePDFEmbeds(context.coordinator.previewCoordinator)
        splitPreview.loadHTML(into: webView, coordinator: context.coordinator.previewCoordinator, immediate: true)

        context.coordinator.editorCoordinator.applyHighlighting(to: textView, cursor: textView.selectedRange().location)
        contentView.updateLayout()
        editor.controller?.editorDidMount()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let contentView = scrollView.documentView as? MarkdownSplitContentView else { return }
        context.coordinator.editorCoordinator.clickMonitor?.onClick = editor.onDocumentClick
        editor.applyUpdates(to: contentView.textView, coordinator: context.coordinator.editorCoordinator)

        var splitPreview = preview
        splitPreview.isUnifiedSplit = true
        splitPreview.updateWebView(contentView.webView, coordinator: context.coordinator.previewCoordinator)
        contentView.updateLayout()
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.removeObservers()
        if let contentView = scrollView.documentView as? MarkdownSplitContentView {
            contentView.textView.delegate = nil
            coordinator.editorCoordinator.parent.controller?.detachEditor(contentView.textView)
            MarkdownWebPreviewView.dismantleNSView(contentView.webView, coordinator: coordinator.previewCoordinator)
        }
        coordinator.editorCoordinator.clickMonitor = nil
        coordinator.editorCoordinator.onContentHeightChanged = nil
        coordinator.previewCoordinator.onMeasuredContentHeight = nil
    }

    @MainActor
    final class Coordinator {
        let editorCoordinator: MarkdownEditorView.Coordinator
        let previewCoordinator: MarkdownWebPreviewView.Coordinator
        weak var contentView: MarkdownSplitContentView?
        nonisolated(unsafe) private var resizeObserver: NSObjectProtocol?

        init(editorCoordinator: MarkdownEditorView.Coordinator, previewCoordinator: MarkdownWebPreviewView.Coordinator) {
            self.editorCoordinator = editorCoordinator
            self.previewCoordinator = previewCoordinator
        }

        deinit {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
            }
        }

        func observeViewportResize(in scrollView: NSScrollView) {
            removeObservers()
            scrollView.contentView.postsFrameChangedNotifications = true
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.contentView?.updateLayout()
                    if let webView = self?.contentView?.webView {
                        self?.previewCoordinator.reportUnifiedHeight(in: webView)
                    }
                }
            }
        }

        func removeObservers() {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
                self.resizeObserver = nil
            }
        }
    }
}
