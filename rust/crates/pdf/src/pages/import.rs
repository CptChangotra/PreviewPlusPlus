//! Copies pages in from another PDF.

use super::PageTree;
use crate::{PdfError, Result};
use lopdf::Document;

/// Copies the pages in `wanted`, or all of them when it is empty.
pub fn import(document: &mut Document, tree: &mut PageTree, source: &[u8], at: usize, wanted: &[usize]) -> Result<()> {
    if at > tree.pages.len() {
        return Err(PdfError::NoSuchPage(at));
    }
    let mut source = Document::load_mem(source)?;
    if source.is_encrypted() {
        return Err(PdfError::Locked);
    }
    // New numbers keep the two files' objects apart.
    source.renumber_objects_with(document.max_id + 1);
    let all = PageTree::read(&mut source)?.pages;
    if let Some(missing) = wanted.iter().find(|page| **page >= all.len()) {
        return Err(PdfError::NoSuchPage(*missing));
    }
    let is_wanted = |page: usize| wanted.is_empty() || wanted.contains(&page);
    let pages: Vec<_> =
        all.into_iter().enumerate().filter(|(index, _)| is_wanted(*index)).map(|(_, page)| page).collect();
    document.max_id = source.max_id;
    document.objects.append(&mut source.objects);
    tree.pages.splice(at..at, pages);
    Ok(())
}
