import Foundation

extension WorkspaceStore {
    // MARK: - Groups (Workspace-Scoped & Independent)

    public func fetchGroups() throws -> [WorkspaceGroup] {
        let groups = try db.query("""
            SELECT id, name, workspace_id, color, created_at, last_opened_at, sort_order
            FROM workspace_groups
            ORDER BY sort_order ASC, last_opened_at DESC;
            """) { row in
            WorkspaceGroup(
                id: UUID(uuidString: row.string(at: 0) ?? "") ?? UUID(),
                name: row.string(at: 1) ?? "Group",
                workspaceID: row.string(at: 2).flatMap(UUID.init(uuidString:)),
                color: WorkspaceColor(rawValue: row.string(at: 3) ?? "") ?? .ocean,
                filePaths: [],
                createdAt: Date(timeIntervalSince1970: row.double(at: 4)),
                lastOpenedAt: Date(timeIntervalSince1970: row.double(at: 5)),
                sortOrder: row.int(at: 6)
            )
        }

        guard !groups.isEmpty else { return [] }
        let files = try db.query("""
            SELECT group_id, file_path FROM group_files
            ORDER BY group_id, order_index ASC;
            """) { row in
            (id: row.string(at: 0) ?? "", path: row.string(at: 1) ?? "")
        }
        var pathsByGroup: [String: [String]] = [:]
        for file in files where !file.path.isEmpty {
            pathsByGroup[file.id, default: []].append(file.path)
        }
        return groups.map { group in
            var group = group
            group.filePaths = pathsByGroup[group.id.uuidString] ?? []
            return group
        }
    }

    public func saveGroup(_ group: WorkspaceGroup) throws {
        try db.inTransaction {
            try db.execute("""
                INSERT INTO workspace_groups (id, name, workspace_id, color, created_at, last_opened_at, sort_order)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    workspace_id = excluded.workspace_id,
                    color = excluded.color,
                    last_opened_at = excluded.last_opened_at,
                    sort_order = excluded.sort_order;
                """, bindings: [
                    .text(group.id.uuidString),
                    .text(group.name),
                    group.workspaceID.map { .text($0.uuidString) } ?? .null,
                    .text(group.color.rawValue),
                    .real(group.createdAt.timeIntervalSince1970),
                    .real(group.lastOpenedAt.timeIntervalSince1970),
                    .integer(Int64(group.sortOrder))
                ])

            try db.execute("DELETE FROM group_files WHERE group_id = ?;", bindings: [.text(group.id.uuidString)])
            try db.executeBatch("""
                INSERT OR IGNORE INTO group_files (group_id, file_path, order_index)
                VALUES (?, ?, ?);
                """, bindings: group.filePaths.enumerated().lazy.map { index, path in
                let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
                return [.text(group.id.uuidString), .text(normalized), .integer(Int64(index))]
            })
        }
    }

    public func deleteGroup(id: UUID) throws {
        try db.execute("DELETE FROM workspace_groups WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    public func fetchGroupUIState(
        for groupID: UUID,
        defaultLeftSidebarVisible: Bool = true,
        defaultRightInspectorVisible: Bool = false
    ) throws -> WorkspaceUIState {
        let rows = try db.query("""
            SELECT active_tab_id, focused_pane_id, left_sidebar_visible, right_inspector_visible,
                   active_tag_filter, left_scroll_offset, right_scroll_offset,
                   window_x, window_y, window_width, window_height,
                   is_full_screen, left_sidebar_width, right_inspector_width
            FROM group_ui_state
            WHERE group_id = ?;
            """, bindings: [.text(groupID.uuidString)]) { row in
            let frame = Self.decodeWindowFrame(
                x: row.optionalDouble(at: 7),
                y: row.optionalDouble(at: 8),
                width: row.optionalDouble(at: 9),
                height: row.optionalDouble(at: 10)
            )
            let leftW = row.optionalDouble(at: 12) ?? WorkspaceUIState.defaultLeftSidebarWidth
            let rightW = row.optionalDouble(at: 13) ?? WorkspaceUIState.defaultRightInspectorWidth
            return WorkspaceUIState(
                workspaceID: groupID,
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
                rightInspectorWidth: rightW > 0 ? rightW : WorkspaceUIState.defaultRightInspectorWidth
            )
        }
        return rows.first ?? WorkspaceUIState(
            workspaceID: groupID,
            isLeftSidebarVisible: defaultLeftSidebarVisible,
            isRightInspectorVisible: defaultRightInspectorVisible
        )
    }

    public func saveGroupUIState(_ state: WorkspaceUIState, for groupID: UUID) throws {
        try db.execute("""
            INSERT INTO group_ui_state (
                group_id, active_tab_id, focused_pane_id, left_sidebar_visible,
                right_inspector_visible, active_tag_filter, left_scroll_offset, right_scroll_offset,
                window_x, window_y, window_width, window_height,
                is_full_screen, left_sidebar_width, right_inspector_width
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(group_id) DO UPDATE SET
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
                right_inspector_width = excluded.right_inspector_width;
            """, bindings: [
                .text(groupID.uuidString),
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
                .real(state.rightInspectorWidth)
            ])
    }

    public func fetchGroupTags(for groupID: UUID) throws -> [String: DocumentTag] {
        let pairs = try db.query("""
            SELECT file_path, tag FROM group_document_tags WHERE group_id = ?;
            """, bindings: [.text(groupID.uuidString)]) { row in
            (row.string(at: 0) ?? "", DocumentTag(rawValue: row.string(at: 1) ?? "") ?? .none)
        }
        var result: [String: DocumentTag] = [:]
        for (path, tag) in pairs where tag != .none {
            result[path] = tag
        }
        return result
    }

    public func setGroupTag(_ tag: DocumentTag, for filePath: String, in groupID: UUID) throws {
        let normalizedPath = URL(fileURLWithPath: filePath).standardizedFileURL.path
        if tag == .none {
            try db.execute("""
                DELETE FROM group_document_tags WHERE group_id = ? AND file_path = ?;
                """, bindings: [.text(groupID.uuidString), .text(normalizedPath)])
        } else {
            try db.execute("""
                INSERT INTO group_document_tags (group_id, file_path, tag, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(group_id, file_path) DO UPDATE SET
                    tag = excluded.tag,
                    updated_at = excluded.updated_at;
                """, bindings: [
                    .text(groupID.uuidString),
                    .text(normalizedPath),
                    .text(tag.rawValue),
                    .real(Date().timeIntervalSince1970)
                ])
        }
    }
}
