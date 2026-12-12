import Foundation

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
