//! Documents in memory: opened PDFs, recognised text and what undo needs.

mod excerpt;
mod exports;
mod foreign;
mod history;
mod pdf_cache;
mod pdf_editing;
mod recognized;
mod recognizing;
mod search;
mod sections;
mod text_cache;
mod without;

pub use excerpt::excerpt;
pub use history::Direction;
pub use search::search;

use foreign::Foreign;
use history::Histories;
use pdf_cache::PdfCache;
use recognized::Recognized;
use std::{path::PathBuf, sync::Mutex};
use text_cache::TextCache;
use without::Reduced;

pub struct Documents {
    pdfs: PdfCache,
    reduced: Reduced,
    texts: TextCache,
    foreign: Foreign,
    histories: Mutex<Histories>,
    pub recognized: Recognized,
}

impl Documents {
    pub fn new(recognized: PathBuf) -> Self {
        Self {
            pdfs: PdfCache::default(),
            reduced: Reduced::default(),
            texts: TextCache::default(),
            foreign: Foreign::default(),
            histories: Mutex::default(),
            recognized: Recognized::new(recognized),
        }
    }
}
