import Foundation
import PreviewCore

public struct MarkdownResolvedLinkMeta: Equatable, Sendable {
    public let isResolved: Bool
    public let tooltipPath: String?
    /// The file it leads to, shown when the link is ⌘-hovered.
    public let url: URL?

    public init(isResolved: Bool, tooltipPath: String? = nil, url: URL? = nil) {
        self.isResolved = isResolved
        self.tooltipPath = tooltipPath
        self.url = url
    }
}

public struct MarkdownHTMLRenderContext: Sendable {
    var mapsSourceLines = false
    /// Pictures beside the note can't be read, and there is no window to load remote ones in.
    var readsOnlyTheNote = false
    var style = MarkdownStyle()
    var accent = "-apple-system-control-accent"
    public let baseDirectoryURL: URL?
    public let workspaceRootURL: URL?
    public let isInsideWorkspace: Bool
    public let loadRemoteImages: Bool
    public let contentWidth: MarkdownContentWidth
    public let renderHTML: Bool
    public let resolveImageURL: (@Sendable (String, Bool) -> URL?)?
    public let resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?
    var onExternalDependency: (@Sendable () -> Void)?
    /// The embedded notes around this text, so that notes which show each other come to an end.
    var embedPath: [String] = []

    func linkMeta(for target: String, isWikilink: Bool) -> MarkdownResolvedLinkMeta? {
        onExternalDependency?()
        return resolveLinkMeta?(target, isWikilink)
    }

    public init(
        baseDirectoryURL: URL? = nil,
        workspaceRootURL: URL? = nil,
        isInsideWorkspace: Bool = true,
        loadRemoteImages: Bool = false,
        contentWidth: MarkdownContentWidth = .readable,
        renderHTML: Bool = true,
        resolveImageURL: (@Sendable (String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil
    ) {
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceRootURL = workspaceRootURL
        self.isInsideWorkspace = isInsideWorkspace
        self.loadRemoteImages = loadRemoteImages
        self.contentWidth = contentWidth
        self.renderHTML = renderHTML
        self.resolveImageURL = resolveImageURL
        self.resolveLinkMeta = resolveLinkMeta
    }

    /// The local file a picture path points at, or nil without a folder to look in or outside the workspace.
    func localImageFile(_ path: String, isWikilink: Bool, relativeTo baseDirectoryURL: URL?) -> URL? {
        if let resolveImageURL { return resolveImageURL(path, isWikilink) }
        guard let baseDirectoryURL else { return nil }
        let baseDir = baseDirectoryURL.hasDirectoryPath
            ? baseDirectoryURL
            : URL(fileURLWithPath: baseDirectoryURL.path, isDirectory: true)
        let candidate = URL(fileURLWithPath: path.removingPercentEncoding ?? path, relativeTo: baseDir).standardizedFileURL
        if let workspaceRootURL,
           !WorkspaceScopeGate.isInsideWorkspace(fileURL: candidate, workspaceRootURL: workspaceRootURL) {
            return nil
        }
        return candidate
    }
}
