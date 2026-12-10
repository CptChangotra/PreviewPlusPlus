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

    public init(databaseURL: URL = WorkspaceStore.defaultDatabaseURL(), readOnly: Bool = false) throws {
        self.db = try SQLiteDatabase(path: databaseURL.path, readOnly: readOnly)
        if !readOnly { try migrate() }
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

        if currentVersion < 3 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS workspace_expanded_folders (
                        workspace_id TEXT NOT NULL,
                        folder_path TEXT NOT NULL,
                        PRIMARY KEY (workspace_id, folder_path),
                        FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE
                    );
                    """)
                try db.execute("INSERT INTO schema_version (version) VALUES (3);")
            }
        }

        if currentVersion < 4 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS workspace_groups (
                        id TEXT PRIMARY KEY,
                        name TEXT NOT NULL,
                        workspace_id TEXT,
                        color TEXT NOT NULL,
                        created_at REAL NOT NULL,
                        last_opened_at REAL NOT NULL,
                        sort_order INTEGER NOT NULL DEFAULT 0,
                        FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS group_files (
                        group_id TEXT NOT NULL,
                        file_path TEXT NOT NULL,
                        order_index INTEGER NOT NULL DEFAULT 0,
                        PRIMARY KEY (group_id, file_path),
                        FOREIGN KEY (group_id) REFERENCES workspace_groups(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS group_tabs (
                        id TEXT PRIMARY KEY,
                        group_id TEXT NOT NULL,
                        file_path TEXT NOT NULL,
                        title TEXT NOT NULL,
                        kind TEXT NOT NULL,
                        pdf_page_index INTEGER NOT NULL DEFAULT 0,
                        scroll_offset_y REAL NOT NULL DEFAULT 0,
                        zoom_scale REAL NOT NULL DEFAULT 1.0,
                        is_pinned INTEGER NOT NULL DEFAULT 0,
                        order_index INTEGER NOT NULL DEFAULT 0,
                        last_accessed_at REAL NOT NULL,
                        FOREIGN KEY (group_id) REFERENCES workspace_groups(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS group_split_panes (
                        id TEXT PRIMARY KEY,
                        group_id TEXT NOT NULL,
                        tab_id TEXT,
                        weight REAL NOT NULL DEFAULT 1.0,
                        order_index INTEGER NOT NULL DEFAULT 0,
                        FOREIGN KEY (group_id) REFERENCES workspace_groups(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS group_ui_state (
                        group_id TEXT PRIMARY KEY,
                        active_tab_id TEXT,
                        focused_pane_id TEXT,
                        left_sidebar_visible INTEGER NOT NULL DEFAULT 1,
                        right_inspector_visible INTEGER NOT NULL DEFAULT 0,
                        active_tag_filter TEXT,
                        FOREIGN KEY (group_id) REFERENCES workspace_groups(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("""
                    CREATE TABLE IF NOT EXISTS group_document_tags (
                        group_id TEXT NOT NULL,
                        file_path TEXT NOT NULL,
                        tag TEXT NOT NULL,
                        updated_at REAL NOT NULL,
                        PRIMARY KEY (group_id, file_path),
                        FOREIGN KEY (group_id) REFERENCES workspace_groups(id) ON DELETE CASCADE
                    );
                    """)

                try db.execute("INSERT INTO schema_version (version) VALUES (4);")
            }
        }

        if currentVersion < 5 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS workspace_external_files (
                        workspace_id TEXT NOT NULL,
                        file_path TEXT NOT NULL,
                        added_at REAL NOT NULL,
                        PRIMARY KEY (workspace_id, file_path),
                        FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE
                    );
                    """)
                try db.execute("INSERT INTO schema_version (version) VALUES (5);")
            }
        }

        if currentVersion < 6 {
            try db.inTransaction {
                try addColumnIfMissing(
                    table: "workspace_ui_state",
                    column: "left_scroll_offset",
                    definition: "REAL NOT NULL DEFAULT 0"
                )
                try addColumnIfMissing(
                    table: "workspace_ui_state",
                    column: "right_scroll_offset",
                    definition: "REAL NOT NULL DEFAULT 0"
                )
                try addColumnIfMissing(
                    table: "group_ui_state",
                    column: "left_scroll_offset",
                    definition: "REAL NOT NULL DEFAULT 0"
                )
                try addColumnIfMissing(
                    table: "group_ui_state",
                    column: "right_scroll_offset",
                    definition: "REAL NOT NULL DEFAULT 0"
                )
                try db.execute("INSERT INTO schema_version (version) VALUES (6);")
            }
        }
        if currentVersion < 7 {
            try db.inTransaction {
                try addColumnIfMissing(table: "workspaces", column: "workspace_number", definition: "INTEGER")
                try db.execute("""
                    WITH numbered AS (
                        SELECT id, ROW_NUMBER() OVER (ORDER BY sort_order, last_opened_at DESC, id) AS number
                        FROM workspaces
                    )
                    UPDATE workspaces SET workspace_number = (SELECT number FROM numbered WHERE numbered.id = workspaces.id);
                    """)
                try db.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_workspace_number ON workspaces(workspace_number);")
                try db.execute("""
                    INSERT OR IGNORE INTO app_settings (key, value)
                    SELECT 'last_workspace_number', CAST(COALESCE(MAX(workspace_number), 0) AS TEXT) FROM workspaces;
                    """)
                try db.execute("INSERT INTO schema_version (version) VALUES (7);")
            }
        }
        if currentVersion < 8 {
            try db.inTransaction {
                for (tabs, panes, scope) in [
                    ("workspace_tabs", "workspace_split_panes", "workspace_id"),
                    ("group_tabs", "group_split_panes", "group_id")
                ] {
                    try addColumnIfMissing(table: tabs, column: "split_group_id", definition: "TEXT")
                    try addColumnIfMissing(table: tabs, column: "split_weight", definition: "REAL")
                    try migrateLegacySplit(tabs: tabs, panes: panes, scope: scope)
                }
                try db.execute("INSERT INTO schema_version (version) VALUES (8);")
            }
        }
        if currentVersion < 9 {
            try db.inTransaction {
                for table in ["workspace_tabs", "group_tabs"] {
                    try addColumnIfMissing(table: table, column: "zoom_mode", definition: "TEXT NOT NULL DEFAULT 'fitWidth'")
                }
                try db.execute("INSERT INTO schema_version (version) VALUES (9);")
            }
        }
        if currentVersion < 11 {
            try db.inTransaction {
                let usedManualOrder = try db.query("""
                    SELECT value FROM app_settings WHERE key = 'workspace_manual_order';
                    """) { $0.string(at: 0) == "1" }.first ?? false
                if currentVersion == 10 && !usedManualOrder {
                    // Version 10 replaced the saved positions with name order. Recover insertion order.
                    let ids = try db.query("""
                        SELECT id FROM workspaces ORDER BY created_at, sort_order, id;
                        """) { $0.string(at: 0) ?? "" }
                    try saveWorkspacePositions(ids)
                } else {
                    try renumberWorkspaces()
                }
                try db.execute("DELETE FROM app_settings WHERE key = 'last_workspace_number';")
                try db.execute("DELETE FROM app_settings WHERE key = 'workspace_manual_order';")
                try db.execute("INSERT INTO schema_version (version) VALUES (11);")
            }
        }
        if currentVersion < 12 {
            try db.inTransaction {
                for table in ["workspace_tabs", "group_tabs"] {
                    try addColumnIfMissing(table: table, column: "pdf_layout", definition: "TEXT")
                    try addColumnIfMissing(table: table, column: "markdown_layout", definition: "TEXT")
                }
                try db.execute("INSERT INTO schema_version (version) VALUES (12);")
            }
        }
    }

    private func migrateLegacySplit(tabs: String, panes: String, scope: String) throws {
        let owners = try db.query("SELECT DISTINCT \(scope) FROM \(panes);") { $0.string(at: 0) ?? "" }
        for owner in owners {
            let bindings: [SQLiteValue] = [.text(owner)]
            var seen: Set<String> = []
            let members = try db.query("""
                SELECT t.id, p.weight FROM \(panes) p
                JOIN \(tabs) t ON t.id = p.tab_id AND t.\(scope) = p.\(scope)
                WHERE p.\(scope) = ?
                ORDER BY p.order_index, p.id;
                """, bindings: bindings) { ($0.string(at: 0) ?? "", $0.double(at: 1)) }
                .filter { seen.insert($0.0).inserted }
            guard members.count > 1 else { continue }

            let groupID = UUID().uuidString
            for (id, weight) in members {
                try db.execute("UPDATE \(tabs) SET split_group_id = ?, split_weight = ? WHERE id = ?;",
                    bindings: [.text(groupID), .real(weight), .text(id)])
            }

            var order = try db.query("""
                SELECT id FROM \(tabs) WHERE \(scope) = ?
                ORDER BY order_index, last_accessed_at DESC, id;
                """, bindings: bindings) { $0.string(at: 0) ?? "" }
            if let anchor = order.firstIndex(where: { seen.contains($0) }) {
                order.removeAll { seen.contains($0) }
                order.insert(contentsOf: members.map(\.0), at: anchor)
            }
            for (index, id) in order.enumerated() {
                try db.execute("UPDATE \(tabs) SET order_index = ? WHERE id = ?;",
                    bindings: [.integer(Int64(index)), .text(id)])
            }
        }
        try db.execute("DELETE FROM \(panes);")
    }

    private func addColumnIfMissing(table: String, column: String, definition: String) throws {
        let existing = try db.query("PRAGMA table_info(\(table));") { $0.string(at: 1) ?? "" }
        if !existing.contains(column) {
            try db.execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
        }
    }

    /// Repoint saved tabs, groups, tags and external links after a file moves.
    public func replaceFilePath(_ oldURL: URL, with newURL: URL, importedInto workspaceID: UUID? = nil) throws {
        let oldPath = oldURL.standardizedFileURL.path
        let newPath = newURL.standardizedFileURL.path
        let bindings: [SQLiteValue] = [.text(newPath), .text(oldPath)]
        try db.inTransaction {
            if let workspaceID {
                try db.execute("""
                    DELETE FROM workspace_external_files WHERE workspace_id = ? AND file_path IN (?, ?);
                    """, bindings: [.text(workspaceID.uuidString), .text(oldPath), .text(newPath)])
            }
            guard oldPath != newPath else { return }
            for table in ["workspace_tabs", "group_tabs"] {
                try db.execute("UPDATE \(table) SET file_path = ?, title = ? WHERE file_path = ?;",
                    bindings: [.text(newPath), .text(newURL.lastPathComponent), .text(oldPath)])
            }
            for table in ["document_tags", "group_document_tags", "group_files", "workspace_external_files"] {
                try db.execute("UPDATE OR REPLACE \(table) SET file_path = ? WHERE file_path = ?;", bindings: bindings)
            }
        }
    }

    public func replaceFolderPathPrefix(_ oldFolderURL: URL, with newFolderURL: URL) throws {
        let oldPath = oldFolderURL.standardizedFileURL.path
        let newPath = newFolderURL.standardizedFileURL.path
        guard oldPath != newPath else { return }
        let oldPrefix = oldPath.hasSuffix("/") ? oldPath : oldPath + "/"
        let newPrefix = newPath.hasSuffix("/") ? newPath : newPath + "/"
        let prefixLen = Int64(oldPrefix.count)
        let exactLen = Int64(oldPath.count)

        try db.inTransaction {
            for table in ["workspace_tabs", "group_tabs"] {
                try db.execute(
                    "UPDATE \(table) SET file_path = ? || SUBSTR(file_path, ? + 1) WHERE SUBSTR(file_path, 1, ?) = ?;",
                    bindings: [.text(newPrefix), .integer(prefixLen), .integer(prefixLen), .text(oldPrefix)]
                )
            }
            for table in ["document_tags", "group_document_tags", "group_files", "workspace_external_files"] {
                try db.execute(
                    "UPDATE OR REPLACE \(table) SET file_path = ? || SUBSTR(file_path, ? + 1) WHERE SUBSTR(file_path, 1, ?) = ?;",
                    bindings: [.text(newPrefix), .integer(prefixLen), .integer(prefixLen), .text(oldPrefix)]
                )
            }
            try db.execute(
                "UPDATE OR REPLACE workspace_expanded_folders SET folder_path = ? WHERE folder_path = ?;",
                bindings: [.text(newPath), .text(oldPath)]
            )
            try db.execute(
                "UPDATE OR REPLACE workspace_expanded_folders SET folder_path = ? || SUBSTR(folder_path, ? + 1) WHERE SUBSTR(folder_path, 1, ?) = ?;",
                bindings: [.text(newPrefix), .integer(prefixLen), .integer(prefixLen), .text(oldPrefix)]
            )
            _ = exactLen
        }
    }

    // MARK: - Workspaces

    public func fetchWorkspaces() throws -> [Workspace] {
        try db.query("""
            SELECT id, name, root_path, color, created_at, last_opened_at, sort_order, workspace_number
            FROM workspaces
            ORDER BY workspace_number, id;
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
                sortOrder: row.int(at: 6),
                number: row.int(at: 7)
            )
        }
    }

    public func saveWorkspace(_ workspace: Workspace) throws {
        try db.inTransaction {
            try db.execute("""
                INSERT INTO workspaces (id, name, root_path, color, created_at, last_opened_at, sort_order)
                VALUES (?, ?, ?, ?, ?, ?, (SELECT COALESCE(MAX(sort_order) + 1, 0) FROM workspaces))
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    root_path = excluded.root_path,
                    color = excluded.color,
                    last_opened_at = excluded.last_opened_at;
                """, bindings: [
                    .text(workspace.id.uuidString),
                    .text(workspace.name),
                    workspace.rootPath.map { .text($0) } ?? .null,
                    .text(workspace.color.rawValue),
                    .real(workspace.createdAt.timeIntervalSince1970),
                    .real(workspace.lastOpenedAt.timeIntervalSince1970)
                ])
            try renumberWorkspaces()
        }
    }

    public func deleteWorkspace(id: UUID) throws {
        try db.inTransaction {
            try db.execute("DELETE FROM workspaces WHERE id = ?;", bindings: [.text(id.uuidString)])
            try renumberWorkspaces()
        }
    }

    public func moveWorkspace(id: UUID, by offset: Int) throws {
        try db.inTransaction {
            var ids = try fetchWorkspaces().map(\.id)
            guard let index = ids.firstIndex(of: id) else { return }
            let (destination, overflow) = index.addingReportingOverflow(offset)
            guard !overflow, destination != index, ids.indices.contains(destination) else { return }
            ids.remove(at: index)
            ids.insert(id, at: destination)
            try saveWorkspacePositions(ids.map(\.uuidString))
        }
    }

    private func renumberWorkspaces() throws {
        let ids = try db.query("""
            SELECT id FROM workspaces ORDER BY sort_order, last_opened_at DESC, id;
            """) { $0.string(at: 0) ?? "" }
        try saveWorkspacePositions(ids)
    }

    private func saveWorkspacePositions(_ ids: [String]) throws {
        // Clear the previous positions first so changing two numbers cannot collide with the unique index.
        try db.execute("UPDATE workspaces SET workspace_number = NULL;")
        for (index, id) in ids.enumerated() {
            try db.execute("""
                UPDATE workspaces SET sort_order = ?, workspace_number = ? WHERE id = ?;
                """, bindings: [.integer(Int64(index)), .integer(Int64(index + 1)), .text(id)])
        }
    }

    /// Ensures at least one default workspace exists on first launch.
    public func ensureDefaultWorkspace() throws -> Workspace {
        let existing = try fetchWorkspaces()
        if let first = existing.first {
            return first
        }
        let defaultWorkspace = Workspace(name: "Study Space", color: .sage, sortOrder: 0)
        try saveWorkspace(defaultWorkspace)
        return try fetchWorkspaces().first(where: { $0.id == defaultWorkspace.id }) ?? defaultWorkspace
    }

    // MARK: - Tabs

    public func fetchTabs(for workspaceID: UUID) throws -> [TabState] {
        try db.query("""
            SELECT id, workspace_id, file_path, title, kind, pdf_page_index, scroll_offset_y,
                   zoom_scale, is_pinned, order_index, last_accessed_at, split_group_id, split_weight, zoom_mode, pdf_layout, markdown_layout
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
                zoomMode: TabZoomMode(rawValue: row.string(at: 13) ?? "") ?? .fitWidth,
                pdfLayout: row.string(at: 14).flatMap(DefaultPDFDisplayMode.init(rawValue:)),
                markdownLayout: row.string(at: 15).flatMap(MarkdownViewMode.init(rawValue:)),
                isPinned: row.bool(at: 8),
                orderIndex: row.int(at: 9),
                lastAccessedAt: Date(timeIntervalSince1970: row.double(at: 10)),
                splitGroupID: row.string(at: 11).flatMap(UUID.init(uuidString:)),
                splitWeight: row.string(at: 12) == nil ? nil : row.double(at: 12)
            )
        }
    }

    public func saveTabs(
        _ tabs: [TabState], for workspaceID: UUID, uiState: WorkspaceUIState? = nil
    ) throws {
        try db.inTransaction {
            try db.execute(
                "DELETE FROM workspace_tabs WHERE workspace_id = ?;",
                bindings: [.text(workspaceID.uuidString)]
            )
            for (index, tab) in tabs.enumerated() {
                try db.execute("""
                    INSERT INTO workspace_tabs (
                        id, workspace_id, file_path, title, kind, pdf_page_index,
                        scroll_offset_y, zoom_scale, is_pinned, order_index, last_accessed_at,
                        split_group_id, split_weight, zoom_mode, pdf_layout, markdown_layout
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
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
                        .real(tab.lastAccessedAt.timeIntervalSince1970),
                        tab.splitGroupID.map { .text($0.uuidString) } ?? .null,
                        tab.splitWeight.map { .real($0) } ?? .null,
                        .text(tab.zoomMode.rawValue),
                        tab.pdfLayout.map { .text($0.rawValue) } ?? .null,
                        tab.markdownLayout.map { .text($0.rawValue) } ?? .null
                    ])
            }
            if let uiState { try saveUIState(uiState) }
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

    // MARK: - Sidebar Expanded Folders

    public func fetchExpandedFolders(for workspaceID: UUID) throws -> Set<String> {
        let paths = try db.query("""
            SELECT folder_path
            FROM workspace_expanded_folders
            WHERE workspace_id = ?;
            """, bindings: [.text(workspaceID.uuidString)]) { row in
            row.string(at: 0) ?? ""
        }
        return Set(paths.filter { !$0.isEmpty })
    }

    public func setFolderExpanded(_ expanded: Bool, folderPath: String, in workspaceID: UUID) throws {
        let normalized = URL(fileURLWithPath: folderPath).standardizedFileURL.path
        if expanded {
            try db.execute("""
                INSERT OR IGNORE INTO workspace_expanded_folders (workspace_id, folder_path)
                VALUES (?, ?);
                """, bindings: [.text(workspaceID.uuidString), .text(normalized)])
        } else {
            try db.execute("""
                DELETE FROM workspace_expanded_folders
                WHERE workspace_id = ? AND folder_path = ?;
                """, bindings: [.text(workspaceID.uuidString), .text(normalized)])
        }
    }

    // MARK: - Persistent External Files per Workspace

    public func fetchExternalFilePaths(for workspaceID: UUID) throws -> [String] {
        try db.query("""
            SELECT file_path
            FROM workspace_external_files
            WHERE workspace_id = ?
            ORDER BY added_at ASC;
            """, bindings: [.text(workspaceID.uuidString)]) { row in
            row.string(at: 0) ?? ""
        }.filter { !$0.isEmpty }
    }

    public func addExternalFilePath(_ filePath: String, to workspaceID: UUID) throws {
        let normalized = URL(fileURLWithPath: filePath).standardizedFileURL.path
        try db.execute("""
            INSERT OR IGNORE INTO workspace_external_files (workspace_id, file_path, added_at)
            VALUES (?, ?, ?);
            """, bindings: [
                .text(workspaceID.uuidString),
                .text(normalized),
                .real(Date().timeIntervalSince1970)
            ])
    }

    public func removeExternalFilePath(_ filePath: String, from workspaceID: UUID) throws {
        let normalized = URL(fileURLWithPath: filePath).standardizedFileURL.path
        try db.execute("""
            DELETE FROM workspace_external_files
            WHERE workspace_id = ? AND file_path = ?;
            """, bindings: [.text(workspaceID.uuidString), .text(normalized)])
    }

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

        return try groups.map { group in
            var copy = group
            copy.filePaths = try db.query("""
                SELECT file_path FROM group_files
                WHERE group_id = ?
                ORDER BY order_index ASC;
                """, bindings: [.text(group.id.uuidString)]) { $0.string(at: 0) ?? "" }
                .filter { !$0.isEmpty }
            return copy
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
            for (idx, path) in group.filePaths.enumerated() {
                let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
                try db.execute("""
                    INSERT OR IGNORE INTO group_files (group_id, file_path, order_index)
                    VALUES (?, ?, ?);
                    """, bindings: [.text(group.id.uuidString), .text(normalized), .integer(Int64(idx))])
            }
        }
    }

    public func deleteGroup(id: UUID) throws {
        try db.execute("DELETE FROM workspace_groups WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    public func fetchGroupTabs(for groupID: UUID) throws -> [TabState] {
        try db.query("""
            SELECT id, group_id, file_path, title, kind, pdf_page_index, scroll_offset_y,
                   zoom_scale, is_pinned, order_index, last_accessed_at, split_group_id, split_weight, zoom_mode, pdf_layout, markdown_layout
            FROM group_tabs
            WHERE group_id = ?
            ORDER BY order_index ASC, last_accessed_at DESC;
            """, bindings: [.text(groupID.uuidString)]) { row in
            TabState(
                id: UUID(uuidString: row.string(at: 0) ?? "") ?? UUID(),
                workspaceID: UUID(uuidString: row.string(at: 1) ?? "") ?? groupID,
                filePath: row.string(at: 2) ?? "",
                title: row.string(at: 3),
                kind: DocumentKind(rawValue: row.string(at: 4) ?? "") ?? .unsupported,
                pdfPageIndex: row.int(at: 5),
                scrollOffsetY: row.double(at: 6),
                zoomScale: row.double(at: 7),
                zoomMode: TabZoomMode(rawValue: row.string(at: 13) ?? "") ?? .fitWidth,
                pdfLayout: row.string(at: 14).flatMap(DefaultPDFDisplayMode.init(rawValue:)),
                markdownLayout: row.string(at: 15).flatMap(MarkdownViewMode.init(rawValue:)),
                isPinned: row.bool(at: 8),
                orderIndex: row.int(at: 9),
                lastAccessedAt: Date(timeIntervalSince1970: row.double(at: 10)),
                splitGroupID: row.string(at: 11).flatMap(UUID.init(uuidString:)),
                splitWeight: row.string(at: 12) == nil ? nil : row.double(at: 12)
            )
        }
    }

    public func saveGroupTabs(
        _ tabs: [TabState], for groupID: UUID, uiState: WorkspaceUIState? = nil
    ) throws {
        try db.inTransaction {
            try db.execute("DELETE FROM group_tabs WHERE group_id = ?;", bindings: [.text(groupID.uuidString)])
            for (index, tab) in tabs.enumerated() {
                try db.execute("""
                    INSERT INTO group_tabs (
                        id, group_id, file_path, title, kind, pdf_page_index,
                        scroll_offset_y, zoom_scale, is_pinned, order_index, last_accessed_at,
                        split_group_id, split_weight, zoom_mode, pdf_layout, markdown_layout
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """, bindings: [
                        .text(tab.id.uuidString),
                        .text(groupID.uuidString),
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
                        tab.markdownLayout.map { .text($0.rawValue) } ?? .null
                    ])
            }
            if let uiState { try saveGroupUIState(uiState, for: groupID) }
        }
    }

    public func fetchGroupSplitPanes(for groupID: UUID) throws -> [SplitPaneState] {
        try db.query("""
            SELECT id, group_id, tab_id, weight, order_index
            FROM group_split_panes
            WHERE group_id = ?
            ORDER BY order_index ASC;
            """, bindings: [.text(groupID.uuidString)]) { row in
            SplitPaneState(
                id: UUID(uuidString: row.string(at: 0) ?? "") ?? UUID(),
                workspaceID: UUID(uuidString: row.string(at: 1) ?? "") ?? groupID,
                tabID: row.string(at: 2).flatMap(UUID.init(uuidString:)),
                weight: row.double(at: 3),
                orderIndex: row.int(at: 4)
            )
        }
    }

    public func saveGroupSplitPanes(_ panes: [SplitPaneState], for groupID: UUID) throws {
        try db.inTransaction {
            try db.execute("DELETE FROM group_split_panes WHERE group_id = ?;", bindings: [.text(groupID.uuidString)])
            for (index, pane) in panes.enumerated() {
                try db.execute("""
                    INSERT INTO group_split_panes (id, group_id, tab_id, weight, order_index)
                    VALUES (?, ?, ?, ?, ?);
                    """, bindings: [
                        .text(pane.id.uuidString),
                        .text(groupID.uuidString),
                        pane.tabID.map { .text($0.uuidString) } ?? .null,
                        .real(pane.weight),
                        .integer(Int64(index))
                    ])
            }
        }
    }

    public func fetchGroupUIState(
        for groupID: UUID,
        defaultLeftSidebarVisible: Bool = true,
        defaultRightInspectorVisible: Bool = false
    ) throws -> WorkspaceUIState {
        let rows = try db.query("""
            SELECT active_tab_id, focused_pane_id, left_sidebar_visible, right_inspector_visible,
                   active_tag_filter, left_scroll_offset, right_scroll_offset
            FROM group_ui_state
            WHERE group_id = ?;
            """, bindings: [.text(groupID.uuidString)]) { row in
            WorkspaceUIState(
                workspaceID: groupID,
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
            workspaceID: groupID,
            isLeftSidebarVisible: defaultLeftSidebarVisible,
            isRightInspectorVisible: defaultRightInspectorVisible
        )
    }

    public func saveGroupUIState(_ state: WorkspaceUIState, for groupID: UUID) throws {
        try db.execute("""
            INSERT INTO group_ui_state (
                group_id, active_tab_id, focused_pane_id, left_sidebar_visible,
                right_inspector_visible, active_tag_filter, left_scroll_offset, right_scroll_offset
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(group_id) DO UPDATE SET
                active_tab_id = excluded.active_tab_id,
                focused_pane_id = excluded.focused_pane_id,
                left_sidebar_visible = excluded.left_sidebar_visible,
                right_inspector_visible = excluded.right_inspector_visible,
                active_tag_filter = excluded.active_tag_filter,
                left_scroll_offset = excluded.left_scroll_offset,
                right_scroll_offset = excluded.right_scroll_offset;
            """, bindings: [
                .text(groupID.uuidString),
                state.activeTabID.map { .text($0.uuidString) } ?? .null,
                state.focusedPaneID.map { .text($0.uuidString) } ?? .null,
                .integer(state.isLeftSidebarVisible ? 1 : 0),
                .integer(state.isRightInspectorVisible ? 1 : 0),
                state.activeTagFilter.map { .text($0.rawValue) } ?? .null,
                .real(state.leftScrollOffsetY),
                .real(state.rightScrollOffsetY)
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
            defaultWorkspaceSidebarSpace: dict["default_ws_sidebar_space"].flatMap(SidebarSpace.init(rawValue:)) ?? .directory,
            defaultIndependentSidebarSpace: dict["default_ind_sidebar_space"].flatMap(SidebarSpace.init(rawValue:)) ?? .outline,
            hiddenSidebarSpaces: Set((dict["hidden_sidebar_spaces"] ?? "").split(separator: ",")
                .compactMap { SidebarSpace(rawValue: String($0)) }),
            defaultShowLeftSidebar: dict["default_left_sidebar_visible"].map { $0 == "1" } ?? true,
            defaultShowRightInspector: dict["default_right_inspector_visible"] == "1",
            defaultPDFDisplayMode: dict["default_pdf_display_mode"].flatMap(DefaultPDFDisplayMode.init(rawValue:)) ?? .singlePageContinuous,
            portraitPDFOpenZoom: dict["pdf_open_zoom_portrait"].flatMap(PDFOpenZoom.init(rawValue:)) ?? .fitHeight,
            landscapePDFOpenZoom: dict["pdf_open_zoom_landscape"].flatMap(PDFOpenZoom.init(rawValue:)) ?? .fitHeight,
            defaultShowPDFThumbnails: dict["default_pdf_thumbnails"] == "1",
            searchKinds: dict["search_kinds"].map { value in
                Set(value.split(separator: ",").compactMap { DocumentKind(rawValue: String($0)) })
                    .intersection(DocumentKind.searchableKinds)
            } ?? DocumentKind.defaultSearchKinds,
            lastActiveWorkspaceID: dict["last_workspace_id"].flatMap(UUID.init(uuidString:)),
            lastActiveGroupID: dict["last_group_id"].flatMap(UUID.init(uuidString:)),
            attachmentFolderMode: dict["attachment_folder_mode"].flatMap(AttachmentFolderMode.init(rawValue:)) ?? .rootAttachments,
            customAttachmentFolderName: dict["custom_attachment_folder_name"] ?? "attachments",
            markdownLinkFormat: dict["md_link_format"].flatMap(MarkdownAttachmentLinkFormat.init(rawValue:)) ?? .wikilink,
            loadRemoteMarkdownImages: dict["load_remote_md_images"] == "1",
            livePreviewImagesInEditMode: dict["live_preview_images_in_edit"].map { $0 == "1" } ?? true
        )
    }

    public func saveSettings(_ settings: AppSettings) throws {
        try db.inTransaction {
            try upsertSetting(key: "ai_enabled", value: settings.isAIEnabled ? "1" : "0")
            try upsertSetting(key: "md_view_mode", value: settings.defaultMarkdownViewMode.rawValue)
            try upsertSetting(key: "default_ws_sidebar_space", value: settings.defaultWorkspaceSidebarSpace.rawValue)
            try upsertSetting(key: "default_ind_sidebar_space", value: settings.defaultIndependentSidebarSpace.rawValue)
            try upsertSetting(key: "hidden_sidebar_spaces", value: SidebarSpace.allCases
                .filter(settings.hiddenSidebarSpaces.contains).map(\.rawValue).joined(separator: ","))
            try upsertSetting(key: "default_left_sidebar_visible", value: settings.defaultShowLeftSidebar ? "1" : "0")
            try upsertSetting(key: "default_right_inspector_visible", value: settings.defaultShowRightInspector ? "1" : "0")
            try upsertSetting(key: "default_pdf_display_mode", value: settings.defaultPDFDisplayMode.rawValue)
            try upsertSetting(key: "pdf_open_zoom_portrait", value: settings.portraitPDFOpenZoom.rawValue)
            try upsertSetting(key: "pdf_open_zoom_landscape", value: settings.landscapePDFOpenZoom.rawValue)
            try upsertSetting(key: "default_pdf_thumbnails", value: settings.defaultShowPDFThumbnails ? "1" : "0")
            try upsertSetting(key: "search_kinds", value: DocumentKind.searchableKinds
                .filter(settings.searchKinds.contains).map(\.rawValue).joined(separator: ","))
            if let lastID = settings.lastActiveWorkspaceID {
                try upsertSetting(key: "last_workspace_id", value: lastID.uuidString)
            } else {
                try db.execute("DELETE FROM app_settings WHERE key = 'last_workspace_id';")
            }
            if let lastGroupID = settings.lastActiveGroupID {
                try upsertSetting(key: "last_group_id", value: lastGroupID.uuidString)
            } else {
                try db.execute("DELETE FROM app_settings WHERE key = 'last_group_id';")
            }
            try upsertSetting(key: "attachment_folder_mode", value: settings.attachmentFolderMode.rawValue)
            try upsertSetting(key: "custom_attachment_folder_name", value: settings.customAttachmentFolderName)
            try upsertSetting(key: "md_link_format", value: settings.markdownLinkFormat.rawValue)
            try upsertSetting(key: "load_remote_md_images", value: settings.loadRemoteMarkdownImages ? "1" : "0")
            try upsertSetting(key: "live_preview_images_in_edit", value: settings.livePreviewImagesInEditMode ? "1" : "0")
        }
    }

    public func fetchClosedRestoreHistory() throws -> [ClosedRestoreEntry] {
        let rows = try db.query("SELECT value FROM app_settings WHERE key = 'closed_restore_history';") { row in
            row.string(at: 0) ?? ""
        }
        guard let raw = rows.first, let data = raw.data(using: .utf8), !data.isEmpty else {
            return []
        }
        return (try? JSONDecoder().decode([ClosedRestoreEntry].self, from: data)) ?? []
    }

    public func saveClosedRestoreHistory(_ entries: [ClosedRestoreEntry]) throws {
        if entries.isEmpty {
            try db.execute("DELETE FROM app_settings WHERE key = 'closed_restore_history';")
            return
        }
        let capped = Array(entries.suffix(40))
        let data = try JSONEncoder().encode(capped)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try upsertSetting(key: "closed_restore_history", value: json)
    }

    private func upsertSetting(key: String, value: String) throws {
        try db.execute("""
            INSERT INTO app_settings (key, value) VALUES (?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value;
            """, bindings: [.text(key), .text(value)])
    }
}
