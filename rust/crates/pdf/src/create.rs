//! New documents.

use crate::{Result, edit::save, pages::study};
use lopdf::{Document, Object, ObjectId, dictionary};
use model::pdf::PageStyle;

/// A one-page A4 document.
pub fn blank(style: PageStyle) -> Result<Vec<u8>> {
    let mut document = Document::with_version("1.7");
    let page = study::page(&mut document, study::A4, style);
    finish(document, vec![page])
}

/// Ties pages that are already among the document's objects together into a file.
pub(crate) fn finish(mut document: Document, pages: Vec<ObjectId>) -> Result<Vec<u8>> {
    let root = document.new_object_id();
    for &page in &pages {
        document.get_dictionary_mut(page)?.set("Parent", root);
    }
    let count = pages.len() as i64;
    let kids: Vec<Object> = pages.into_iter().map(Object::Reference).collect();
    document.set_object(root, dictionary! { "Type" => "Pages", "Kids" => kids, "Count" => count });
    let catalog = document.add_object(dictionary! { "Type" => "Catalog", "Pages" => root });
    document.trailer.set("Root", catalog);
    save(document)
}
