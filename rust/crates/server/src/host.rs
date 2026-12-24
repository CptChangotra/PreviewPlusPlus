use std::path::{Path, PathBuf};

/// Things only a desktop can do. Methods may block until the user answers.
pub trait Host: Send + Sync {
    /// Whether the other methods do anything.
    fn is_available(&self) -> bool;
    fn pick_folder(&self) -> Option<PathBuf>;
    fn pick_document(&self) -> Option<PathBuf>;
    /// Shows a file in the file manager.
    fn reveal(&self, path: &Path);
    /// Puts the window above all others.
    fn come_to_front(&self);
    /// Closes the app and starts it again, with `open` in view.
    fn restart(&self, open: Option<PathBuf>);
}

/// A server without a desktop.
pub struct NoHost;

impl Host for NoHost {
    fn is_available(&self) -> bool {
        false
    }
    fn pick_folder(&self) -> Option<PathBuf> {
        None
    }
    fn pick_document(&self) -> Option<PathBuf> {
        None
    }
    fn reveal(&self, _: &Path) {}
    fn come_to_front(&self) {}
    fn restart(&self, _: Option<PathBuf>) {}
}
