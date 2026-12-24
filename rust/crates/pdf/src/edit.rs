//! Applies one [`PdfEdit`] to a file.

use crate::{
    PdfError, PdfFile, Result,
    annotations::{self, Entry},
    pages::{self, PageTree, study},
    space::PageSpace,
};
use lopdf::Document;
use model::pdf::{PageSize, PdfEdit};

/// Returns the edited file's bytes. `source` is the other PDF for [`PdfEdit::ImportPages`].
pub fn apply(file: &PdfFile, edit: &PdfEdit, source: Option<&[u8]>) -> Result<Vec<u8>> {
    if file.is_encrypted() {
        return Err(PdfError::Encrypted);
    }
    let mut document = file.document()?;
    if edit.keeps_pages() {
        let spaces = file.spaces();
        edit.parts().iter().try_for_each(|part| annotate(&mut document, &spaces, part))?;
    } else {
        rearrange(file, &mut document, edit, source)?;
    }
    save(document)
}

fn annotate(document: &mut Document, spaces: &[PageSpace], edit: &PdfEdit) -> Result<()> {
    match edit {
        PdfEdit::AddAnnotation { id, page, color, shape } => {
            annotations::add(document, spaces, Entry { id, page: *page, color: *color, shape })
        }
        PdfEdit::UpdateAnnotation { id, page, color, shape } => {
            annotations::update(document, spaces, Entry { id, page: *page, color: *color, shape })
        }
        PdfEdit::RemoveAnnotations { ids } => annotations::remove(document, ids),
        // Only changes to annotations belong together.
        _ => Err(PdfError::NoSuchAnnotation),
    }
}

/// The file without some of its annotations, for drawing what is behind them. Unknown ones do not matter.
pub fn without(file: &PdfFile, ids: &[String]) -> Result<Vec<u8>> {
    let mut document = file.document()?;
    match annotations::remove(&mut document, ids) {
        Ok(()) | Err(PdfError::NoSuchAnnotation) => {}
        Err(error) => return Err(error),
    }
    let mut bytes = Vec::new();
    document.save_to(&mut bytes)?;
    Ok(bytes)
}

/// A new file with only `pages`, in the order they have. Nothing of the others is left in it.
pub fn extract(file: &PdfFile, pages: &[usize]) -> Result<Vec<u8>> {
    let count = file.page_count();
    if let Some(missing) = pages.iter().find(|page| **page >= count) {
        return Err(PdfError::NoSuchPage(*missing));
    }
    let others: Vec<_> = (0..count).filter(|page| !pages.contains(page)).collect();
    if others.is_empty() {
        return Ok(file.bytes().to_vec());
    }
    apply(file, &PdfEdit::DeletePages { pages: others }, None)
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
        PdfEdit::ImportPages { at, pages, .. } => {
            pages::import(document, &mut tree, source.ok_or(PdfError::Unreadable)?, *at, pages)?;
        }
        PdfEdit::AddAnnotation { .. }
        | PdfEdit::UpdateAnnotation { .. }
        | PdfEdit::RemoveAnnotations { .. }
        | PdfEdit::Several { .. } => {}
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
