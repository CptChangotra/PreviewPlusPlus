//! The words of PDFs and books, for searching a workspace again and again.

use super::{pdf_cache::Stamp, sections::KnownText};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, PoisonError},
};

#[derive(Default)]
pub struct TextCache(Mutex<HashMap<PathBuf, (Stamp, Arc<KnownText>)>>);

impl TextCache {
    /// The lock is not held while reading, so a slow file does not hold up the others.
    pub fn get(&self, path: &Path, read: impl FnOnce() -> KnownText) -> Arc<KnownText> {
        let Ok(stamp) = Stamp::of(path) else { return Arc::default() };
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
