import Foundation
import UniformTypeIdentifiers

// MARK: - Workspace Color

/// Soothing, eye-friendly accent colors for workspaces.
public enum WorkspaceColor: String, CaseIterable, Codable, Sendable, Identifiable {
    case sage
    case slate
    case ocean
    case sand
    case lavender
    case rose
    case amber
    case mist

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sage: "Green"
        case .slate: "Gray"
        case .ocean: "Blue"
        case .sand: "Yellow"
        case .lavender: "Purple"
        case .rose: "Pink"
        case .amber: "Orange"
        case .mist: "Teal"
        }
    }

    /// RGB tuple (0...1) so PreviewCore stays decoupled from SwiftUI/AppKit.
    public var rgb: (red: Double, green: Double, blue: Double) {
        switch self {
        case .sage: (0.38, 0.65, 0.48)
        case .slate: (0.48, 0.52, 0.58)
        case .ocean: (0.30, 0.56, 0.80)
        case .sand: (0.82, 0.72, 0.34)
        case .lavender: (0.58, 0.48, 0.78)
        case .rose: (0.82, 0.48, 0.58)
        case .amber: (0.84, 0.56, 0.30)
        case .mist: (0.34, 0.65, 0.66)
        }
    }
}

// MARK: - Document Tag

/// Study workflow tag for documents inside a workspace.
public enum DocumentTag: String, CaseIterable, Codable, Sendable, Identifiable {
    case none
    case todo
    case doing
    case done

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: "No Tag"
        case .todo: "Todo"
        case .doing: "Doing"
        case .done: "Done"
        }
    }

    public var symbolName: String {
        switch self {
        case .none: "tag"
        case .todo: "circle"
        case .doing: "circle.lefthalf.filled"
        case .done: "checkmark.circle.fill"
        }
    }
}

// MARK: - Document Kind

/// Supported native document formats in Preview++.
public enum DocumentKind: String, Codable, Sendable {
    case pdf
    case markdown
    case epub
    case image
    case graph
    case unsupported

    public static let searchableKinds: [Self] = [.pdf, .markdown, .epub, .image]
    public static let defaultSearchKinds: Set<Self> = [.pdf, .markdown, .epub]
    private static let kindsByExtension = Dictionary(uniqueKeysWithValues:
        searchableKinds.flatMap { kind in kind.filenameExtensions.map { ($0, kind) } }
    )

    public var searchLabel: String {
        switch self {
        case .pdf: "PDF"
        case .markdown: "Markdown"
        case .epub: "EPUB"
        case .image: "Images"
        case .graph: "Graph"
        case .unsupported: "Unsupported"
        }
    }

    public var filenameExtensions: [String] {
        switch self {
        case .pdf: ["pdf"]
        case .markdown: ["md", "markdown", "mdown", "mkd"]
        case .epub: ["epub"]
        case .image: ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp", "svg"]
        case .graph: []
        case .unsupported: []
        }
    }

    public var systemImage: String {
        switch self {
        case .pdf: "doc.richtext"
        case .markdown: "doc.text"
        case .epub: "book.closed"
        case .image: "photo"
        case .graph: "point.3.connected.trianglepath.dotted"
        case .unsupported: "doc"
        }
    }

    public static func detect(for url: URL) -> DocumentKind {
        if url.scheme?.lowercased() == "previewpp", url.host?.lowercased() == "graph" {
            return .graph
        }
        let ext = url.pathExtension.lowercased()
        if let kind = kindsByExtension[ext] {
            return kind
        }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .pdf) { return .pdf }
            if type.conforms(to: .epub) { return .epub }
            if type.conforms(to: .image) { return .image }
        }
        return .unsupported
    }
}

// MARK: - Workspace

