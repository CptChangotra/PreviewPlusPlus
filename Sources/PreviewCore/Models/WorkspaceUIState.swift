import CoreGraphics
import Foundation

// MARK: - Workspace UI State

/// Layout and session restoration state for a workspace window.
public struct WorkspaceUIState: Codable, Hashable, Sendable {
    public static let defaultLeftSidebarWidth: Double = 244
    public static let defaultRightInspectorWidth: Double = 252

    public let workspaceID: UUID
    public var activeTabID: UUID?
    public var focusedPaneID: UUID?
    public var isLeftSidebarVisible: Bool
    public var isRightInspectorVisible: Bool
    public var activeTagFilter: DocumentTag?
    public var leftScrollOffsetY: Double
    public var rightScrollOffsetY: Double
    public var windowFrame: CGRect?
    public var isFullScreen: Bool
    public var leftSidebarWidth: Double
    public var rightInspectorWidth: Double
    public var isFocusMode: Bool

    public init(
        workspaceID: UUID,
        activeTabID: UUID? = nil,
        focusedPaneID: UUID? = nil,
        isLeftSidebarVisible: Bool = true,
        isRightInspectorVisible: Bool = false,
        activeTagFilter: DocumentTag? = nil,
        leftScrollOffsetY: Double = 0,
        rightScrollOffsetY: Double = 0,
        windowFrame: CGRect? = nil,
        isFullScreen: Bool = false,
        leftSidebarWidth: Double = WorkspaceUIState.defaultLeftSidebarWidth,
        rightInspectorWidth: Double = WorkspaceUIState.defaultRightInspectorWidth,
        isFocusMode: Bool = false
    ) {
        self.workspaceID = workspaceID
        self.activeTabID = activeTabID
        self.focusedPaneID = focusedPaneID
        self.isLeftSidebarVisible = isLeftSidebarVisible
        self.isRightInspectorVisible = isRightInspectorVisible
        self.activeTagFilter = activeTagFilter
        self.leftScrollOffsetY = leftScrollOffsetY
        self.rightScrollOffsetY = rightScrollOffsetY
        self.windowFrame = windowFrame
        self.isFullScreen = isFullScreen
        self.leftSidebarWidth = leftSidebarWidth
        self.rightInspectorWidth = rightInspectorWidth
        self.isFocusMode = isFocusMode
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(workspaceID)
        hasher.combine(activeTabID)
        hasher.combine(focusedPaneID)
        hasher.combine(isLeftSidebarVisible)
        hasher.combine(isRightInspectorVisible)
        hasher.combine(activeTagFilter)
        hasher.combine(leftScrollOffsetY)
        hasher.combine(rightScrollOffsetY)
        if let windowFrame {
            hasher.combine(true)
            hasher.combine(Double(windowFrame.origin.x))
            hasher.combine(Double(windowFrame.origin.y))
            hasher.combine(Double(windowFrame.size.width))
            hasher.combine(Double(windowFrame.size.height))
        } else {
            hasher.combine(false)
        }
        hasher.combine(isFullScreen)
        hasher.combine(leftSidebarWidth)
        hasher.combine(rightInspectorWidth)
        hasher.combine(isFocusMode)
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

    /// The name in the menu and on the button's hover label, where there is room for more than one word.
    public var fullTitle: String {
        switch self {
        case .directory: "Files"
        case .pdfPages: "Pages Grid"
        case .notes: "Highlights & Notes"
        case .outline: "Table of Sections"
        case .verticalTabs: "Vertical Tabs"
        }
    }

    /// Pressed with Option to open the space.
    public var shortcutKey: Character {
        switch self {
        case .directory: "1"
        case .pdfPages: "2"
        case .notes: "3"
        case .outline: "4"
        case .verticalTabs: "5"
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
