use crate::schema;
use model::settings::Settings;
use rusqlite::Connection;
use std::{
    path::Path,
    sync::{Mutex, MutexGuard, PoisonError},
    time::Duration,
};

pub type Result<T> = std::result::Result<T, StorageError>;

#[derive(Debug, thiserror::Error)]
pub enum StorageError {
    #[error("The app's database could not be used: {0}")]
    Database(#[from] rusqlite::Error),
    #[error("The app's database was made by a newer version of the app.")]
    TooNew,
    #[error("Saved state could not be encoded: {0}")]
    Encoding(#[from] serde_json::Error),
    #[error("The folder for the app's data could not be created: {0}")]
    Folder(#[from] std::io::Error),
}

/// Shared by all requests. Statements are short, so one connection is enough.
pub struct Store {
    connection: Mutex<Connection>,
}

impl Store {
    pub fn open(path: &Path) -> Result<Self> {
        if let Some(folder) = path.parent() {
            std::fs::create_dir_all(folder)?;
        }
        let is_new = !path.exists();
        let store = Self::prepare(Connection::open(path)?)?;
        if is_new {
            // Only new users are offered the tour. Whoever updates is not interrupted.
            store.save_settings(&Settings { tour_pending: true, ..Settings::default() })?;
        }
        Ok(store)
    }

    /// Forgets everything when dropped. For tests.
    pub fn in_memory() -> Result<Self> {
        Self::prepare(Connection::open_in_memory()?)
    }

    fn prepare(mut connection: Connection) -> Result<Self> {
        // The command line may write while the server is running.
        connection.busy_timeout(Duration::from_secs(5))?;
        connection.pragma_update(None, "journal_mode", "WAL")?;
        connection.pragma_update(None, "foreign_keys", true)?;
        schema::migrate(&mut connection)?;
        Ok(Self { connection: Mutex::new(connection) })
    }

    pub(crate) fn connection(&self) -> MutexGuard<'_, Connection> {
        // SQLite rolls back a statement that panicked, so the connection is still sound.
        self.connection.lock().unwrap_or_else(PoisonError::into_inner)
    }
}