/// An isolated study/project context with its own color, folder root, tags, and persisted tabs.
public struct Workspace: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var rootPath: String?
    public var color: WorkspaceColor
    public var createdAt: Date
    public var lastOpenedAt: Date
    public var sortOrder: Int
    public var number: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        rootPath: String? = nil,
        color: WorkspaceColor = .sage,
        createdAt: Date = Date(),
        lastOpenedAt: Date = Date(),
        sortOrder: Int = 0,
        number: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.rootPath = rootPath
        self.color = color
        self.createdAt = createdAt
        self.lastOpenedAt = lastOpenedAt
        self.sortOrder = sortOrder
        self.number = number
    }

    public var rootURL: URL? {
        rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
}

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
    public var zoomMode: TabZoomMode
    public var isPinned: Bool
    public var orderIndex: Int
    public var lastAccessedAt: Date
    public var splitGroupID: UUID?
    /// Relative width within the split group. Tab order determines the order of its panes.
    public var splitWeight: Double?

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
        isPinned: Bool = false,
        orderIndex: Int = 0,
        lastAccessedAt: Date = Date(),
        splitGroupID: UUID? = nil,
        splitWeight: Double? = nil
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
        self.isPinned = isPinned
        self.orderIndex = orderIndex
        self.lastAccessedAt = lastAccessedAt
        self.splitGroupID = splitGroupID
        self.splitWeight = splitWeight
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

// MARK: - Workspace UI State

/// Layout and session restoration state for a workspace window.
public struct WorkspaceUIState: Codable, Hashable, Sendable {
    public let workspaceID: UUID
    public var activeTabID: UUID?
    public var focusedPaneID: UUID?
    public var isLeftSidebarVisible: Bool
    public var isRightInspectorVisible: Bool
    public var activeTagFilter: DocumentTag?
    public var leftScrollOffsetY: Double
    public var rightScrollOffsetY: Double

    public init(
        workspaceID: UUID,
        activeTabID: UUID? = nil,
        focusedPaneID: UUID? = nil,
        isLeftSidebarVisible: Bool = true,
        isRightInspectorVisible: Bool = false,
        activeTagFilter: DocumentTag? = nil,
        leftScrollOffsetY: Double = 0,
        rightScrollOffsetY: Double = 0
    ) {
        self.workspaceID = workspaceID
        self.activeTabID = activeTabID
        self.focusedPaneID = focusedPaneID
        self.isLeftSidebarVisible = isLeftSidebarVisible
        self.isRightInspectorVisible = isRightInspectorVisible
        self.activeTagFilter = activeTagFilter
        self.leftScrollOffsetY = leftScrollOffsetY
        self.rightScrollOffsetY = rightScrollOffsetY
    }
}

// MARK: - Saved Signature

/// Locally stored signature image data (PNG) for signing PDFs.
public struct SavedSignature: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var pngData: Data
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, pngData: Data, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.pngData = pngData
        self.createdAt = createdAt
    }
}

// MARK: - Markdown View Mode

public enum MarkdownViewMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case edit
    case split
    case preview

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .edit: "Edit"
        case .split: "Split"
        case .preview: "Preview"
        }
    }
}

// MARK: - Workspace Group

/// A curated collection of documents that can live inside a Workspace (`workspaceID != nil`)
/// or independently of any workspace directory (`workspaceID == nil`).
public struct WorkspaceGroup: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var workspaceID: UUID?
    public var color: WorkspaceColor
    public var filePaths: [String]
    public var createdAt: Date
    public var lastOpenedAt: Date
    public var sortOrder: Int

    public init(
        id: UUID = UUID(),
        name: String,
        workspaceID: UUID? = nil,
        color: WorkspaceColor = .ocean,
        filePaths: [String] = [],
        createdAt: Date = Date(),
        lastOpenedAt: Date = Date(),
        sortOrder: Int = 0
    ) {
        self.id = id
        self.name = name
        self.workspaceID = workspaceID
        self.color = color
        self.filePaths = filePaths
        self.createdAt = createdAt
        self.lastOpenedAt = lastOpenedAt
        self.sortOrder = sortOrder
    }

    public var isIndependent: Bool {
        workspaceID == nil
    }

    public func headerTitle(parentWorkspaceName: String?) -> String {
        if !isIndependent, let parentWorkspaceName, !parentWorkspaceName.isEmpty {
            return "\(parentWorkspaceName) >> \(name)"
        }
        return name
    }
}

