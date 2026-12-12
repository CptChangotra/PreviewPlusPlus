import Foundation

extension WorkspaceStore {
    // MARK: - Workspace UI State

    public func fetchUIState(
        for workspaceID: UUID,
        defaultLeftSidebarVisible: Bool = true,
        defaultRightInspectorVisible: Bool = false
    ) throws -> WorkspaceUIState {
        let rows = try db.query("""
            SELECT active_tab_id, focused_pane_id, left_sidebar_visible, right_inspector_visible,
                   active_tag_filter, left_scroll_offset, right_scroll_offset
            FROM workspace_ui_state
            WHERE workspace_id = ?;
            """, bindings: [.text(workspaceID.uuidString)]) { row in
            WorkspaceUIState(
                workspaceID: workspaceID,
                activeTabID: row.string(at: 0).flatMap(UUID.init(uuidString:)),
                focusedPaneID: row.string(at: 1).flatMap(UUID.init(uuidString:)),
                isLeftSidebarVisible: row.bool(at: 2),
                isRightInspectorVisible: row.bool(at: 3),
                activeTagFilter: row.string(at: 4).flatMap(DocumentTag.init(rawValue:)),
                leftScrollOffsetY: row.double(at: 5),
                rightScrollOffsetY: row.double(at: 6)
            )
        }
        return rows.first ?? WorkspaceUIState(
            workspaceID: workspaceID,
            isLeftSidebarVisible: defaultLeftSidebarVisible,
            isRightInspectorVisible: defaultRightInspectorVisible
        )
    }

    public func saveUIState(_ state: WorkspaceUIState) throws {
        try db.execute("""
            INSERT INTO workspace_ui_state (
                workspace_id, active_tab_id, focused_pane_id, left_sidebar_visible,
                right_inspector_visible, active_tag_filter, left_scroll_offset, right_scroll_offset
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(workspace_id) DO UPDATE SET
                active_tab_id = excluded.active_tab_id,
                focused_pane_id = excluded.focused_pane_id,
                left_sidebar_visible = excluded.left_sidebar_visible,
                right_inspector_visible = excluded.right_inspector_visible,
                active_tag_filter = excluded.active_tag_filter,
                left_scroll_offset = excluded.left_scroll_offset,
                right_scroll_offset = excluded.right_scroll_offset;
            """, bindings: [
                .text(state.workspaceID.uuidString),
                state.activeTabID.map { .text($0.uuidString) } ?? .null,
                state.focusedPaneID.map { .text($0.uuidString) } ?? .null,
                .integer(state.isLeftSidebarVisible ? 1 : 0),
                .integer(state.isRightInspectorVisible ? 1 : 0),
                state.activeTagFilter.map { .text($0.rawValue) } ?? .null,
                .real(state.leftScrollOffsetY),
                .real(state.rightScrollOffsetY)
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
