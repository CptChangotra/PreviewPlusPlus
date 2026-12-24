//! Changing PDFs on disk.

use super::{Documents, history::Direction, pdf_cache::OpenPdf};
use crate::{
    error::{AppError, Result},
    projects::Project,
};
use library::LibraryError;
use model::{
    app::ErrorCode,
    document::FileVersion,
    pdf::{PdfEdit, PdfInfo},
};
use std::sync::{Arc, PoisonError};

impl Documents {
    pub fn pdf(&self, project: &Project, path: &str) -> Result<Arc<OpenPdf>> {
        self.pdfs.get(&project.folder.existing(path)?)
    }

    pub fn pdf_info(&self, project: &Project, path: &str) -> Result<PdfInfo> {
        let open = self.pdf(project, path)?;
        let real = project.folder.existing(path)?;
        let histories = self.histories.lock().unwrap_or_else(PoisonError::into_inner);
        let (can_undo, can_redo) = histories.state(&real, &open.version);
        Ok(PdfInfo {
            version: open.version.clone(),
            pages: open.file.page_sizes(),
            labels: open.file.labels(),
            outline: open.file.outline(),
            read_only: open.file.is_encrypted(),
            can_undo,
            can_redo,
        })
    }

    pub fn edit_pdf(&self, project: &Project, path: &str, base: &FileVersion, edit: &PdfEdit) -> Result<PdfInfo> {
        let open = self.pdf(project, path)?;
        if open.version != *base {
            return Err(LibraryError::Conflict.into());
        }
        let source = match edit {
            PdfEdit::ImportPages { source, .. } => Some(self.pdf(project, source)?),
            _ => None,
        };
        let edited = pdf::edit::apply(&open.file, edit, source.as_ref().map(|source| source.file.bytes().as_slice()))?;
        let real = project.folder.existing(path)?;
        let version = library::replace(&project.folder, path, base, &edited)?;
        let before = (&open.version, open.file.bytes().clone());
        self.histories.lock().unwrap_or_else(PoisonError::into_inner).record(&real, before, version.clone());
        self.carry_recognized(&open, project, path, &version);
        self.pdf_info(project, path)
    }

    pub fn step_pdf(&self, project: &Project, path: &str, base: &FileVersion, direction: Direction) -> Result<PdfInfo> {
        let open = self.pdf(project, path)?;
        let real = project.folder.existing(path)?;
        let target = {
            let histories = self.histories.lock().unwrap_or_else(PoisonError::into_inner);
            histories.peek(&real, base, direction)
        };
        let target = target.ok_or_else(|| AppError::new(ErrorCode::Invalid, "There is nothing to undo or redo."))?;
        let version = library::replace(&project.folder, path, base, &target)?;
        let left = open.file.bytes().clone();
        self.histories.lock().unwrap_or_else(PoisonError::into_inner).step(&real, left, version.clone(), direction);
        self.carry_recognized(&open, project, path, &version);
        self.pdf_info(project, path)
    }

    /// Recognised text stays valid as long as the pages are the same ones.
    fn carry_recognized(&self, before: &OpenPdf, project: &Project, path: &str, version: &FileVersion) {
        if self.pdf(project, path).is_ok_and(|after| after.file.page_sizes() == before.file.page_sizes()) {
            self.recognized.carry(&before.version, version);
        }
    }
}
