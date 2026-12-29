import Foundation
import PreviewCore

/// A highlight or note in a book. The app keeps these in its library, because an EPUB has no place for them.
struct BookAnnotation: Encodable, Equatable {
    /// Starts at 1, as in the app's `#chapter=` links.
    let chapter: Int
    let type: String
    let text: String
    let note: String?
}

extension DocumentCommands {
    /// Only reads the library. An app that never ran, or a book without highlights, gives an empty list.
    static func bookAnnotations(
        for url: URL, databaseURL: URL = WorkspaceStore.defaultDatabaseURL()
    ) throws -> [BookAnnotation] {
        do {
            // Unlike `fileExists`, this tells a missing library from one a sandboxed terminal may not read.
            _ = try databaseURL.checkResourceIsReachable()
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        let store = try WorkspaceStore(databaseURL: databaseURL, readOnly: true)
        // The app adds this table the first time it opens an older library.
        let tables = try store.db.query(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'epub_annotations';"
        ) { $0.string(at: 0) }
        guard !tables.isEmpty else { return [] }

        // The library knows a book by the path it was opened at. A path typed with other capitals, or through a
        // symbolic link, leads to the same book.
        var saved = try store.fetchEPUBAnnotations(forFilePath: url.path)
        if saved.isEmpty,
           let path = try url.resolvingSymlinksInPath().resourceValues(forKeys: [.canonicalPathKey]).canonicalPath {
            saved = try store.fetchEPUBAnnotations(forFilePath: path)
        }
        // A PDF's bookmarks are not among its annotations either.
        return saved.filter { $0.kind != .bookmark }.map { annotation in
            let note = annotation.noteText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return BookAnnotation(
                chapter: annotation.chapterIndex + 1,
                type: annotation.kind.displayName,
                text: annotation.quotedText.trimmingCharacters(in: .whitespacesAndNewlines),
                note: note.isEmpty ? nil : note
            )
        }
    }
}