// MARK: - Default PDF Display Mode

public enum DefaultPDFDisplayMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case singlePage
    case singlePageContinuous
    case twoUp
    case twoUpContinuous

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .singlePage: "Single Page"
        case .singlePageContinuous: "Continuous Scroll"
        case .twoUp: "Two Pages"
        case .twoUpContinuous: "Two Pages Continuous"
        }
    }
}

// MARK: - App Settings

public enum PDFOpenZoom: String, CaseIterable, Identifiable, Codable, Sendable {
    case fitHeight, fitWidth, oneHundredPercent, originalSize

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fitHeight: "Fit Height"
        case .fitWidth: "Fit Width"
        case .oneHundredPercent: "100%"
        case .originalSize: "Original Size"
        }
    }
}

public enum AttachmentFolderMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case rootAttachments
    case customFolder
    case sameAsNote

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rootAttachments: "Workspace root (attachments/)"
        case .customFolder: "Custom folder in workspace"
        case .sameAsNote: "Same folder as note"
        }
    }
}

public enum MarkdownAttachmentLinkFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case wikilink
    case markdown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wikilink: "Wikilink (![[file.png]])"
        case .markdown: "Markdown (![](path))"
        }
    }
}

/// Global application preferences persisted in SQLite.
public struct AppSettings: Codable, Hashable, Sendable {
    /// Global kill-switch to disable all AI features (Phase 2 Markitdown MCP & Phase 3 LLM).
    public var isAIEnabled: Bool
    public var defaultMarkdownViewMode: MarkdownViewMode
    public var defaultWorkspaceSidebarSpace: SidebarSpace
    public var defaultIndependentSidebarSpace: SidebarSpace
    public var hiddenSidebarSpaces: Set<SidebarSpace>
    public var defaultShowLeftSidebar: Bool
    public var defaultShowRightInspector: Bool
    public var defaultPDFDisplayMode: DefaultPDFDisplayMode
    public var portraitPDFOpenZoom: PDFOpenZoom
    public var landscapePDFOpenZoom: PDFOpenZoom
    public var defaultShowPDFThumbnails: Bool
    public var searchKinds: Set<DocumentKind>
    public var lastActiveWorkspaceID: UUID?
    public var lastActiveGroupID: UUID?
    public var attachmentFolderMode: AttachmentFolderMode
    public var customAttachmentFolderName: String
    public var markdownLinkFormat: MarkdownAttachmentLinkFormat
    public var loadRemoteMarkdownImages: Bool
    public var livePreviewImagesInEditMode: Bool

