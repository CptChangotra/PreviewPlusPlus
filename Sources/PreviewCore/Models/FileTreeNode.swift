import Foundation

// MARK: - File Tree Node

/// Lightweight representation of a workspace folder or file for the left sidebar.
public struct FileTreeNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let kind: DocumentKind
    public var children: [FileTreeNode]

    public var canOpen: Bool { !isDirectory && kind != .unsupported }

    public init(
        url: URL,
        isDirectory: Bool,
        kind: DocumentKind,
        children: [FileTreeNode] = [],
        name: String? = nil
    ) {
        self.id = url.standardizedFileURL.path
        self.url = url.standardizedFileURL
        self.name = name ?? url.lastPathComponent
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
