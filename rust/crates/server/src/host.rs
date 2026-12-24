use model::{file::OtherApp, floating::FloatingSize, window::Start};
use std::{
    path::{Path, PathBuf},
    sync::{Mutex, PoisonError},
};
use uuid::Uuid;

/// Things only a desktop can do. Methods may block until the user answers.
pub trait Host: Send + Sync {
    /// Whether the other methods do anything. Copying files works everywhere.
    fn is_available(&self) -> bool;
    /// Both dialogs begin in the folder `start`, if there is one.
    fn pick_folder(&self, start: Option<&Path>) -> Option<PathBuf>;
    fn pick_documents(&self, start: Option<&Path>) -> Vec<PathBuf>;
    /// Shows files in the file manager.
    fn reveal(&self, paths: &[PathBuf]);
    /// Shows what the file manager knows about files.
    fn show_info(&self, paths: &[PathBuf]);
    /// The other apps that can open a file, the usual one first.
    fn apps_for(&self, path: &Path) -> Vec<OtherApp>;
    fn open_with(&self, path: &Path, app: &str);
    /// Opens the system's own terminal.
    fn open_terminal(&self, folder: &Path);
    /// Puts files on the clipboard.
    fn copy_files(&self, paths: Vec<PathBuf>);
    /// The files on the clipboard, wherever they were copied.
    fn copied_files(&self) -> Vec<PathBuf>;
    fn open_window(&self, start: Start);
    /// Opens a small window that stays above all others. `others` is how many there are already.
    fn open_floating(&self, id: Uuid, title: &str, size: FloatingSize, others: usize);
    /// Puts the window above all others.
    fn focus_window(&self, window: Uuid);
    /// Closes the window without asking its page. It may be a floating one.
    fn close_window(&self, window: Uuid);
    /// The user does not want the window to close after all.
    fn keep_window(&self, window: Uuid);
    /// Closes the app and starts it again, with the same windows.
    fn restart(&self);
}

/// A server without a desktop.
#[derive(Default)]
pub struct NoHost {
    /// The browser's clipboard is out of reach for files. This one works within the app.
    copied: Mutex<Vec<PathBuf>>,
}

impl Host for NoHost {
    fn is_available(&self) -> bool {
        false
    }
    fn pick_folder(&self, _: Option<&Path>) -> Option<PathBuf> {
        None
    }
    fn pick_documents(&self, _: Option<&Path>) -> Vec<PathBuf> {
        Vec::new()
    }
    fn reveal(&self, _: &[PathBuf]) {}
    fn show_info(&self, _: &[PathBuf]) {}
    fn apps_for(&self, _: &Path) -> Vec<OtherApp> {
        Vec::new()
    }
    fn open_with(&self, _: &Path, _: &str) {}
    fn open_terminal(&self, _: &Path) {}
    fn copy_files(&self, paths: Vec<PathBuf>) {
        *self.copied.lock().unwrap_or_else(PoisonError::into_inner) = paths;
    }
    fn copied_files(&self) -> Vec<PathBuf> {
        self.copied.lock().unwrap_or_else(PoisonError::into_inner).clone()
    }
    fn open_window(&self, _: Start) {}
    fn open_floating(&self, _: Uuid, _: &str, _: FloatingSize, _: usize) {}
    fn focus_window(&self, _: Uuid) {}
    fn close_window(&self, _: Uuid) {}
    fn keep_window(&self, _: Uuid) {}
    fn restart(&self) {}
}
