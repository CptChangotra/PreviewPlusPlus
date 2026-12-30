import Foundation

// MARK: - Markdown View Mode

public enum MarkdownViewMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case edit
    case readOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .edit: "Edit"
        case .readOnly: "Read Only"
        }
    }

    /// Every retired layout included an editor or opened in one, so it stays editable.
    public static func migrating(rawValue: String?) -> MarkdownViewMode? {
        guard let rawValue else { return nil }
        switch rawValue {
        case "edit", "split", "preview": return .edit
        case "readOnly": return .readOnly
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let mode = Self.migrating(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown MarkdownViewMode raw value: \(raw)"
            )
        }
        self = mode
    }
}

// MARK: - Markdown Content Width

public enum MarkdownContentWidth: String, CaseIterable, Codable, Sendable, Identifiable {
    case readable
    case fullWidth

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .readable: "Readable"
        case .fullWidth: "Full width"
        }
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
    case assetsSubfolder
    case documentAssets

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rootAttachments: "Workspace root (attachments/)"
        case .customFolder: "Custom folder in workspace"
        case .sameAsNote: "Same folder as document"
        case .assetsSubfolder: "assets/ subfolder"
        case .documentAssets: "<document name>.assets/ subfolder"
        }
    }

    public static let imagePasteCases: [AttachmentFolderMode] = [
        .sameAsNote,
        .assetsSubfolder,
        .documentAssets
    ]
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
    /// Global kill-switch to disable all AI features.
    public var isAIEnabled: Bool
    /// The chat site Ask opens. `nil` until the user first picks one.
    public var askProviderID: String?
    /// What PDFs are translated into. `nil` follows the Mac's own language.
    public var translationLanguageID: String?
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
    public var imagePasteFolderMode: AttachmentFolderMode
    public var markdownLinkFormat: MarkdownAttachmentLinkFormat
    public var loadRemoteMarkdownImages: Bool
    public var livePreviewImagesInEditMode: Bool
    public var defaultMarkdownContentWidth: MarkdownContentWidth
    public var renderHTMLInMarkdown: Bool
    /// Where today's note goes. Empty for the workspace folder itself.
    public var dailyNoteFolder: String
    /// Written as in Obsidian, such as `YYYY-MM-DD`. A slash makes a folder.
    public var dailyNoteFormat: String
    /// The name of a note in the templates folder. Empty for none.
    public var dailyNoteTemplate: String
    public var templatesFolder: String
    /// The language spoken in recordings. Empty for the one of this Mac, `noTranscript` for none.
    public var transcriptLanguage: String
    public static let noTranscript = "none"
    /// Workspaces listed when the Dock icon is right-clicked.
    public var dockWorkspaceIDs: Set<UUID>

    public init(
        isAIEnabled: Bool = false,
        askProviderID: String? = nil,
        translationLanguageID: String? = nil,
        defaultMarkdownViewMode: MarkdownViewMode = .edit,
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
        imagePasteFolderMode: AttachmentFolderMode = .documentAssets,
        markdownLinkFormat: MarkdownAttachmentLinkFormat = .wikilink,
        loadRemoteMarkdownImages: Bool = false,
        livePreviewImagesInEditMode: Bool = true,
        defaultMarkdownContentWidth: MarkdownContentWidth = .readable,
        renderHTMLInMarkdown: Bool = true,
        dailyNoteFolder: String = "",
        dailyNoteFormat: String = AppSettings.standardDailyNoteFormat,
        dailyNoteTemplate: String = "",
        templatesFolder: String = "Templates",
        transcriptLanguage: String = "",
        dockWorkspaceIDs: Set<UUID> = []
    ) {
        self.isAIEnabled = isAIEnabled
        self.askProviderID = askProviderID
        self.translationLanguageID = translationLanguageID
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
        self.imagePasteFolderMode = imagePasteFolderMode
        self.markdownLinkFormat = markdownLinkFormat
        self.loadRemoteMarkdownImages = loadRemoteMarkdownImages
        self.livePreviewImagesInEditMode = livePreviewImagesInEditMode
        self.defaultMarkdownContentWidth = defaultMarkdownContentWidth
        self.renderHTMLInMarkdown = renderHTMLInMarkdown
        self.dailyNoteFolder = dailyNoteFolder
        self.dailyNoteFormat = dailyNoteFormat
        self.dailyNoteTemplate = dailyNoteTemplate
        self.templatesFolder = templatesFolder
        self.transcriptLanguage = transcriptLanguage
        self.dockWorkspaceIDs = dockWorkspaceIDs
    }

    public static let standardDailyNoteFormat = "YYYY-MM-DD"

    public var visibleSidebarSpaces: [SidebarSpace] {
        SidebarSpace.allCases.filter { !hiddenSidebarSpaces.contains($0) }
    }

    public func visibleSidebarSpace(preferred: SidebarSpace) -> SidebarSpace? {
        hiddenSidebarSpaces.contains(preferred) ? visibleSidebarSpaces.first : preferred
    }
}
