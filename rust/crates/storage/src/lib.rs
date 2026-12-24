//! The app's memory, in one SQLite file.
//!
//! Documents themselves are never stored here: they stay ordinary files.

mod books;
mod closed_windows;
mod database;
mod graph;
mod listed_files;
mod location;
mod moves;
mod recents;
mod schema;
mod sessions;
mod settings;
mod signatures;
mod status_tags;
mod workspaces;

pub use database::{Result, StorageError, Store};
pub use location::{data_folder, database};
