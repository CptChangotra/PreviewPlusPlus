//! The files of a workspace.
//!
//! Every path that reaches the disk goes through [`Folder`], which refuses to leave
//! the workspace however the path is written and wherever symlinks lead.

mod content;
mod error;
mod folder;
mod names;
mod operations;
mod trash_can;
mod tree;
mod version;
mod watcher;

pub use content::{read_bytes, read_text, replace, write_new};
pub use error::{LibraryError, Result};
pub use folder::Folder;
pub use names::check_name;
pub use operations::{create_file, create_folder, duplicate, move_to, rename};
pub use trash_can::TrashCan;
pub use tree::{file_paths, read_tree};
pub use version::version_of;
pub use watcher::Watcher;
