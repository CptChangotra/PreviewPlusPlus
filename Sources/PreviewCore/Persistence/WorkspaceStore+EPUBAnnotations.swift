import Foundation

extension WorkspaceStore {
    public func fetchEPUBAnnotations(forFilePath filePath: String) throws -> [EPUBAnnotation] {
        let normalized = URL(fileURLWithPath: filePath).standardizedFileURL.path
        let rows = try db.query(
            """
            SELECT id, file_path, chapter_index, start_cfi, end_cfi, quoted_text, kind, color, note_text, created_at, updated_at
            FROM epub_annotations
            WHERE file_path = ?
            ORDER BY chapter_index ASC, created_at ASC;
            """,
            bindings: [.text(normalized)]
        ) { row -> EPUBAnnotation? in
            guard let idString = row.string(at: 0),
                  let id = UUID(uuidString: idString),
                  let path = row.string(at: 1),
                  let startCFI = row.string(at: 3),
                  let endCFI = row.string(at: 4),
                  let quotedText = row.string(at: 5),
                  let kindRaw = row.string(at: 6),
                  let kind = EPUBAnnotationKind(rawValue: kindRaw),
                  let colorRaw = row.string(at: 7),
                  let color = EPUBAnnotationColor(rawValue: colorRaw) else {
                return nil
            }
            return EPUBAnnotation(
                id: id,
                filePath: path,
                chapterIndex: row.int(at: 2),
                startCFI: startCFI,
                endCFI: endCFI,
                quotedText: quotedText,
                kind: kind,
                color: color,
                noteText: row.string(at: 8),
                createdAt: Date(timeIntervalSince1970: row.double(at: 9)),
                updatedAt: Date(timeIntervalSince1970: row.double(at: 10))
            )
        }
        return rows.compactMap { $0 }
    }

    public func saveEPUBAnnotation(_ annotation: EPUBAnnotation) throws {
        let normalized = URL(fileURLWithPath: annotation.filePath).standardizedFileURL.path
        let noteValue: SQLiteValue = annotation.noteText.map { SQLiteValue.text($0) } ?? .null
        let bindings: [SQLiteValue] = [
            .text(annotation.id.uuidString),
            .text(normalized),
            .integer(Int64(annotation.chapterIndex)),
            .text(annotation.startCFI),
            .text(annotation.endCFI),
            .text(annotation.quotedText),
            .text(annotation.kind.rawValue),
            .text(annotation.color.rawValue),
            noteValue,
            .real(annotation.createdAt.timeIntervalSince1970),
            .real(annotation.updatedAt.timeIntervalSince1970)
        ]
        try db.execute(
            """
            INSERT INTO epub_annotations (id, file_path, chapter_index, start_cfi, end_cfi, quoted_text, kind, color, note_text, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                file_path = excluded.file_path,
                chapter_index = excluded.chapter_index,
                start_cfi = excluded.start_cfi,
                end_cfi = excluded.end_cfi,
                quoted_text = excluded.quoted_text,
                kind = excluded.kind,
                color = excluded.color,
                note_text = excluded.note_text,
                updated_at = excluded.updated_at;
            """,
            bindings: bindings
        )
    }

    public func deleteEPUBAnnotation(id: UUID) throws {
        try db.execute("DELETE FROM epub_annotations WHERE id = ?;", bindings: [.text(id.uuidString)])
    }
}
