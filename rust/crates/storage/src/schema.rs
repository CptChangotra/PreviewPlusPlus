//! Tables, and how older files catch up.

use crate::database::{Result, StorageError};
use rusqlite::Connection;

/// Each entry upgrades the file by one version. Only ever append to this list.
const MIGRATIONS: &[&str] = &[
    "CREATE TABLE workspaces (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        root TEXT NOT NULL,
        color TEXT NOT NULL,
        kind TEXT NOT NULL,
        position INTEGER NOT NULL,
        used INTEGER NOT NULL DEFAULT 0
     );
     CREATE TABLE sessions (
        workspace_id TEXT PRIMARY KEY REFERENCES workspaces(id) ON DELETE CASCADE,
        state TEXT NOT NULL
     );
     CREATE TABLE status_tags (
        workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
        path TEXT NOT NULL,
        tag TEXT NOT NULL,
        PRIMARY KEY (workspace_id, path)
     );
     CREATE TABLE settings (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        state TEXT NOT NULL
     );",
    // Groups, files from elsewhere, and more than one window.
    "ALTER TABLE workspaces ADD COLUMN parent TEXT REFERENCES workspaces(id) ON DELETE CASCADE;
     CREATE TABLE listed_files (
        workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
        path TEXT NOT NULL,
        position INTEGER NOT NULL,
        PRIMARY KEY (workspace_id, path)
     );
     CREATE TABLE closed_windows (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        workspace_id TEXT NOT NULL UNIQUE REFERENCES workspaces(id) ON DELETE CASCADE,
        closed_at INTEGER NOT NULL
     );
     CREATE TABLE recents (
        path TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        place TEXT NOT NULL,
        opened INTEGER NOT NULL
     );",
    // What a reader leaves in a book, and how it was left.
    "CREATE TABLE book_states (
        path TEXT PRIMARY KEY,
        state TEXT NOT NULL
     );
     CREATE TABLE book_marks (
        id TEXT PRIMARY KEY,
        path TEXT NOT NULL,
        mark TEXT NOT NULL
     );
     CREATE INDEX book_marks_by_path ON book_marks (path);",
    // The graph opens as it was left.
    "CREATE TABLE graph_places (
        workspace_id TEXT PRIMARY KEY REFERENCES workspaces(id) ON DELETE CASCADE,
        places TEXT NOT NULL
     );",
    // Signatures to use again.
    "CREATE TABLE signatures (
        number INTEGER PRIMARY KEY AUTOINCREMENT,
        id TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        png TEXT NOT NULL
     );",
];

pub fn migrate(connection: &mut Connection) -> Result<()> {
    let version: usize = connection.pragma_query_value(None, "user_version", |row| row.get::<_, u32>(0))? as usize;
    if version > MIGRATIONS.len() {
        return Err(StorageError::TooNew);
    }
    for (index, sql) in MIGRATIONS.iter().enumerate().skip(version) {
        let transaction = connection.transaction()?;
        transaction.execute_batch(sql)?;
        transaction.pragma_update(None, "user_version", index as u32 + 1)?;
        transaction.commit()?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn migrating_twice_changes_nothing() {
        let mut connection = Connection::open_in_memory().unwrap();
        migrate(&mut connection).unwrap();
        migrate(&mut connection).unwrap();
    }

    #[test]
    fn an_older_file_keeps_its_content() {
        let mut connection = Connection::open_in_memory().unwrap();
        connection.execute_batch(MIGRATIONS[0]).unwrap();
        connection.pragma_update(None, "user_version", 1).unwrap();
        let row = "INSERT INTO workspaces (id, name, root, color, kind, position) VALUES ('a', 'A', '/a', '', '', 0)";
        connection.execute(row, []).unwrap();
        migrate(&mut connection).unwrap();
        let read = |row: &rusqlite::Row<'_>| Ok((row.get(0)?, row.get(1)?));
        let known: (String, Option<String>) =
            connection.query_row("SELECT name, parent FROM workspaces", [], read).unwrap();
        assert_eq!(known, ("A".to_owned(), None));
    }

    #[test]
    fn refuses_files_from_the_future() {
        let mut connection = Connection::open_in_memory().unwrap();
        connection.pragma_update(None, "user_version", 999).unwrap();
        assert!(matches!(migrate(&mut connection), Err(StorageError::TooNew)));
    }
}
