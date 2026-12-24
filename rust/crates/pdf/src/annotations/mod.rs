//! Annotations, stored as standard PDF annotations so every other program shows them too.

mod appearance;
mod describe;
pub mod flatten;
mod picture;
mod read;
mod text_style;
mod write;

pub use picture::decode as decode_picture;
pub use read::read_all;
pub use write::{Entry, add, remove, update};

use crate::{PageImage, PdfError, Result};
use lopdf::{Dictionary, Document, Object, ObjectId};

/// The whole picture of a picture annotation, as it was before it was turned and cropped.
pub fn whole_picture(document: Document, id: &str) -> Result<PageImage> {
    let (_, page, position) = write::find(&document, id).ok_or(PdfError::NoSuchAnnotation)?;
    let list = entries(&document, page);
    let dict = document.dereference(&list[position])?.1.as_dict()?;
    let image = picture::image_of(&document, dict).ok_or(PdfError::BadPicture)?;
    picture::render(document, image)
}

/// A page's annotation list: references, or dictionaries stored in place.
pub fn entries(document: &Document, page: ObjectId) -> Vec<Object> {
    document
        .get_dictionary(page)
        .and_then(|page| page.get_deref(b"Annots", document))
        .and_then(Object::as_array)
        .cloned()
        .unwrap_or_default()
}

pub fn set_entries(document: &mut Document, page: ObjectId, entries: Vec<Object>) -> lopdf::Result<()> {
    document.get_dictionary_mut(page)?.set("Annots", entries);
    Ok(())
}

/// Exactly `N` numbers stored under `key`.
pub fn numbers<const N: usize>(document: &Document, dict: &Dictionary, key: &[u8]) -> Option<[f64; N]> {
    all_numbers(document, dict, key)?.try_into().ok()
}

fn all_numbers(document: &Document, dict: &Dictionary, key: &[u8]) -> Option<Vec<f64>> {
    let array = dict.get_deref(key, document).ok()?.as_array().ok()?;
    array.iter().map(|value| Some(document.dereference(value).ok()?.1.as_float().ok()?.into())).collect()
}

/// The annotation's own name, or one derived from where it is stored.
fn id_of(document: &Document, entry: &Object, page: usize, position: usize) -> String {
    let named = document
        .dereference(entry)
        .ok()
        .and_then(|(_, object)| object.as_dict().ok()?.get_deref(b"NM", document).ok())
        .and_then(|name| lopdf::decode_text_string(name).ok())
        .filter(|name| !name.is_empty());
    named.unwrap_or_else(|| match entry.as_reference() {
        Ok((number, _)) => format!("object-{number}"),
        Err(_) => format!("page-{page}-{position}"),
    })
}
