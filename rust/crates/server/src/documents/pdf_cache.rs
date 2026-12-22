use crate::error::Result;
use library::version_of;
use model::document::FileVersion;
use pdf::PdfFile;
use std::{
    fs::{self, Metadata},
    io,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, PoisonError},
    time::SystemTime,
};

/// Enough for four split panes and the documents their notes embed.
const CAPACITY: usize = 8;

pub struct OpenPdf {
    pub file: PdfFile,
    pub version: FileVersion,
}

/// Keeps recently used PDFs parsed. The most recent one is last.
#[derive(Default)]
pub struct PdfCache(Mutex<Vec<(PathBuf, Stamp, Arc<OpenPdf>)>>);

/// Tells whether a file changed without reading it.
#[derive(Clone, PartialEq)]
pub struct Stamp {
    length: u64,
    modified: Option<SystemTime>,
}

impl Stamp {
    pub fn of(path: &Path) -> io::Result<Self> {
        Ok(Self::from(&fs::metadata(path)?))
    }
}

impl From<&Metadata> for Stamp {
    fn from(metadata: &Metadata) -> Self {
        Self { length: metadata.len(), modified: metadata.modified().ok() }
    }
}

impl PdfCache {
    pub fn get(&self, path: &Path) -> Result<Arc<OpenPdf>> {
        // Taken before reading: if the file changes meanwhile, the next call reads it again.
        let stamp = Stamp::of(path).map_err(library::LibraryError::from)?;
        if let Some(found) = self.find(path, &stamp) {
            return Ok(found);
        }
        let bytes = Arc::new(fs::read(path).map_err(library::LibraryError::from)?);
        let open = Arc::new(OpenPdf { version: version_of(&bytes), file: PdfFile::open(bytes)? });
        let mut entries = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        entries.retain(|(known, ..)| known != path);
        if entries.len() == CAPACITY {
            entries.remove(0);
        }
        entries.push((path.to_owned(), stamp, open.clone()));
        Ok(open)
    }

    fn find(&self, path: &Path, stamp: &Stamp) -> Option<Arc<OpenPdf>> {
        let mut entries = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        let position = entries.iter().position(|(known, known_stamp, _)| known == path && known_stamp == stamp)?;
        let entry = entries.remove(position);
        let found = entry.2.clone();
        entries.push(entry);
        Some(found)
    }
}
