import Foundation

extension WorkspaceStore {
    // MARK: - Schema & Migrations

    func migrate() throws {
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
        if currentVersion < 13 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS markdown_file_preferences (
                        file_path TEXT PRIMARY KEY,
                        content_width TEXT,
                        updated_at REAL NOT NULL
                    );
                    """)
                try db.execute("INSERT INTO schema_version (version) VALUES (13);")
            }
        }

        if currentVersion < 14 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS workspace_markdown_pdf_export_options (
                        workspace_id TEXT PRIMARY KEY,
                        options_json TEXT NOT NULL,
                        updated_at REAL NOT NULL
                    );
                    """)
                try db.execute("INSERT INTO schema_version (version) VALUES (14);")
            }
        }

        if currentVersion < 15 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS epub_book_preferences (
                        file_path TEXT PRIMARY KEY,
                        state_json TEXT NOT NULL,
                        updated_at REAL NOT NULL
                    );
                    """)
                try db.execute("INSERT INTO schema_version (version) VALUES (15);")
            }
        }

        if currentVersion < 16 {
            try db.inTransaction {
                for table in ["workspace_ui_state", "group_ui_state"] {
                    try addColumnIfMissing(table: table, column: "window_x", definition: "REAL")
                    try addColumnIfMissing(table: table, column: "window_y", definition: "REAL")
                    try addColumnIfMissing(table: table, column: "window_width", definition: "REAL")
                    try addColumnIfMissing(table: table, column: "window_height", definition: "REAL")
                    try addColumnIfMissing(table: table, column: "is_full_screen", definition: "INTEGER NOT NULL DEFAULT 0")
                    try addColumnIfMissing(table: table, column: "left_sidebar_width", definition: "REAL NOT NULL DEFAULT 244")
                    try addColumnIfMissing(table: table, column: "right_inspector_width", definition: "REAL NOT NULL DEFAULT 252")
                }
                try db.execute("INSERT INTO schema_version (version) VALUES (16);")
            }
        }

        if currentVersion < 17 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS epub_annotations (
                        id TEXT PRIMARY KEY,
                        file_path TEXT NOT NULL,
                        chapter_index INTEGER NOT NULL,
                        start_cfi TEXT NOT NULL,
                        end_cfi TEXT NOT NULL,
                        quoted_text TEXT NOT NULL,
                        kind TEXT NOT NULL,
                        color TEXT NOT NULL,
                        note_text TEXT,
                        created_at REAL NOT NULL,
                        updated_at REAL NOT NULL
                    );
                    """)
                try db.execute("""
                    CREATE INDEX IF NOT EXISTS idx_epub_annotations_file_chapter
                        ON epub_annotations(file_path, chapter_index);
                    """)
                try db.execute("INSERT INTO schema_version (version) VALUES (17);")
            }
        }

        if currentVersion < 18 {
            try db.inTransaction {
                for table in ["workspace_tabs", "group_tabs"] {
                    try db.execute("UPDATE \(table) SET markdown_layout = 'edit' WHERE markdown_layout = 'preview';")
                }
                try db.execute("UPDATE app_settings SET value = 'edit' WHERE key = 'md_view_mode' AND value = 'preview';")
                try db.execute("INSERT INTO schema_version (version) VALUES (18);")
            }
        }

        if currentVersion < 19 {
            try db.inTransaction {
                for table in ["workspace_tabs", "group_tabs"] {
                    try addColumnIfMissing(table: table, column: "pdf_dark_pages", definition: "INTEGER")
                }
                try db.execute("INSERT INTO schema_version (version) VALUES (19);")
            }
        }

        if currentVersion < 20 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS workspace_pods (
                        workspace_id TEXT NOT NULL,
                        name TEXT NOT NULL,
                        folder_path TEXT NOT NULL,
                        added_at REAL NOT NULL,
                        PRIMARY KEY (workspace_id, name),
                        FOREIGN KEY (workspace_id) REFERENCES workspaces(id) ON DELETE CASCADE
                    );
                    """)
                try db.execute("INSERT INTO schema_version (version) VALUES (20);")
            }
        }

        if currentVersion < 21 {
            try db.inTransaction {
                for table in ["workspace_ui_state", "group_ui_state"] {
                    try addColumnIfMissing(table: table, column: "is_focus_mode", definition: "INTEGER NOT NULL DEFAULT 0")
                }
                try db.execute("INSERT INTO schema_version (version) VALUES (21);")
            }
        }

        if currentVersion < 22 {
            try db.inTransaction {
                try db.execute("""
                    CREATE TABLE IF NOT EXISTS translation_cache (
                        key TEXT PRIMARY KEY,
                        translation TEXT NOT NULL
                    ) WITHOUT ROWID;
                    """)
                try db.execute("INSERT INTO schema_version (version) VALUES (22);")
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
}
