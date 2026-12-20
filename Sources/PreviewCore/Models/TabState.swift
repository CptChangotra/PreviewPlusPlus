import Foundation

// MARK: - Tab State

/// Persisted open tab state inside a workspace so reopening resumes right where the user left off.
public struct TabState: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let workspaceID: UUID
    public var filePath: String
    public var title: String
    public var kind: DocumentKind
    public var pdfPageIndex: Int
    public var scrollOffsetY: Double
    public var zoomScale: Double
    public var pdfLayout: DefaultPDFDisplayMode?
    public var markdownLayout: MarkdownViewMode?
    /// Page appearance chosen for this tab. Nil follows the default in Settings.
    public var pdfDarkPages: Bool?
    public var zoomMode: TabZoomMode
    public var isPinned: Bool
    public var orderIndex: Int
    public var lastAccessedAt: Date
    public var splitGroupID: UUID?
    /// Relative width within the split group. Tab order determines the order of its panes.
    public var splitWeight: Double?
    public var isForeignFile: Bool = false
    public var isOpenedFromMissingOriginalCache: Bool = false
    public var foreignCacheEntry: ForeignFileCacheEntry? = nil

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        filePath: String,
        title: String? = nil,
        kind: DocumentKind? = nil,
        pdfPageIndex: Int = 0,
        scrollOffsetY: Double = 0,
        zoomScale: Double = 1.0,
        zoomMode: TabZoomMode = .fitWidth,
        pdfLayout: DefaultPDFDisplayMode? = nil,
        markdownLayout: MarkdownViewMode? = nil,
        pdfDarkPages: Bool? = nil,
        isPinned: Bool = false,
        orderIndex: Int = 0,
        lastAccessedAt: Date = Date(),
        splitGroupID: UUID? = nil,
        splitWeight: Double? = nil,
        isForeignFile: Bool = false,
        isOpenedFromMissingOriginalCache: Bool = false,
        foreignCacheEntry: ForeignFileCacheEntry? = nil
    ) {
        let url = URL(fileURLWithPath: filePath)
        self.id = id
        self.workspaceID = workspaceID
        self.filePath = filePath
        let resolvedKind = kind ?? DocumentKind.detect(for: url)
        self.title = title ?? (resolvedKind == .graph ? "Graph" : url.lastPathComponent)
        self.kind = resolvedKind
        self.pdfPageIndex = pdfPageIndex
        self.scrollOffsetY = scrollOffsetY
        self.zoomScale = zoomScale
        self.zoomMode = zoomMode
        self.pdfLayout = pdfLayout
        self.markdownLayout = markdownLayout
        self.pdfDarkPages = pdfDarkPages
        self.isPinned = isPinned
        self.orderIndex = orderIndex
        self.lastAccessedAt = lastAccessedAt
        self.splitGroupID = splitGroupID
        self.splitWeight = splitWeight
        self.isForeignFile = isForeignFile
        self.isOpenedFromMissingOriginalCache = isOpenedFromMissingOriginalCache
        self.foreignCacheEntry = foreignCacheEntry
    }

    public var isUntitled: Bool {
        filePath.hasPrefix("previewpp://untitled/")
    }

    public var fileURL: URL {
        if kind == .graph || filePath.hasPrefix("previewpp://"), let url = URL(string: filePath) {
            return url
        }
        return URL(fileURLWithPath: filePath)
    }
}

// MARK: - Split Pane State

/// Represents an individual pane in a dynamically sized multi-pane split layout.
public struct SplitPaneState: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let workspaceID: UUID
    public var tabID: UUID?
    /// Relative width ratio weight among sibling panes (dynamically normalized and clamped to minimum width).
    public var weight: Double
    public var orderIndex: Int

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        tabID: UUID? = nil,
        weight: Double = 1.0,
        orderIndex: Int = 0
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.tabID = tabID
        self.weight = max(0.05, weight)
        self.orderIndex = orderIndex
    }
}