    public init(
        isAIEnabled: Bool = false,
        defaultMarkdownViewMode: MarkdownViewMode = .split,
        defaultWorkspaceSidebarSpace: SidebarSpace = .directory,
        defaultIndependentSidebarSpace: SidebarSpace = .outline,
        hiddenSidebarSpaces: Set<SidebarSpace> = [],
        defaultShowLeftSidebar: Bool = true,
        defaultShowRightInspector: Bool = false,
        defaultPDFDisplayMode: DefaultPDFDisplayMode = .singlePageContinuous,
        portraitPDFOpenZoom: PDFOpenZoom = .fitHeight,
        landscapePDFOpenZoom: PDFOpenZoom = .fitHeight,
        defaultShowPDFThumbnails: Bool = false,
        searchKinds: Set<DocumentKind> = DocumentKind.defaultSearchKinds,
        lastActiveWorkspaceID: UUID? = nil,
        lastActiveGroupID: UUID? = nil,
        attachmentFolderMode: AttachmentFolderMode = .rootAttachments,
        customAttachmentFolderName: String = "attachments",
        markdownLinkFormat: MarkdownAttachmentLinkFormat = .wikilink,
        loadRemoteMarkdownImages: Bool = false,
        livePreviewImagesInEditMode: Bool = true
    ) {
        self.isAIEnabled = isAIEnabled
        self.defaultMarkdownViewMode = defaultMarkdownViewMode
        self.defaultWorkspaceSidebarSpace = defaultWorkspaceSidebarSpace
        self.defaultIndependentSidebarSpace = defaultIndependentSidebarSpace
        self.hiddenSidebarSpaces = hiddenSidebarSpaces
        self.defaultShowLeftSidebar = defaultShowLeftSidebar
        self.defaultShowRightInspector = defaultShowRightInspector
        self.defaultPDFDisplayMode = defaultPDFDisplayMode
        self.portraitPDFOpenZoom = portraitPDFOpenZoom
        self.landscapePDFOpenZoom = landscapePDFOpenZoom
        self.defaultShowPDFThumbnails = defaultShowPDFThumbnails
        self.searchKinds = searchKinds
        self.lastActiveWorkspaceID = lastActiveWorkspaceID
        self.lastActiveGroupID = lastActiveGroupID
        self.attachmentFolderMode = attachmentFolderMode
        self.customAttachmentFolderName = customAttachmentFolderName
        self.markdownLinkFormat = markdownLinkFormat
        self.loadRemoteMarkdownImages = loadRemoteMarkdownImages
        self.livePreviewImagesInEditMode = livePreviewImagesInEditMode
    }

    public var visibleSidebarSpaces: [SidebarSpace] {
        SidebarSpace.allCases.filter { !hiddenSidebarSpaces.contains($0) }
    }

    public func visibleSidebarSpace(preferred: SidebarSpace) -> SidebarSpace? {
        hiddenSidebarSpaces.contains(preferred) ? visibleSidebarSpaces.first : preferred
    }
}

// MARK: - File Tree Node

/// Lightweight representation of a workspace folder or supported file for the left sidebar.
public struct FileTreeNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let kind: DocumentKind
    public var children: [FileTreeNode]

    public init(
        url: URL,
        isDirectory: Bool,
        kind: DocumentKind,
        children: [FileTreeNode] = []
    ) {
        self.id = url.standardizedFileURL.path
        self.url = url.standardizedFileURL
        self.name = url.lastPathComponent
        self.isDirectory = isDirectory
        self.kind = kind
        self.children = children
    }

    public static func orderedByName(_ lhs: FileTreeNode, _ rhs: FileTreeNode) -> Bool {
        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
        let comparison = lhs.name.localizedStandardCompare(rhs.name)
        return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
    }
}

// MARK: - Sidebar Spaces (Arc-style bottom switcher)

public enum SidebarSpace: String, CaseIterable, Codable, Sendable, Identifiable {
    case directory
    case pdfPages
    case notes
    case outline
    case verticalTabs

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .directory: "Files"
        case .pdfPages: "Pages"
        case .notes: "Notes"
        case .outline: "Sections"
        case .verticalTabs: "Tabs"
        }
    }

    public var symbolName: String {
        switch self {
        case .directory: "books.vertical"
        case .pdfPages: "pencil"
        case .notes: "brain"
        case .outline: "pin"
        case .verticalTabs: "eye"
        }
    }
}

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
    public var epubChapterIndex: Int?
    public var orderIndex: Int
    public var splitGroupID: UUID?
    public var splitWeight: Double?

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
        epubChapterIndex: Int? = nil,
        orderIndex: Int = 0,
        splitGroupID: UUID? = nil,
        splitWeight: Double? = nil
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
        self.epubChapterIndex = epubChapterIndex
        self.orderIndex = orderIndex
        self.splitGroupID = splitGroupID
        self.splitWeight = splitWeight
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
