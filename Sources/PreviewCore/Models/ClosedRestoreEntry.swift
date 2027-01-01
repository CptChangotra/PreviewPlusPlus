import Foundation

// MARK: - Closed Tab & Session Restore History (Cmd+Shift+T)

public struct ClosedTabSnapshot: Codable, Equatable, Sendable {
    public var filePath: String
    public var title: String
    public var kind: DocumentKind
    public var pdfPageIndex: Int
    public var scrollOffsetY: Double
    public var zoomScale: Double
    public var zoomMode: TabZoomMode?
    public var pdfLayout: DefaultPDFDisplayMode?
    public var markdownLayout: MarkdownViewMode?
    public var pdfDarkPages: Bool?
    public var epubChapterIndex: Int?
    public var orderIndex: Int
    public var isPinned: Bool = false
    public var splitGroupID: UUID?
    public var splitWeight: Double?
    public var isForeignFile: Bool = false
    public var foreignCacheEntry: ForeignFileCacheEntry? = nil

    public init(
        filePath: String,
        title: String,
        kind: DocumentKind,
        pdfPageIndex: Int = 0,
        scrollOffsetY: Double = 0,
        zoomScale: Double = 1.0,
        zoomMode: TabZoomMode? = .fitWidth,
        pdfLayout: DefaultPDFDisplayMode? = nil,
        markdownLayout: MarkdownViewMode? = nil,
        pdfDarkPages: Bool? = nil,
        epubChapterIndex: Int? = nil,
        orderIndex: Int = 0,
        isPinned: Bool = false,
        splitGroupID: UUID? = nil,
        splitWeight: Double? = nil,
        isForeignFile: Bool = false,
        foreignCacheEntry: ForeignFileCacheEntry? = nil
    ) {
        self.filePath = filePath
        self.title = title
        self.kind = kind
        self.pdfPageIndex = pdfPageIndex
        self.scrollOffsetY = scrollOffsetY
        self.zoomScale = zoomScale
        self.zoomMode = zoomMode
        self.pdfLayout = pdfLayout
        self.markdownLayout = markdownLayout
        self.pdfDarkPages = pdfDarkPages
        self.epubChapterIndex = epubChapterIndex
        self.orderIndex = orderIndex
        self.isPinned = isPinned
        self.splitGroupID = splitGroupID
        self.splitWeight = splitWeight
        self.isForeignFile = isForeignFile
        self.foreignCacheEntry = foreignCacheEntry
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filePath = try c.decode(String.self, forKey: .filePath)
        title = try c.decode(String.self, forKey: .title)
        kind = try c.decode(DocumentKind.self, forKey: .kind)
        pdfPageIndex = try c.decodeIfPresent(Int.self, forKey: .pdfPageIndex) ?? 0
        scrollOffsetY = try c.decodeIfPresent(Double.self, forKey: .scrollOffsetY) ?? 0
        zoomScale = try c.decodeIfPresent(Double.self, forKey: .zoomScale) ?? 1.0
        zoomMode = try c.decodeIfPresent(TabZoomMode.self, forKey: .zoomMode)
        pdfLayout = try c.decodeIfPresent(DefaultPDFDisplayMode.self, forKey: .pdfLayout)
        markdownLayout = try c.decodeIfPresent(MarkdownViewMode.self, forKey: .markdownLayout)
        pdfDarkPages = try c.decodeIfPresent(Bool.self, forKey: .pdfDarkPages)
        epubChapterIndex = try c.decodeIfPresent(Int.self, forKey: .epubChapterIndex)
        orderIndex = try c.decodeIfPresent(Int.self, forKey: .orderIndex) ?? 0
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        splitGroupID = try c.decodeIfPresent(UUID.self, forKey: .splitGroupID)
        splitWeight = try c.decodeIfPresent(Double.self, forKey: .splitWeight)
        isForeignFile = try c.decodeIfPresent(Bool.self, forKey: .isForeignFile) ?? false
        foreignCacheEntry = try c.decodeIfPresent(ForeignFileCacheEntry.self, forKey: .foreignCacheEntry)
    }

    public var fileURL: URL {
        if kind == .graph || filePath.hasPrefix("previewpp://"), let url = URL(string: filePath) {
            return url
        }
        return URL(fileURLWithPath: filePath)
    }
}

public struct ClosedSessionSnapshot: Codable, Equatable, Sendable {
    public var sessionID: UUID
    public var workspace: Workspace
    public var activeGroup: WorkspaceGroup?
    public var isTemporaryWindow: Bool
    public var tabs: [ClosedTabSnapshot]
    public var activeTabIndex: Int?
    public var externalFilePaths: [String]
    public var isLeftSidebarVisible: Bool
    public var isRightInspectorVisible: Bool

    public init(
        sessionID: UUID,
        workspace: Workspace,
        activeGroup: WorkspaceGroup? = nil,
        isTemporaryWindow: Bool,
        tabs: [ClosedTabSnapshot],
        activeTabIndex: Int? = nil,
        externalFilePaths: [String] = [],
        isLeftSidebarVisible: Bool = true,
        isRightInspectorVisible: Bool = false
    ) {
        self.sessionID = sessionID
        self.workspace = workspace
        self.activeGroup = activeGroup
        self.isTemporaryWindow = isTemporaryWindow
        self.tabs = tabs
        self.activeTabIndex = activeTabIndex
        self.externalFilePaths = externalFilePaths
        self.isLeftSidebarVisible = isLeftSidebarVisible
        self.isRightInspectorVisible = isRightInspectorVisible
    }
}

public enum ClosedRestoreEntry: Codable, Equatable, Sendable {
    case tab(
        sessionID: UUID,
        workspaceID: UUID,
        isTemporaryWindow: Bool,
        group: WorkspaceGroup?,
        tab: ClosedTabSnapshot
    )
    case session(ClosedSessionSnapshot)
}
