//! The files of a workspace.
//!
//! Every path that reaches the disk goes through [`Folder`], which refuses to leave
//! the workspace however the path is written and wherever symlinks lead.

mod content;
mod error;
mod everywhere;
mod folder;
mod names;
mod operations;
mod trash_can;
mod tree;
mod version;
mod watcher;

pub use content::{overwrite, read_bytes, read_text, read_words, replace, write_new};
pub use error::{LibraryError, Result};
pub use everywhere::{places_in, search_places};
pub use folder::Folder;
pub use names::check_name;
pub use operations::{create_file, create_folder, duplicate, move_to, paste, rename, with_extension};
pub use trash_can::{Discarded, TrashCan};
pub use tree::{file_paths, listed_files, read_tree, sort};
pub use version::version_of;
pub use watcher::Watcher;
