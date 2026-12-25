import CryptoKit
import Foundation

/// Saved translations hold no file name or path: the key is a hash of the source text, the languages, and the engine.
extension WorkspaceStore {
    /// Runs on every open and takes no schema version. `migrate()` skips every step up to the highest version it finds,
    /// so a number claimed here and by another branch would leave one of the two steps out for good.
    func createTranslationCache() throws {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS translation_cache (
                key TEXT PRIMARY KEY,
                translation TEXT NOT NULL
            ) WITHOUT ROWID;
            """)
    }

    /// The style is part of the key, so a heading and a sentence with the same words are kept apart.
    public static func translationKey(
        for text: String, style: PDFParagraph.Style, from source: String, to target: String, engine: String
    ) -> String {
        let kind = switch style {
        case .body: "body"
        case .heading(let level): "heading\(level)"
        case .listItem: "item"
        }
        // Lengths keep one field from running into the next.
        let fields = [engine, source, target, kind, text].map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(fields.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func savedTranslation(forKey key: String) throws -> String? {
        try db.query("SELECT translation FROM translation_cache WHERE key = ?;", bindings: [.text(key)]) {
            $0.string(at: 0) ?? ""
        }.first
    }

    public func saveTranslations(_ translations: [String: String]) throws {
        try db.inTransaction {
            for (key, translation) in translations {
                try db.execute("INSERT OR REPLACE INTO translation_cache (key, translation) VALUES (?, ?);",
                    bindings: [.text(key), .text(translation)])
            }
        }
    }

    public func clearSavedTranslations() throws {
        try db.execute("DELETE FROM translation_cache;")
    }
}
