import Foundation

extension WorkspaceStore {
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
            askProviderID: dict["ask_provider"].flatMap { $0.isEmpty ? nil : $0 },
            translationLanguageID: dict["translation_language"].flatMap { $0.isEmpty ? nil : $0 },
            defaultMarkdownViewMode: MarkdownViewMode.migrating(rawValue: dict["md_view_mode"]) ?? .edit,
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
            imagePasteFolderMode: dict["image_paste_folder_mode"].flatMap(AttachmentFolderMode.init(rawValue:)) ?? .documentAssets,
            markdownLinkFormat: dict["md_link_format"].flatMap(MarkdownAttachmentLinkFormat.init(rawValue:)) ?? .wikilink,
            loadRemoteMarkdownImages: dict["load_remote_md_images"] == "1",
            livePreviewImagesInEditMode: dict["live_preview_images_in_edit"].map { $0 == "1" } ?? true,
            defaultMarkdownContentWidth: dict["default_md_content_width"].flatMap(MarkdownContentWidth.init(rawValue:)) ?? .readable,
            renderHTMLInMarkdown: dict["render_html_in_md"].map { $0 == "1" } ?? true,
            dailyNoteFolder: dict["daily_note_folder"] ?? "",
            dailyNoteFormat: dict["daily_note_format"] ?? AppSettings.standardDailyNoteFormat,
            dailyNoteTemplate: dict["daily_note_template"] ?? "",
            templatesFolder: dict["templates_folder"] ?? "Templates",
            transcriptLanguage: dict["transcript_language"] ?? "",
            dockWorkspaceIDs: Set((dict["dock_workspace_ids"] ?? "").split(separator: ",")
                .compactMap { UUID(uuidString: String($0)) })
        )
    }

    public func saveSettings(_ settings: AppSettings) throws {
        let sidebarSpaces = SidebarSpace.allCases.filter(settings.hiddenSidebarSpaces.contains)
        let searchKinds = DocumentKind.searchableKinds.filter(settings.searchKinds.contains)
        let values: [(String, String)] = [
            ("ai_enabled", settings.isAIEnabled ? "1" : "0"),
            ("ask_provider", settings.askProviderID ?? ""),
            ("translation_language", settings.translationLanguageID ?? ""),
            ("md_view_mode", settings.defaultMarkdownViewMode.rawValue),
            ("default_ws_sidebar_space", settings.defaultWorkspaceSidebarSpace.rawValue),
            ("default_ind_sidebar_space", settings.defaultIndependentSidebarSpace.rawValue),
            ("hidden_sidebar_spaces", sidebarSpaces.map(\.rawValue).joined(separator: ",")),
            ("default_left_sidebar_visible", settings.defaultShowLeftSidebar ? "1" : "0"),
            ("default_right_inspector_visible", settings.defaultShowRightInspector ? "1" : "0"),
            ("default_pdf_display_mode", settings.defaultPDFDisplayMode.rawValue),
            ("pdf_open_zoom_portrait", settings.portraitPDFOpenZoom.rawValue),
            ("pdf_open_zoom_landscape", settings.landscapePDFOpenZoom.rawValue),
            ("default_pdf_thumbnails", settings.defaultShowPDFThumbnails ? "1" : "0"),
            ("search_kinds", searchKinds.map(\.rawValue).joined(separator: ",")),
            ("attachment_folder_mode", settings.attachmentFolderMode.rawValue),
            ("custom_attachment_folder_name", settings.customAttachmentFolderName),
            ("image_paste_folder_mode", settings.imagePasteFolderMode.rawValue),
            ("md_link_format", settings.markdownLinkFormat.rawValue),
            ("load_remote_md_images", settings.loadRemoteMarkdownImages ? "1" : "0"),
            ("live_preview_images_in_edit", settings.livePreviewImagesInEditMode ? "1" : "0"),
            ("default_md_content_width", settings.defaultMarkdownContentWidth.rawValue),
            ("render_html_in_md", settings.renderHTMLInMarkdown ? "1" : "0"),
            ("daily_note_folder", settings.dailyNoteFolder),
            ("daily_note_format", settings.dailyNoteFormat),
            ("daily_note_template", settings.dailyNoteTemplate),
            ("templates_folder", settings.templatesFolder),
            ("transcript_language", settings.transcriptLanguage),
            ("dock_workspace_ids", settings.dockWorkspaceIDs.map(\.uuidString).sorted().joined(separator: ","))
        ]
        try db.inTransaction {
            try db.executeBatch(Self.upsertSettingSQL, bindings: values.lazy.map { [.text($0.0), .text($0.1)] })
            try writeActiveContext(workspaceID: settings.lastActiveWorkspaceID, groupID: settings.lastActiveGroupID)
        }
    }

    /// Keep switching windows and workspaces independent of unrelated user preferences.
    public func saveActiveContext(workspaceID: UUID?, groupID: UUID?) throws {
        try db.inTransaction {
            try writeActiveContext(workspaceID: workspaceID, groupID: groupID)
        }
    }

    private func writeActiveContext(workspaceID: UUID?, groupID: UUID?) throws {
        for (key, id) in [("last_workspace_id", workspaceID), ("last_group_id", groupID)] {
            if let id {
                try upsertSetting(key: key, value: id.uuidString)
            } else {
                try db.execute("DELETE FROM app_settings WHERE key = ?;", bindings: [.text(key)])
            }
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

    // MARK: - Per-File Markdown Content Width Overrides

    private static func normalizedMarkdownPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    public func fetchMarkdownContentWidth(forFilePath path: String) throws -> MarkdownContentWidth? {
        let normalized = Self.normalizedMarkdownPath(path)
        let rows = try db.query(
            "SELECT content_width FROM markdown_file_preferences WHERE file_path = ?;",
            bindings: [.text(normalized)]
        ) { row in
            row.string(at: 0).flatMap(MarkdownContentWidth.init(rawValue:))
        }
        return rows.first ?? nil
    }

    public func fetchAllMarkdownContentWidths() throws -> [String: MarkdownContentWidth] {
        let rows = try db.query(
            "SELECT file_path, content_width FROM markdown_file_preferences WHERE content_width IS NOT NULL;"
        ) { row -> (String, MarkdownContentWidth)? in
            guard let path = row.string(at: 0),
                  let width = row.string(at: 1).flatMap(MarkdownContentWidth.init(rawValue:)) else {
                return nil
            }
            return (path, width)
        }
        return Dictionary(uniqueKeysWithValues: rows.compactMap { $0 })
    }

    public func saveMarkdownContentWidth(_ width: MarkdownContentWidth?, forFilePath path: String) throws {
        let normalized = Self.normalizedMarkdownPath(path)
        if let width {
            try db.execute("""
                INSERT INTO markdown_file_preferences (file_path, content_width, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(file_path) DO UPDATE SET
                    content_width = excluded.content_width,
                    updated_at = excluded.updated_at;
                """, bindings: [
                    .text(normalized),
                    .text(width.rawValue),
                    .real(Date().timeIntervalSince1970)
                ])
        } else {
            try db.execute(
                "DELETE FROM markdown_file_preferences WHERE file_path = ?;",
                bindings: [.text(normalized)]
            )
        }
    }

    // MARK: - Markdown PDF Export Options

    public func fetchMarkdownPDFExportOptions(for workspaceID: UUID) throws -> MarkdownPDFExportOptions {
        let rows = try db.query(
            "SELECT options_json FROM workspace_markdown_pdf_export_options WHERE workspace_id = ?;",
            bindings: [.text(workspaceID.uuidString)]
        ) { row in
            row.string(at: 0) ?? ""
        }
        guard let json = rows.first,
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(MarkdownPDFExportOptions.self, from: data) else {
            return .default
        }
        return decoded
    }

    public func saveMarkdownPDFExportOptions(_ options: MarkdownPDFExportOptions, for workspaceID: UUID) throws {
        let data = try JSONEncoder().encode(options)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try db.execute("""
            INSERT INTO workspace_markdown_pdf_export_options (workspace_id, options_json, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(workspace_id) DO UPDATE SET
                options_json = excluded.options_json,
                updated_at = excluded.updated_at;
            """, bindings: [
                .text(workspaceID.uuidString),
                .text(json),
                .real(Date().timeIntervalSince1970)
            ])
    }

    private static let upsertSettingSQL = """
        INSERT INTO app_settings (key, value) VALUES (?, ?)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value;
        """

    // MARK: - Window Frame & Session List Restoration

    public func fetchLastWindowFrame() throws -> CGRect? {
        let rows = try db.query("SELECT value FROM app_settings WHERE key = 'last_window_frame';") { row in
            row.string(at: 0) ?? ""
        }
        guard let raw = rows.first, !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4 else { return nil }
        return Self.decodeWindowFrame(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }

    public func saveLastWindowFrame(_ frame: CGRect) throws {
        guard frame.width > 0, frame.height > 0,
              frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.size.width.isFinite, frame.size.height.isFinite else { return }
        let encoded = "\(Double(frame.origin.x)),\(Double(frame.origin.y)),\(Double(frame.size.width)),\(Double(frame.size.height))"
        try upsertSetting(key: "last_window_frame", value: encoded)
    }

    public func fetchOpenWorkspaceWindowIDs() throws -> [UUID] {
        let rows = try db.query("SELECT value FROM app_settings WHERE key = 'open_workspace_window_ids';") { row in
            row.string(at: 0) ?? ""
        }
        guard let raw = rows.first, !raw.isEmpty else { return [] }
        return raw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
    }

    public func saveOpenWorkspaceWindowIDs(_ ids: [UUID]) throws {
        if ids.isEmpty {
            try db.execute("DELETE FROM app_settings WHERE key = 'open_workspace_window_ids';")
            return
        }
        let encoded = ids.map(\.uuidString).joined(separator: ",")
        try upsertSetting(key: "open_workspace_window_ids", value: encoded)
    }

    // MARK: - EPUB Appearance & Per-Book State

    public func fetchEPUBGlobalAppearance() throws -> EPUBAppearanceSettings {
        let rows = try db.query("SELECT value FROM app_settings WHERE key = 'epub_global_appearance';") { row in
            row.string(at: 0) ?? ""
        }
        guard let raw = rows.first,
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(EPUBAppearanceSettings.self, from: data) else {
            return .default
        }
        return decoded
    }

    public func saveEPUBGlobalAppearance(_ settings: EPUBAppearanceSettings) throws {
        let data = try JSONEncoder().encode(settings)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try upsertSetting(key: "epub_global_appearance", value: json)
    }

    public func fetchEPUBBookState(forFilePath path: String) throws -> EPUBBookState? {
        let normalized = Self.normalizedMarkdownPath(path)
        let rows = try db.query(
            "SELECT state_json FROM epub_book_preferences WHERE file_path = ?;",
            bindings: [.text(normalized)]
        ) { row in
            row.string(at: 0) ?? ""
        }
        guard let json = rows.first,
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(EPUBBookState.self, from: data) else {
            return nil
        }
        return decoded
    }

    public func saveEPUBBookState(_ state: EPUBBookState, forFilePath path: String) throws {
        let normalized = Self.normalizedMarkdownPath(path)
        let data = try JSONEncoder().encode(state)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try db.execute("""
            INSERT INTO epub_book_preferences (file_path, state_json, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(file_path) DO UPDATE SET
                state_json = excluded.state_json,
                updated_at = excluded.updated_at;
            """, bindings: [
                .text(normalized),
                .text(json),
                .real(Date().timeIntervalSince1970)
            ])
    }

    public func fetchRecentEPUBBooks(limit: Int = 30) throws -> [RecentEPUBBook] {
        let rows = try db.query(
            """
            SELECT file_path, state_json, updated_at
            FROM epub_book_preferences
            ORDER BY updated_at DESC
            LIMIT ?;
            """,
            bindings: [.integer(Int64(max(1, limit)))]
        ) { row -> RecentEPUBBook? in
            guard let path = row.string(at: 0),
                  let json = row.string(at: 1),
                  let data = json.data(using: .utf8),
                  let state = try? JSONDecoder().decode(EPUBBookState.self, from: data) else {
                return nil
            }
            let updatedAt = state.lastOpenedAt ?? Date(timeIntervalSince1970: row.double(at: 2))
            let fallbackTitle = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            let title = (state.bookTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackTitle
            return RecentEPUBBook(
                filePath: path,
                title: title,
                chapterIndex: max(0, state.chapterIndex),
                scrollRatio: state.scrollRatio,
                lastOpenedAt: updatedAt
            )
        }
        return rows.compactMap { $0 }
    }

    public func removeEPUBBookHistory(forFilePath path: String) throws {
        let normalized = Self.normalizedMarkdownPath(path)
        try db.execute("DELETE FROM epub_book_preferences WHERE file_path = ?;", bindings: [.text(normalized)])
    }

    public func fetchRecentIndependentFiles(limit: Int = 25) throws -> [RecentIndependentFile] {
        let rows = try db.query("SELECT value FROM app_settings WHERE key = 'recent_independent_files';") { row in
            row.string(at: 0) ?? ""
        }
        guard let raw = rows.first,
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([RecentIndependentFile].self, from: data) else {
            return []
        }
        return Array(decoded.filter { $0.kind != .epub }.prefix(limit))
    }

    public func recordRecentIndependentFile(at url: URL, kind: DocumentKind, maxCount: Int = 25) throws {
        guard kind != .epub else { return }
        let path = Self.normalizedMarkdownPath(url.standardizedFileURL.path)
        var current = try fetchRecentIndependentFiles(limit: maxCount)
        current.removeAll { $0.filePath == path || $0.kind == .epub }
        let entry = RecentIndependentFile(
            filePath: path,
            title: url.lastPathComponent,
            kind: kind,
            lastOpenedAt: Date()
        )
        current.insert(entry, at: 0)
        if current.count > maxCount {
            current = Array(current.prefix(maxCount))
        }
        let data = try JSONEncoder().encode(current)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try upsertSetting(key: "recent_independent_files", value: json)
    }

    public func removeRecentIndependentFile(atFilePath path: String) throws {
        let normalized = Self.normalizedMarkdownPath(path)
        var current = try fetchRecentIndependentFiles(limit: 50)
        current.removeAll { $0.filePath == normalized }
        let data = try JSONEncoder().encode(current)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try upsertSetting(key: "recent_independent_files", value: json)
    }

    private func upsertSetting(key: String, value: String) throws {
        try db.execute(Self.upsertSettingSQL, bindings: [.text(key), .text(value)])
    }
}
