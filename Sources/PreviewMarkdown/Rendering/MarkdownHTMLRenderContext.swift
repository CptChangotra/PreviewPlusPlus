import Foundation
import PreviewCore

public struct MarkdownResolvedLinkMeta: Equatable, Sendable {
    public let isResolved: Bool
    public let tooltipPath: String?

    public init(isResolved: Bool, tooltipPath: String? = nil) {
        self.isResolved = isResolved
        self.tooltipPath = tooltipPath
    }
}

public struct MarkdownHTMLRenderContext: Sendable {
    public let baseDirectoryURL: URL?
    public let workspaceRootURL: URL?
    public let isInsideWorkspace: Bool
    public let loadRemoteImages: Bool
    public let contentWidth: MarkdownContentWidth
    public let renderHTML: Bool
    public let resolveImageURL: (@Sendable (String, Bool) -> URL?)?
    public let resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?
    var onExternalDependency: (@Sendable () -> Void)?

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
}
