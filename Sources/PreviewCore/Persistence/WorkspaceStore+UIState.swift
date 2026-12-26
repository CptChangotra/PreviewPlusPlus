import CoreGraphics
import Foundation

extension WorkspaceStore {
    // MARK: - Workspace UI State

    static func decodeWindowFrame(x: Double?, y: Double?, width: Double?, height: Double?) -> CGRect? {
        guard let x, let y, let width, let height,
              x.isFinite, y.isFinite, width.isFinite, height.isFinite,
              width > 0, height > 0 else {
            return nil
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    public func fetchUIState(
        for workspaceID: UUID,
        defaultLeftSidebarVisible: Bool = true,
        defaultRightInspectorVisible: Bool = false
    ) throws -> WorkspaceUIState {
        try fetchUIState(
            table: "workspace_ui_state", ownerColumn: "workspace_id", ownerID: workspaceID,
            defaultLeftSidebarVisible: defaultLeftSidebarVisible,
            defaultRightInspectorVisible: defaultRightInspectorVisible
        )
    }

    /// Workspaces and groups keep their window state in tables with the same columns.
    func fetchUIState(
        table: String,
        ownerColumn: String,
        ownerID: UUID,
        defaultLeftSidebarVisible: Bool,
        defaultRightInspectorVisible: Bool
    ) throws -> WorkspaceUIState {
        let rows = try db.query("""
            SELECT active_tab_id, focused_pane_id, left_sidebar_visible, right_inspector_visible,
                   active_tag_filter, left_scroll_offset, right_scroll_offset,
                   window_x, window_y, window_width, window_height,
                   is_full_screen, left_sidebar_width, right_inspector_width, is_focus_mode
            FROM \(table)
            WHERE \(ownerColumn) = ?;
            """, bindings: [.text(ownerID.uuidString)]) { row in
            let frame = Self.decodeWindowFrame(
                x: row.optionalDouble(at: 7),
                y: row.optionalDouble(at: 8),
                width: row.optionalDouble(at: 9),
                height: row.optionalDouble(at: 10)
            )
            let leftW = row.optionalDouble(at: 12) ?? WorkspaceUIState.defaultLeftSidebarWidth
            let rightW = row.optionalDouble(at: 13) ?? WorkspaceUIState.defaultRightInspectorWidth
            return WorkspaceUIState(
                workspaceID: ownerID,
                activeTabID: row.string(at: 0).flatMap(UUID.init(uuidString:)),
                focusedPaneID: row.string(at: 1).flatMap(UUID.init(uuidString:)),
                isLeftSidebarVisible: row.bool(at: 2),
                isRightInspectorVisible: row.bool(at: 3),
                activeTagFilter: row.string(at: 4).flatMap(DocumentTag.init(rawValue:)),
                leftScrollOffsetY: row.double(at: 5),
                rightScrollOffsetY: row.double(at: 6),
                windowFrame: frame,
                isFullScreen: row.bool(at: 11),
                leftSidebarWidth: leftW > 0 ? leftW : WorkspaceUIState.defaultLeftSidebarWidth,
                rightInspectorWidth: rightW > 0 ? rightW : WorkspaceUIState.defaultRightInspectorWidth,
                isFocusMode: row.bool(at: 14)
            )
        }
        return rows.first ?? WorkspaceUIState(
            workspaceID: ownerID,
            isLeftSidebarVisible: defaultLeftSidebarVisible,
            isRightInspectorVisible: defaultRightInspectorVisible
        )
    }

    public func saveUIState(_ state: WorkspaceUIState) throws {
        try saveUIState(state, table: "workspace_ui_state", ownerColumn: "workspace_id", ownerID: state.workspaceID)
    }

    func saveUIState(_ state: WorkspaceUIState, table: String, ownerColumn: String, ownerID: UUID) throws {
        try db.execute("""
            INSERT INTO \(table) (
                \(ownerColumn), active_tab_id, focused_pane_id, left_sidebar_visible,
                right_inspector_visible, active_tag_filter, left_scroll_offset, right_scroll_offset,
                window_x, window_y, window_width, window_height,
                is_full_screen, left_sidebar_width, right_inspector_width, is_focus_mode
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(\(ownerColumn)) DO UPDATE SET
                active_tab_id = excluded.active_tab_id,
                focused_pane_id = excluded.focused_pane_id,
                left_sidebar_visible = excluded.left_sidebar_visible,
                right_inspector_visible = excluded.right_inspector_visible,
                active_tag_filter = excluded.active_tag_filter,
                left_scroll_offset = excluded.left_scroll_offset,
                right_scroll_offset = excluded.right_scroll_offset,
                window_x = excluded.window_x,
                window_y = excluded.window_y,
                window_width = excluded.window_width,
                window_height = excluded.window_height,
                is_full_screen = excluded.is_full_screen,
                left_sidebar_width = excluded.left_sidebar_width,
                right_inspector_width = excluded.right_inspector_width,
                is_focus_mode = excluded.is_focus_mode;
            """, bindings: [
                .text(ownerID.uuidString),
                state.activeTabID.map { .text($0.uuidString) } ?? .null,
                state.focusedPaneID.map { .text($0.uuidString) } ?? .null,
                .integer(state.isLeftSidebarVisible ? 1 : 0),
                .integer(state.isRightInspectorVisible ? 1 : 0),
                state.activeTagFilter.map { .text($0.rawValue) } ?? .null,
                .real(state.leftScrollOffsetY),
                .real(state.rightScrollOffsetY),
                state.windowFrame.map { .real(Double($0.origin.x)) } ?? .null,
                state.windowFrame.map { .real(Double($0.origin.y)) } ?? .null,
                state.windowFrame.map { .real(Double($0.size.width)) } ?? .null,
                state.windowFrame.map { .real(Double($0.size.height)) } ?? .null,
                .integer(state.isFullScreen ? 1 : 0),
                .real(state.leftSidebarWidth),
                .real(state.rightInspectorWidth),
                .integer(state.isFocusMode ? 1 : 0)
            ])
    }

    // MARK: - Document Tags (todo, doing, done)

    public func fetchTags(for workspaceID: UUID) throws -> [String: DocumentTag] {
        let pairs = try db.query("""
            SELECT file_path, tag
            FROM document_tags
            WHERE workspace_id = ?;
            """, bindings: [.text(workspaceID.uuidString)]) { row in
            (row.string(at: 0) ?? "", DocumentTag(rawValue: row.string(at: 1) ?? "") ?? .none)
        }
        var result: [String: DocumentTag] = [:]
        for (path, tag) in pairs where tag != .none {
            result[path] = tag
        }
        return result
    }

    public func setTag(_ tag: DocumentTag, for filePath: String, in workspaceID: UUID) throws {
        let normalizedPath = URL(fileURLWithPath: filePath).standardizedFileURL.path
        if tag == .none {
            try db.execute("""
                DELETE FROM document_tags WHERE workspace_id = ? AND file_path = ?;
                """, bindings: [.text(workspaceID.uuidString), .text(normalizedPath)])
        } else {
            try db.execute("""
                INSERT INTO document_tags (workspace_id, file_path, tag, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(workspace_id, file_path) DO UPDATE SET
                    tag = excluded.tag,
                    updated_at = excluded.updated_at;
                """, bindings: [
                    .text(workspaceID.uuidString),
                    .text(normalizedPath),
                    .text(tag.rawValue),
                    .real(Date().timeIntervalSince1970)
                ])
        }
    }
}
