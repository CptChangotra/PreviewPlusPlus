import Foundation

extension WorkspaceStore {
    // MARK: - Tabs

    public func fetchTabs(for workspaceID: UUID) throws -> [TabState] {
        try fetchTabs(in: .workspace, ownerID: workspaceID)
    }

    public func fetchGroupTabs(for groupID: UUID) throws -> [TabState] {
        try fetchTabs(in: .group, ownerID: groupID)
    }

    public func saveTabs(
        _ tabs: [TabState], for workspaceID: UUID, uiState: WorkspaceUIState? = nil
    ) throws {
        try saveTabs(tabs, in: .workspace, ownerID: workspaceID, uiState: uiState)
    }

    public func saveGroupTabs(
        _ tabs: [TabState], for groupID: UUID, uiState: WorkspaceUIState? = nil
    ) throws {
        try saveTabs(tabs, in: .group, ownerID: groupID, uiState: uiState)
    }

    private enum TabScope {
        case workspace, group

        var tabTable: String {
            switch self {
            case .workspace: "workspace_tabs"
            case .group: "group_tabs"
            }
        }

        var paneTable: String {
            switch self {
            case .workspace: "workspace_split_panes"
            case .group: "group_split_panes"
            }
        }

        var ownerColumn: String {
            switch self {
            case .workspace: "workspace_id"
            case .group: "group_id"
            }
        }
    }

    private func fetchTabs(in scope: TabScope, ownerID: UUID) throws -> [TabState] {
        try db.query("""
            SELECT id, \(scope.ownerColumn), file_path, title, kind, pdf_page_index, scroll_offset_y,
                   zoom_scale, is_pinned, order_index, last_accessed_at, split_group_id, split_weight, zoom_mode, pdf_layout, markdown_layout, pdf_dark_pages
            FROM \(scope.tabTable)
            WHERE \(scope.ownerColumn) = ?
            ORDER BY order_index ASC, last_accessed_at DESC;
            """, bindings: [.text(ownerID.uuidString)]) { row in
            TabState(
                id: UUID(uuidString: row.string(at: 0) ?? "") ?? UUID(),
                workspaceID: UUID(uuidString: row.string(at: 1) ?? "") ?? ownerID,
                filePath: row.string(at: 2) ?? "",
                title: row.string(at: 3),
                kind: DocumentKind(rawValue: row.string(at: 4) ?? "") ?? .unsupported,
                pdfPageIndex: row.int(at: 5),
                scrollOffsetY: row.double(at: 6),
                zoomScale: row.double(at: 7),
                zoomMode: TabZoomMode(rawValue: row.string(at: 13) ?? "") ?? .fitWidth,
                pdfLayout: row.string(at: 14).flatMap(DefaultPDFDisplayMode.init(rawValue:)),
                markdownLayout: MarkdownViewMode.migrating(rawValue: row.string(at: 15)),
                pdfDarkPages: row.string(at: 16) == nil ? nil : row.bool(at: 16),
                isPinned: row.bool(at: 8),
                orderIndex: row.int(at: 9),
                lastAccessedAt: Date(timeIntervalSince1970: row.double(at: 10)),
                splitGroupID: row.string(at: 11).flatMap(UUID.init(uuidString:)),
                splitWeight: row.string(at: 12) == nil ? nil : row.double(at: 12)
            )
        }
    }

    private func saveTabs(_ tabs: [TabState], in scope: TabScope, ownerID: UUID, uiState: WorkspaceUIState?) throws {
        try db.inTransaction {
            try db.execute("DELETE FROM \(scope.tabTable) WHERE \(scope.ownerColumn) = ?;",
                           bindings: [.text(ownerID.uuidString)])
            try db.executeBatch("""
                INSERT INTO \(scope.tabTable) (
                    id, \(scope.ownerColumn), file_path, title, kind, pdf_page_index,
                    scroll_offset_y, zoom_scale, is_pinned, order_index, last_accessed_at,
                    split_group_id, split_weight, zoom_mode, pdf_layout, markdown_layout, pdf_dark_pages
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """, bindings: tabs.enumerated().lazy.map { index, tab in
                [
                    .text(tab.id.uuidString),
                    .text(ownerID.uuidString),
                    .text(tab.filePath),
                    .text(tab.title),
                    .text(tab.kind.rawValue),
                    .integer(Int64(tab.pdfPageIndex)),
                    .real(tab.scrollOffsetY),
                    .real(tab.zoomScale),
                    .integer(tab.isPinned ? 1 : 0),
                    .integer(Int64(index)),
                    .real(tab.lastAccessedAt.timeIntervalSince1970),
                    tab.splitGroupID.map { .text($0.uuidString) } ?? .null,
                    tab.splitWeight.map { .real($0) } ?? .null,
                    .text(tab.zoomMode.rawValue),
                    tab.pdfLayout.map { .text($0.rawValue) } ?? .null,
                    tab.markdownLayout.map { .text($0.rawValue) } ?? .null,
                    tab.pdfDarkPages.map { .integer($0 ? 1 : 0) } ?? .null
                ]
            })
            if let uiState {
                switch scope {
                case .workspace: try saveUIState(uiState)
                case .group: try saveGroupUIState(uiState, for: ownerID)
                }
            }
        }
    }

