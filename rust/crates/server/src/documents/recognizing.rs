//! Reading the text of scans.

use super::{Documents, pdf_cache::OpenPdf};
use crate::{error::Result, projects::Project};
use library::version_of;
use model::{
    document::{DocumentKind, FileVersion},
    pdf::TextLine,
};
use pdf::RenderOptions;

/// About 300 dpi, which Tesseract is trained for.
const SCALE: f32 = 4.0;

impl Documents {
    /// The text on a page of a PDF or in a picture. What was read once is remembered.
    pub fn recognize(&self, project: &Project, path: &str, page: usize) -> Result<Vec<TextLine>> {
        if DocumentKind::detect(path) == Some(DocumentKind::Image) {
            let image = self.picture(project, path)?;
            return self.once(&version_of(&image), 0, || Ok(ocr::recognize_picture(&image)?));
        }
        let open = self.pdf(project, path)?;
        self.once(&open.version, page, || {
            let size = open.file.page_sizes().get(page).copied().ok_or(pdf::PdfError::NoSuchPage(page))?;
            let image = open.file.render(page, RenderOptions { scale: SCALE, dark: false })?;
            // Very large pages are rendered at a lower scale than asked for.
            let scale = f64::from(image.width) / size.width;
            Ok(ocr::recognize(&image.to_png(), scale)?)
        })
    }

    /// The text on a page. `None` is a scan that nobody has read yet.
    pub fn known_text(&self, open: &OpenPdf, page: usize) -> Result<Option<Vec<TextLine>>> {
        let lines = open.file.text(page)?;
        if lines.iter().any(|line| !line.words.is_empty()) {
            return Ok(Some(lines));
        }
        Ok(self.recognized.load(&open.version, page))
    }

    fn once(
        &self,
        version: &FileVersion,
        page: usize,
        read: impl FnOnce() -> Result<Vec<TextLine>>,
    ) -> Result<Vec<TextLine>> {
        if let Some(known) = self.recognized.load(version, page) {
            return Ok(known);
        }
        let lines = read()?;
        self.recognized.save(version, page, &lines);
        Ok(lines)
    }
}

/// The words as a reader sees them, line by line.
pub(super) fn text_of(lines: &[TextLine]) -> String {
    lines.iter().map(TextLine::text).collect::<Vec<_>>().join("\n")
}
