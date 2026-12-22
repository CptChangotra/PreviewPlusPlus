//! The words of PDFs and books, for searching a workspace again and again.

use super::pdf_cache::Stamp;
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, PoisonError},
};

/// One string per page or chapter.
pub type Sections = Arc<Vec<String>>;

#[derive(Default)]
pub struct TextCache(Mutex<HashMap<PathBuf, (Stamp, Sections)>>);

impl TextCache {
    /// The lock is not held while reading, so a slow file does not hold up the others.
    pub fn get(&self, path: &Path, read: impl FnOnce() -> Vec<String>) -> Sections {
        let Ok(stamp) = Stamp::of(path) else { return Sections::default() };
        if let Some((known, sections)) = self.0.lock().unwrap_or_else(PoisonError::into_inner).get(path)
            && *known == stamp
        {
            return sections.clone();
        }
        let sections = Arc::new(read());
        self.0.lock().unwrap_or_else(PoisonError::into_inner).insert(path.to_owned(), (stamp, sections.clone()));
        sections
    }
}
