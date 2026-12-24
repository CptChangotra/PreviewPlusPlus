//! What a file manager shows of a note or a book when somebody only wants a quick look.
//!
//! It is one page with everything in it. Nothing is loaded from elsewhere, and nothing leads away.
//!
//! Swift: PreviewQuickLook

mod book;
mod frame;
mod note;

use std::path::Path;

pub type Result<T> = std::result::Result<T, GlanceError>;

#[derive(Debug, thiserror::Error)]
pub enum GlanceError {
    #[error("Only notes and books have a preview.")]
    Unsupported,
    #[error(transparent)]
    Book(#[from] epub::EpubError),
    #[error("The file could not be read: {0}")]
    Io(#[from] std::io::Error),
}

/// `script` gives the libraries for formulas and diagrams. They are large, so only pages that need
/// them get them.
pub fn page(path: &Path, is_dark: bool, script: impl Fn(&str) -> Option<String>) -> Result<String> {
    let extension = path.extension().unwrap_or_default().to_string_lossy().to_lowercase();
    match extension.as_str() {
        "epub" => book::page(path, is_dark),
        "md" | "markdown" => note::page(path, is_dark, script),
        _ => Err(GlanceError::Unsupported),
    }
}
