//! Tables, and how older files catch up.

use crate::database::{Result, StorageError};
use rusqlite::Connection;

/// Each entry upgrades the file by one version. Only ever append to this list.
const MIGRATIONS: &[&str] = &["CREATE TABLE workspaces (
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
     );"];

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
    fn refuses_files_from_the_future() {
        let mut connection = Connection::open_in_memory().unwrap();
        connection.pragma_update(None, "user_version", 999).unwrap();
        assert!(matches!(migrate(&mut connection), Err(StorageError::TooNew)));
    }
}
