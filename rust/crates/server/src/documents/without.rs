//! Pages without some of their annotations. While one is moved, the window draws it itself.

use super::{Documents, pdf_cache::OpenPdf};
use crate::error::Result;
use model::document::FileVersion;
use pdf::PdfFile;
use std::sync::{Arc, Mutex, PoisonError};

/// The last few, because a page is asked for in several sizes and pieces.
#[derive(Default)]
pub struct Reduced(Mutex<Vec<Entry>>);

struct Entry {
    version: FileVersion,
    missing: Vec<String>,
    file: Arc<PdfFile>,
}

const CAPACITY: usize = 4;

impl Documents {
    pub fn without(&self, open: &OpenPdf, missing: Vec<String>) -> Result<Arc<PdfFile>> {
        // Held all the time: requests that come together want the same file.
        let mut entries = self.reduced.0.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(known) = entries.iter().find(|known| known.version == open.version && known.missing == missing) {
            return Ok(known.file.clone());
        }
        let file = Arc::new(PdfFile::open(Arc::new(pdf::edit::without(&open.file, &missing)?))?);
        if entries.len() == CAPACITY {
            entries.remove(0);
        }
        entries.push(Entry { version: open.version.clone(), missing, file: file.clone() });
        Ok(file)
    }
}
