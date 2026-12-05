import Foundation

/// Persists workspaces, open tabs, scroll/page positions, tags, signatures, and settings in SQLite.
public final class WorkspaceStore: @unchecked Sendable {
    public let db: SQLiteDatabase

    public static func defaultDatabaseURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return appSupport
            .appendingPathComponent("PreviewPlusPlus", isDirectory: true)
            .appendingPathComponent("preview_plusplus.sqlite")
    }

    public init(databaseURL: URL = WorkspaceStore.defaultDatabaseURL()) throws {
        self.db = try SQLiteDatabase(path: databaseURL.path)
        try migrate()
    }

    public init(inMemory: Bool) throws {
        let path = inMemory ? ":memory:" : WorkspaceStore.defaultDatabaseURL().path
        self.db = try SQLiteDatabase(path: path)
        try migrate()
    }

    // MARK: - Schema & Migrations

    private func migrate() throws {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS schema_version (
                version INTEGER PRIMARY KEY
            );
            """)

        let rows = try db.query("SELECT COALESCE(MAX(version), 0) FROM schema_version;") { $0.int(at: 0) }
        let currentVersion = rows.first ?? 0

        if currentVersion < 1 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS workspaces (
                        id TEXT PRIMARY KEY,
                        name TEXT NOT NULL,
                        root_path TEXT,
                        color TEXT NOT NULL,
                        created_at REAL NOT NULL,
                        last_opened_at REAL NOT NULL,
                        sort_order INTEGER NOT NULL DEFAULT 0
                    );
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS workspace_tabs (
                        id TEXT PRIMARY KEY,
                        workspace_id TEXT NOT NULL,
                        file_path TEXT NOT NULL,
                        title TEXT NOT NULL,
                        kind TEXT NOT NULL,
                        pdf_page_index INTEGER NOT NULL DEFAULT 0,
                        scroll_offset_y REAL NOT NULL DEFAULT 0,
                        zoom_scale REAL NOT NULL DEFAULT 1.0,
                        is_pinned INTEGER NOT NULL DEFAULT 0,
                        order_index INTEGER NOT NULL DEFAULT 0,
                        last_accessed_at REAL NOT NULL,
                        FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("""
                    CREATE INDEX IF NOT EXISTS idx_tabs_workspace
                    ON workspace_tabs(workspace_id, order_index);
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS workspace_ui_state (
                        workspace_id TEXT PRIMARY KEY,
                        active_tab_id TEXT,
                        left_sidebar_visible INTEGER NOT NULL DEFAULT 1,
                        right_inspector_visible INTEGER NOT NULL DEFAULT 0,
                        active_tag_filter TEXT,
                        FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS document_tags (
                        workspace_id TEXT NOT NULL,
                        file_path TEXT NOT NULL,
                        tag TEXT NOT NULL,
                        updated_at REAL NOT NULL,
                        PRIMARY KEY (workspace_id, file_path),
                        FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS signatures (
                        id TEXT PRIMARY KEY,
                        name TEXT NOT NULL,
                        png_data BLOB NOT NULL,
                        created_at REAL NOT NULL
                    );
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS app_settings (
                        key TEXT PRIMARY KEY,
                        value TEXT NOT NULL
                    );
                    """)

                try db.execute("INSERT INTO schema_version (version) VALUES (1);")
            }
        }

        if currentVersion < 2 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS workspace_split_panes (
                        id TEXT PRIMARY KEY,
                        workspace_id TEXT NOT NULL,
                        tab_id TEXT,
                        weight REAL NOT NULL DEFAULT 1.0,
                        order_index INTEGER NOT NULL DEFAULT 0,
                        FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("""
                    CREATE INDEX IF NOT EXISTS idx_split_panes_workspace
                    ON workspace_split_panes(workspace_id, order_index);
                    """)

                let columns = try db.query("PRAGMA table_info(workspace_ui_state);") { $0.string(at: 1) ?? "" }
                if !columns.contains("focused_pane_id") {
                    try db.execute("ALTER TABLE workspace_ui_state ADD COLUMN focused_pane_id TEXT;")
                }

                try db.execute("INSERT INTO schema_version (version) VALUES (2);")
            }
        }
    }

    // MARK: - Workspaces

    public func fetchWorkspaces() throws -> [Workspace] {
        try db.query("""
            SELECT id, name, root_path, color, created_at, last_opened_at, sort_order
            FROM workspaces
            ORDER BY sort_order ASC, last_opened_at DESC;
            """) { row in
            let idStr = row.string(at: 0) ?? UUID().uuidString
            let colorRaw = row.string(at: 3) ?? WorkspaceColor.sage.rawValue
            return Workspace(
                id: UUID(uuidString: idStr) ?? UUID(),
                name: row.string(at: 1) ?? "Workspace",
                rootPath: row.string(at: 2),
                color: WorkspaceColor(rawValue: colorRaw) ?? .sage,
                createdAt: Date(timeIntervalSince1970: row.double(at: 4)),
                lastOpenedAt: Date(timeIntervalSince1970: row.double(at: 5)),
                sortOrder: row.int(at: 6)
            )
        }
    }

    public func saveWorkspace(_ workspace: Workspace) throws {
        try db.execute("""
            INSERT INTO workspaces (id, name, root_path, color, created_at, last_opened_at, sort_order)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name,
                root_path = excluded.root_path,
                color = excluded.color,
                last_opened_at = excluded.last_opened_at,
                sort_order = excluded.sort_order;
            """, bindings: [
                .text(workspace.id.uuidString),
                .text(workspace.name),
                workspace.rootPath.map { .text($0) } ?? .null,
                .text(workspace.color.rawValue),
                .real(workspace.createdAt.timeIntervalSince1970),
                .real(workspace.lastOpenedAt.timeIntervalSince1970),
                .integer(Int64(workspace.sortOrder))
            ])
    }

    public func deleteWorkspace(id: UUID) throws {
        try db.execute("DELETE FROM workspaces WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    /// Ensures at least one default workspace exists on first launch.
    public func ensureDefaultWorkspace() throws -> Workspace {
        let existing = try fetchWorkspaces()
        if let first = existing.first {
            return first
        }
        let defaultWorkspace = Workspace(name: "Study Space", color: .sage, sortOrder: 0)
        try saveWorkspace(defaultWorkspace)
        return defaultWorkspace
    }

    // MARK: - Tabs

    public func fetchTabs(for workspaceID: UUID) throws -> [TabState] {
        try db.query("""
            SELECT id, workspace_id, file_path, title, kind, pdf_page_index, scroll_offset_y,
                   zoom_scale, is_pinned, order_index, last_accessed_at
            FROM workspace_tabs
            WHERE workspace_id = ?
            ORDER BY order_index ASC, last_accessed_at DESC;
            """, bindings: [.text(workspaceID.uuidString)]) { row in
            TabState(
                id: UUID(uuidString: row.string(at: 0) ?? "") ?? UUID(),
                workspaceID: UUID(uuidString: row.string(at: 1) ?? "") ?? workspaceID,
                filePath: row.string(at: 2) ?? "",
                title: row.string(at: 3),
                kind: DocumentKind(rawValue: row.string(at: 4) ?? "") ?? .unsupported,
                pdfPageIndex: row.int(at: 5),
                scrollOffsetY: row.double(at: 6),
                zoomScale: row.double(at: 7),
                isPinned: row.bool(at: 8),
                orderIndex: row.int(at: 9),
                lastAccessedAt: Date(timeIntervalSince1970: row.double(at: 10))
            )
        }
    }

    public func saveTabs(_ tabs: [TabState], for workspaceID: UUID) throws {
        try db.inTransaction {
            try db.execute(
                "DELETE FROM workspace_tabs WHERE workspace_id = ?;",
                bindings: [.text(workspaceID.uuidString)]
            )
            for (index, tab) in tabs.enumerated() {
                try db.execute("""
                    INSERT INTO workspace_tabs (
                        id, workspace_id, file_path, title, kind, pdf_page_index,
                        scroll_offset_y, zoom_scale, is_pinned, order_index, last_accessed_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """, bindings: [
                        .text(tab.id.uuidString),
                        .text(workspaceID.uuidString),
                        .text(tab.filePath),
                        .text(tab.title),
                        .text(tab.kind.rawValue),
                        .integer(Int64(tab.pdfPageIndex)),
                        .real(tab.scrollOffsetY),
                        .real(tab.zoomScale),
                        .integer(tab.isPinned ? 1 : 0),
                        .integer(Int64(index)),
                        .real(tab.lastAccessedAt.timeIntervalSince1970)
                    ])
            }
        }
    }

    public func updateTabPosition(
        tabID: UUID,
        pdfPageIndex: Int,
        scrollOffsetY: Double,
        zoomScale: Double
    ) throws {
        try db.execute("""
            UPDATE workspace_tabs
            SET pdf_page_index = ?, scroll_offset_y = ?, zoom_scale = ?, last_accessed_at = ?
            WHERE id = ?;
            """, bindings: [
                .integer(Int64(pdfPageIndex)),
                .real(scrollOffsetY),
                .real(zoomScale),
                .real(Date().timeIntervalSince1970),
                .text(tabID.uuidString)
            ])
    }

    // MARK: - Split Panes

    public func fetchSplitPanes(for workspaceID: UUID) throws -> [SplitPaneState] {
        try db.query("""
            SELECT id, workspace_id, tab_id, weight, order_index
            FROM workspace_split_panes
            WHERE workspace_id = ?
            ORDER BY order_index ASC;
            """, bindings: [.text(workspaceID.uuidString)]) { row in
            SplitPaneState(
                id: UUID(uuidString: row.string(at: 0) ?? "") ?? UUID(),
                workspaceID: UUID(uuidString: row.string(at: 1) ?? "") ?? workspaceID,
                tabID: row.string(at: 2).flatMap(UUID.init(uuidString:)),
                weight: row.double(at: 3),
                orderIndex: row.int(at: 4)
            )
        }
    }

    public func saveSplitPanes(_ panes: [SplitPaneState], for workspaceID: UUID) throws {
        try db.inTransaction {
            try db.execute(
                "DELETE FROM workspace_split_panes WHERE workspace_id = ?;",
                bindings: [.text(workspaceID.uuidString)]
            )
            for (index, pane) in panes.enumerated() {
                try db.execute("""
                    INSERT INTO workspace_split_panes (id, workspace_id, tab_id, weight, order_index)
                    VALUES (?, ?, ?, ?, ?);
                    """, bindings: [
                        .text(pane.id.uuidString),
                        .text(workspaceID.uuidString),
                        pane.tabID.map { .text($0.uuidString) } ?? .null,
                        .real(pane.weight),
                        .integer(Int64(index))
                    ])
            }
        }
    }

    // MARK: - Workspace UI State

    public func fetchUIState(for workspaceID: UUID) throws -> WorkspaceUIState {
        let rows = try db.query("""
            SELECT active_tab_id, focused_pane_id, left_sidebar_visible, right_inspector_visible, active_tag_filter
            FROM workspace_ui_state
            WHERE workspace_id = ?;
            """, bindings: [.text(workspaceID.uuidString)]) { row in
            WorkspaceUIState(
                workspaceID: workspaceID,
                activeTabID: row.string(at: 0).flatMap(UUID.init(uuidString:)),
                focusedPaneID: row.string(at: 1).flatMap(UUID.init(uuidString:)),
                isLeftSidebarVisible: row.bool(at: 2),
                isRightInspectorVisible: row.bool(at: 3),
                activeTagFilter: row.string(at: 4).flatMap(DocumentTag.init(rawValue:))
            )
        }
        return rows.first ?? WorkspaceUIState(workspaceID: workspaceID)
    }

    public func saveUIState(_ state: WorkspaceUIState) throws {
        try db.execute("""
            INSERT INTO workspace_ui_state (
                workspace_id, active_tab_id, focused_pane_id, left_sidebar_visible,
                right_inspector_visible, active_tag_filter
            ) VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(workspace_id) DO UPDATE SET
                active_tab_id = excluded.active_tab_id,
                focused_pane_id = excluded.focused_pane_id,
                left_sidebar_visible = excluded.left_sidebar_visible,
                right_inspector_visible = excluded.right_inspector_visible,
                active_tag_filter = excluded.active_tag_filter;
            """, bindings: [
                .text(state.workspaceID.uuidString),
                state.activeTabID.map { .text($0.uuidString) } ?? .null,
                state.focusedPaneID.map { .text($0.uuidString) } ?? .null,
                .integer(state.isLeftSidebarVisible ? 1 : 0),
                .integer(state.isRightInspectorVisible ? 1 : 0),
                state.activeTagFilter.map { .text($0.rawValue) } ?? .null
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

    // MARK: - Signatures

    public func fetchSignatures() throws -> [SavedSignature] {
        try db.query("""
            SELECT id, name, png_data, created_at
            FROM signatures
            ORDER BY created_at DESC;
            """) { row in
            SavedSignature(
                id: UUID(uuidString: row.string(at: 0) ?? "") ?? UUID(),
                name: row.string(at: 1) ?? "Signature",
                pngData: row.data(at: 2) ?? Data(),
                createdAt: Date(timeIntervalSince1970: row.double(at: 3))
            )
        }
    }

    public func saveSignature(_ signature: SavedSignature) throws {
        try db.execute("""
            INSERT INTO signatures (id, name, png_data, created_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name,
                png_data = excluded.png_data;
            """, bindings: [
                .text(signature.id.uuidString),
                .text(signature.name),
                .blob(signature.pngData),
                .real(signature.createdAt.timeIntervalSince1970)
            ])
    }

    public func deleteSignature(id: UUID) throws {
        try db.execute("DELETE FROM signatures WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    // MARK: - App Settings

    public func fetchSettings() throws -> AppSettings {
        let rows = try db.query("SELECT key, value FROM app_settings;") { row in
            (row.string(at: 0) ?? "", row.string(at: 1) ?? "")
        }
        let dict = Dictionary(uniqueKeysWithValues: rows)
        return AppSettings(
            isAIEnabled: dict["ai_enabled"] == "1",
            defaultMarkdownViewMode: dict["md_view_mode"].flatMap(MarkdownViewMode.init(rawValue:)) ?? .split,
            lastActiveWorkspaceID: dict["last_workspace_id"].flatMap(UUID.init(uuidString:))
        )
    }

    public func saveSettings(_ settings: AppSettings) throws {
        try db.inTransaction {
            try upsertSetting(key: "ai_enabled", value: settings.isAIEnabled ? "1" : "0")
            try upsertSetting(key: "md_view_mode", value: settings.defaultMarkdownViewMode.rawValue)
            if let lastID = settings.lastActiveWorkspaceID {
                try upsertSetting(key: "last_workspace_id", value: lastID.uuidString)
            } else {
                try db.execute("DELETE FROM app_settings WHERE key = 'last_workspace_id';")
            }
        }
    }

    private func upsertSetting(key: String, value: String) throws {
        try db.execute("""
            INSERT INTO app_settings (key, value) VALUES (?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value;
            """, bindings: [.text(key), .text(value)])
    }
}
