//! Applies one [`PdfEdit`] to a file.

use crate::{
    PdfError, PdfFile, Result, annotations,
    pages::{self, PageTree, study},
};
use lopdf::Document;
use model::pdf::{PageSize, PdfEdit};

/// Returns the edited file's bytes. `source` is the other PDF for [`PdfEdit::ImportPages`].
pub fn apply(file: &PdfFile, edit: &PdfEdit, source: Option<&[u8]>) -> Result<Vec<u8>> {
    if file.is_encrypted() {
        return Err(PdfError::Encrypted);
    }
    let mut document = file.document()?;
    match edit {
        PdfEdit::AddAnnotation { page, color, shape } => {
            let space = *file.spaces().get(*page).ok_or(PdfError::NoSuchPage(*page))?;
            let page = document.page_iter().nth(*page).ok_or(PdfError::NoSuchPage(*page))?;
            annotations::add(&mut document, page, &space, *color, shape)?;
        }
        PdfEdit::UpdateAnnotation { id, color, shape } => {
            annotations::update(&mut document, &file.spaces(), id, *color, shape)?;
        }
        PdfEdit::RemoveAnnotations { ids } => annotations::remove(&mut document, ids)?,
        page_edit => rearrange(file, &mut document, page_edit, source)?,
    }
    save(document)
}

fn rearrange(file: &PdfFile, document: &mut Document, edit: &PdfEdit, source: Option<&[u8]>) -> Result<()> {
    let mut tree = PageTree::read(document)?;
    match edit {
        PdfEdit::RotatePages { pages, degrees } => pages::rotate(document, &tree, pages, *degrees)?,
        PdfEdit::DeletePages { pages } => pages::delete(document, &mut tree, pages)?,
        PdfEdit::DuplicatePages { pages } => pages::duplicate(document, &mut tree, pages)?,
        PdfEdit::MovePage { from, to } => pages::move_page(&mut tree, *from, *to)?,
        PdfEdit::InsertPage { at, style } => {
            if *at > tree.pages.len() {
                return Err(PdfError::NoSuchPage(*at));
            }
            let page = study::page(document, neighbour_size(file, *at), *style);
            tree.pages.insert(*at, page);
        }
        PdfEdit::ImportPages { at, .. } => {
            pages::import(document, &mut tree, source.ok_or(PdfError::Unreadable)?, *at)?;
        }
        PdfEdit::AddAnnotation { .. } | PdfEdit::UpdateAnnotation { .. } | PdfEdit::RemoveAnnotations { .. } => {}
    }
    tree.write(document)
}

/// A new page matches the one before it, so it does not stand out among slides.
fn neighbour_size(file: &PdfFile, at: usize) -> PageSize {
    file.page_sizes().get(at.saturating_sub(1)).copied().unwrap_or(study::A4)
}

pub(crate) fn save(mut document: Document) -> Result<Vec<u8>> {
    document.prune_objects();
    let mut bytes = Vec::new();
    document.save_modern(&mut bytes)?;
    Ok(bytes)
}
