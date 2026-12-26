import Foundation

extension WorkspaceStore {
    /// Tables that remember something about a file by its path. A new one belongs here, or a rename loses its rows.
    private static let filePathTables = [
        "document_tags", "group_document_tags", "group_files", "workspace_external_files",
        "epub_annotations", "epub_book_preferences", "markdown_file_preferences"
    ]

    /// Repoint everything saved for a file after it moves: tabs, groups, tags, highlights, reading position and width.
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
                try db.execute("UPDATE \(table) SET file_path = ?, title = ? WHERE file_path = ?;", bindings: [
                    .text(TranslationTab.path(forPDF: newPath)), .text(TranslationTab.title(forPDF: newPath)),
                    .text(TranslationTab.path(forPDF: oldPath))
                ])
            }
            for table in Self.filePathTables {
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
        // SQLite counts Unicode scalars, so a Swift character count is short for names like "Cafe\u{301}".
        let prefixLen = Int64(oldPrefix.unicodeScalars.count)

        try db.inTransaction {
            let oldTranslations = TranslationTab.path(forPDF: oldPrefix), newTranslations = TranslationTab.path(forPDF: newPrefix)
            for table in ["workspace_tabs", "group_tabs"] {
                for (old, new) in [(oldPrefix, newPrefix), (oldTranslations, newTranslations)] {
                    let length = SQLiteValue.integer(Int64(old.unicodeScalars.count))
                    try db.execute(
                        "UPDATE \(table) SET file_path = ? || SUBSTR(file_path, ? + 1) WHERE SUBSTR(file_path, 1, ?) = ?;",
                        bindings: [.text(new), length, length, .text(old)]
                    )
                }
            }
            for table in Self.filePathTables {
                try db.execute(
                    "UPDATE OR REPLACE \(table) SET file_path = ? || SUBSTR(file_path, ? + 1) WHERE SUBSTR(file_path, 1, ?) = ?;",
                    bindings: [.text(newPrefix), .integer(prefixLen), .integer(prefixLen), .text(oldPrefix)]
                )
            }
            for table in ["workspace_expanded_folders", "workspace_pods"] {
                try db.execute(
                    "UPDATE OR REPLACE \(table) SET folder_path = ? WHERE folder_path = ?;",
                    bindings: [.text(newPath), .text(oldPath)]
                )
                try db.execute(
                    "UPDATE OR REPLACE \(table) SET folder_path = ? || SUBSTR(folder_path, ? + 1) WHERE SUBSTR(folder_path, 1, ?) = ?;",
                    bindings: [.text(newPrefix), .integer(prefixLen), .integer(prefixLen), .text(oldPrefix)]
                )
            }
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

    func renumberWorkspaces() throws {
        let ids = try db.query("""
            SELECT id FROM workspaces ORDER BY sort_order, last_opened_at DESC, id;
            """) { $0.string(at: 0) ?? "" }
        try saveWorkspacePositions(ids)
    }

    func saveWorkspacePositions(_ ids: [String]) throws {
        // Clear the previous positions first so changing two numbers cannot collide with the unique index.
        try db.execute("UPDATE workspaces SET workspace_number = NULL;")
        try db.executeBatch("""
            UPDATE workspaces SET sort_order = ?, workspace_number = ? WHERE id = ?;
            """, bindings: ids.enumerated().lazy.map { index, id in
            [.integer(Int64(index)), .integer(Int64(index + 1)), .text(id)]
        })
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

    // MARK: - Pods

    public func fetchPods() throws -> [WorkspacePod] {
        try db.query("SELECT workspace_id, name, folder_path FROM workspace_pods ORDER BY added_at, name;") { row in
            row.string(at: 0).flatMap(UUID.init(uuidString:)).map {
                WorkspacePod(workspaceID: $0, name: row.string(at: 1) ?? "", folderPath: row.string(at: 2) ?? "")
            }
        }.compactMap { $0 }
    }

    /// Saving a Pod under a name it already has changes only its folder.
    public func savePod(_ pod: WorkspacePod) throws {
        try db.execute("""
            INSERT INTO workspace_pods (workspace_id, name, folder_path, added_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(workspace_id, name) DO UPDATE SET folder_path = excluded.folder_path;
            """, bindings: [
                .text(pod.workspaceID.uuidString),
                .text(pod.name),
                .text(pod.folderPath),
                .real(Date().timeIntervalSince1970)
            ])
    }

    public func removePod(_ pod: WorkspacePod) throws {
        try db.execute(
            "DELETE FROM workspace_pods WHERE workspace_id = ? AND name = ?;",
            bindings: [.text(pod.workspaceID.uuidString), .text(pod.name)]
        )
    }
}
