//! Documents in memory: opened PDFs, recognised text and what undo needs.

mod history;
mod pdf_cache;
mod pdf_editing;
mod recognized;
mod search;
mod text_cache;

pub use history::Direction;
pub use search::search;

use history::Histories;
use pdf_cache::PdfCache;
use recognized::Recognized;
use std::{path::PathBuf, sync::Mutex};
use text_cache::TextCache;

pub struct Documents {
    pdfs: PdfCache,
    texts: TextCache,
    histories: Mutex<Histories>,
    pub recognized: Recognized,
}

impl Documents {
    pub fn new(recognized: PathBuf) -> Self {
        Self {
            pdfs: PdfCache::default(),
            texts: TextCache::default(),
            histories: Mutex::default(),
            recognized: Recognized::new(recognized),
        }
    }
}
