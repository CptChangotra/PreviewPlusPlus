import Foundation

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
