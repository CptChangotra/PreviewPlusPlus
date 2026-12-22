//! Copies pages in from another PDF.

use super::PageTree;
use crate::{PdfError, Result};
use lopdf::Document;

pub fn import(document: &mut Document, tree: &mut PageTree, source: &[u8], at: usize) -> Result<()> {
    if at > tree.pages.len() {
        return Err(PdfError::NoSuchPage(at));
    }
    let mut source = Document::load_mem(source)?;
    if source.is_encrypted() {
        return Err(PdfError::Locked);
    }
    // New numbers keep the two files' objects apart.
    source.renumber_objects_with(document.max_id + 1);
    let pages = PageTree::read(&mut source)?.pages;
    document.max_id = source.max_id;
    document.objects.append(&mut source.objects);
    tree.pages.splice(at..at, pages);
    Ok(())
}
