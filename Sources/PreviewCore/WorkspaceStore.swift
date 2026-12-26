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
        if !readOnly {
            try migrate()
            try createTranslationCache()
        }
    }

    public init(inMemory: Bool) throws {
        let path = inMemory ? ":memory:" : WorkspaceStore.defaultDatabaseURL().path
        self.db = try SQLiteDatabase(path: path)
        try migrate()
        try createTranslationCache()
    }
}
