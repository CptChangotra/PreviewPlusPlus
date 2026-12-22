//! The app's memory, in one SQLite file.
//!
//! Documents themselves are never stored here: they stay ordinary files.

mod database;
mod schema;
mod sessions;
mod settings;
mod status_tags;
mod workspaces;

pub use database::{Result, StorageError, Store};
