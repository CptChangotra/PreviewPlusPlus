//! Text found by OCR, kept on disk because finding it takes seconds per page.

use model::{document::FileVersion, pdf::TextLine};
use std::{fs, path::PathBuf};

pub struct Recognized(PathBuf);

impl Recognized {
    pub fn new(folder: PathBuf) -> Self {
        Self(folder)
    }

    pub fn load(&self, version: &FileVersion, page: usize) -> Option<Vec<TextLine>> {
        serde_json::from_slice(&fs::read(self.file(version, page)).ok()?).ok()
    }

    /// Losing the result only means recognising the page again, so failures are not reported.
    pub fn save(&self, version: &FileVersion, page: usize, lines: &[TextLine]) {
        let file = self.file(version, page);
        let saved = fs::create_dir_all(self.0.join(&version.0))
            .and_then(|()| fs::write(file, serde_json::to_vec(lines).unwrap_or_default()));
        if let Err(error) = saved {
            tracing::warn!("recognised text could not be kept: {error}");
        }
    }

    /// Follows a document to its next version.
    pub fn carry(&self, from: &FileVersion, to: &FileVersion) {
        let _ = fs::rename(self.0.join(&from.0), self.0.join(&to.0));
    }

    fn file(&self, version: &FileVersion, page: usize) -> PathBuf {
        self.0.join(&version.0).join(format!("{page}.json"))
    }
}
