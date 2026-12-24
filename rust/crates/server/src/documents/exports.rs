//! Copies of a PDF in another form (Swift: WorkspaceSessionController+DocumentExport.swift).

use super::{Documents, pdf_cache::OpenPdf, recognizing::text_of};
use crate::{error::Result, projects::Project};
use library::LibraryError;
use model::pdf::{ExportRequest, PdfExport};

impl Documents {
    /// Writes a new file and returns its path.
    pub fn export(&self, project: &Project, path: &str, request: &ExportRequest) -> Result<String> {
        let open = self.pdf(project, path)?;
        // Marks and numbers of pages belong to the version they were chosen in.
        if open.version != request.base {
            return Err(LibraryError::Conflict.into());
        }
        let bytes = match &request.export {
            PdfExport::Copy => library::read_bytes(&project.folder, path)?,
            PdfExport::Flattened => pdf::flatten::export(&open.file)?,
            PdfExport::Redacted(marks) => pdf::redact::export(&open.file, marks)?,
            PdfExport::Pages(pages) => pdf::edit::extract(&open.file, pages)?,
            PdfExport::Markdown => self.to_markdown(project, path, &open)?.into_bytes(),
        };
        let name = request.export.complete(&request.name);
        Ok(library::write_new(&project.folder, &request.folder, &name, &bytes)?)
    }

    /// The text as a note. That of scans is recognised first, where that is possible.
    fn to_markdown(&self, project: &Project, path: &str, open: &OpenPdf) -> Result<String> {
        Ok(match pdf::markdown::remembered(&open.file) {
            Some(markdown) => markdown,
            None => {
                let pages = (0..open.file.page_count()).map(|page| {
                    let known = self.known_text(open, page)?;
                    let read =
                        || if ocr::is_available() { self.recognize(project, path, page) } else { Ok(Vec::new()) };
                    Ok(text_of(&known.map_or_else(read, Ok)?))
                });
                pdf::markdown::from_pages(&pages.collect::<Result<Vec<_>>>()?)
            }
        })
    }
}
