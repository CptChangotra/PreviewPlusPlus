import Foundation
import os

/// Reuses preview HTML without retaining a WKWebView or its rendering process.
final class MarkdownPreviewHTMLCache: Sendable {
    static let shared = MarkdownPreviewHTMLCache()
    private static let maximumEntryCost = 512 * 1024
    private let entries: OSAllocatedUnfairLock<NSCache<Key, NSString>>

    init() {
        let cache = NSCache<Key, NSString>()
        cache.countLimit = 16
        cache.totalCostLimit = 4 * 1024 * 1024
        // Keep the Objective-C cache and its entries inside the lock.
        entries = OSAllocatedUnfairLock(uncheckedState: cache)
    }

    func body(
        for markdown: String,
        context: MarkdownHTMLRenderContext,
        render: (MarkdownHTMLRenderContext) -> String
    ) -> String {
        let sourceCost = markdown.utf8.count
        guard sourceCost < Self.maximumEntryCost else { return render(context) }
        let key = Key(markdown: markdown, context: context)
        if let cached = entries.withLockUnchecked({ $0.object(forKey: key).map { $0 as String } }) {
            return cached
        }

        // Local attachments and link metadata can change while the preview is closed.
        let dependsOnWorkspace = OSAllocatedUnfairLock(initialState: false)
        var trackedContext = context
        trackedContext.onExternalDependency = { dependsOnWorkspace.withLock { $0 = true } }
        let html = render(trackedContext)
        guard !Task.isCancelled, !dependsOnWorkspace.withLock({ $0 }) else { return html }
        let cost = sourceCost + html.utf16.count * MemoryLayout<UInt16>.size
        if cost <= Self.maximumEntryCost {
            entries.withLockUnchecked { $0.setObject(html as NSString, forKey: key, cost: cost) }
        }
        return html
    }

    private final class Key: NSObject {
        let source: Data
        let isInsideWorkspace: Bool
        let loadRemoteImages: Bool
        let mapsSourceLines: Bool
        let strictBreaks: Bool
        let renderHTML: Bool

        init(markdown: String, context: MarkdownHTMLRenderContext) {
            source = Data(markdown.utf8)
            isInsideWorkspace = context.isInsideWorkspace
            loadRemoteImages = context.loadRemoteImages
            mapsSourceLines = context.mapsSourceLines
            strictBreaks = context.style.strictBreaks
            renderHTML = context.renderHTML
        }

        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(source)
            hasher.combine(isInsideWorkspace)
            hasher.combine(loadRemoteImages)
            hasher.combine(mapsSourceLines)
            hasher.combine(strictBreaks)
            hasher.combine(renderHTML)
            return hasher.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? Key else { return false }
            return source == other.source
                && isInsideWorkspace == other.isInsideWorkspace
                && loadRemoteImages == other.loadRemoteImages
                && mapsSourceLines == other.mapsSourceLines
                && strictBreaks == other.strictBreaks
                && renderHTML == other.renderHTML
        }
    }
}
