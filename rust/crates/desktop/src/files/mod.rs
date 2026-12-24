//! Files on their way to other programs, the way Linux desktops do it. Windows will need its own.
//!
//! Swift: FileOperationHelpers.swift

mod apps;
mod clipboard;
mod manager;
mod terminal;

pub use apps::{apps_for, open_with};
pub use clipboard::{ask_for_copied, copy};
pub use manager::{reveal, show_info};
pub use terminal::open_terminal;

use gtk::gio::{self, prelude::FileExt};
use std::path::{Path, PathBuf};

fn addresses(paths: &[PathBuf]) -> Vec<String> {
    paths.iter().map(|path| gio::File::for_path(path).uri().to_string()).collect()
}

/// The path behind a `file:` address.
fn path_of(address: &str) -> Option<PathBuf> {
    gio::File::for_uri(address).path()
}

fn folder_of(path: &Path) -> &Path {
    if path.is_dir() { path } else { path.parent().unwrap_or(path) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addresses_lead_back_to_their_files() {
        let paths = [PathBuf::from("/home/me/Übung 1 #todo.pdf"), PathBuf::from("/tmp/100%")];
        let back: Vec<_> = addresses(&paths).iter().filter_map(|address| path_of(address)).collect();
        assert_eq!(back, paths);
        assert_eq!(path_of("https://example.com/a.pdf"), None);
    }
}