    public func updateTabPosition(
        tabID: UUID,
        pdfPageIndex: Int,
        scrollOffsetY: Double,
        zoomScale: Double,
        zoomMode: TabZoomMode? = nil
    ) throws {
        if let zoomMode {
            let bindings: [SQLiteValue] = [
                .integer(Int64(pdfPageIndex)),
                .real(scrollOffsetY),
                .real(zoomScale),
                .text(zoomMode.rawValue),
                .real(Date().timeIntervalSince1970),
                .text(tabID.uuidString)
            ]
            try db.execute("""
                UPDATE workspace_tabs
                SET pdf_page_index = ?, scroll_offset_y = ?, zoom_scale = ?, zoom_mode = ?, last_accessed_at = ?
                WHERE id = ?;
                """, bindings: bindings)
            try db.execute("""
                UPDATE group_tabs
                SET pdf_page_index = ?, scroll_offset_y = ?, zoom_scale = ?, zoom_mode = ?, last_accessed_at = ?
                WHERE id = ?;
                """, bindings: bindings)
        } else {
            let bindings: [SQLiteValue] = [
                .integer(Int64(pdfPageIndex)),
                .real(scrollOffsetY),
                .real(zoomScale),
                .real(Date().timeIntervalSince1970),
                .text(tabID.uuidString)
            ]
            try db.execute("""
                UPDATE workspace_tabs
                SET pdf_page_index = ?, scroll_offset_y = ?, zoom_scale = ?, last_accessed_at = ?
                WHERE id = ?;
                """, bindings: bindings)
            try db.execute("""
                UPDATE group_tabs
                SET pdf_page_index = ?, scroll_offset_y = ?, zoom_scale = ?, last_accessed_at = ?
                WHERE id = ?;
                """, bindings: bindings)
        }
    }

    // MARK: - Split Panes

    public func fetchSplitPanes(for workspaceID: UUID) throws -> [SplitPaneState] {
        try fetchSplitPanes(in: .workspace, ownerID: workspaceID)
    }

    public func fetchGroupSplitPanes(for groupID: UUID) throws -> [SplitPaneState] {
        try fetchSplitPanes(in: .group, ownerID: groupID)
    }

    public func saveSplitPanes(_ panes: [SplitPaneState], for workspaceID: UUID) throws {
        try saveSplitPanes(panes, in: .workspace, ownerID: workspaceID)
    }

    public func saveGroupSplitPanes(_ panes: [SplitPaneState], for groupID: UUID) throws {
        try saveSplitPanes(panes, in: .group, ownerID: groupID)
    }

    private func fetchSplitPanes(in scope: TabScope, ownerID: UUID) throws -> [SplitPaneState] {
        try db.query("""
            SELECT id, \(scope.ownerColumn), tab_id, weight, order_index
            FROM \(scope.paneTable)
            WHERE \(scope.ownerColumn) = ?
            ORDER BY order_index ASC;
            """, bindings: [.text(ownerID.uuidString)]) { row in
            SplitPaneState(
                id: UUID(uuidString: row.string(at: 0) ?? "") ?? UUID(),
                workspaceID: UUID(uuidString: row.string(at: 1) ?? "") ?? ownerID,
                tabID: row.string(at: 2).flatMap(UUID.init(uuidString:)),
                weight: row.double(at: 3),
                orderIndex: row.int(at: 4)
            )
        }
    }

    private func saveSplitPanes(_ panes: [SplitPaneState], in scope: TabScope, ownerID: UUID) throws {
        try db.inTransaction {
            try db.execute("DELETE FROM \(scope.paneTable) WHERE \(scope.ownerColumn) = ?;",
                           bindings: [.text(ownerID.uuidString)])
            try db.executeBatch("""
                INSERT INTO \(scope.paneTable) (id, \(scope.ownerColumn), tab_id, weight, order_index)
                VALUES (?, ?, ?, ?, ?);
                """, bindings: panes.enumerated().lazy.map { index, pane in
                [
                    .text(pane.id.uuidString),
                    .text(ownerID.uuidString),
                    pane.tabID.map { .text($0.uuidString) } ?? .null,
                    .real(pane.weight),
                    .integer(Int64(index))
                ]
            })
        }
    }
}
