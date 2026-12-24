//! Draws annotations into the pages themselves, where nobody can move or remove them any more.

use super::{entries, numbers};
use crate::{PdfError, PdfFile, Result, edit::save, pages::PageTree};
use hayro::kurbo::{Affine, Rect};
use lopdf::{Dictionary, Document, Object, ObjectId, Stream, dictionary};
use std::fmt::Write;

/// The flags of an annotation that nobody is meant to see.
const HIDDEN: i64 = 1 << 1 | 1 << 5;

pub fn export(file: &PdfFile) -> Result<Vec<u8>> {
    if file.is_encrypted() {
        return Err(PdfError::Encrypted);
    }
    let mut document = file.document()?;
    // Gives every page resources of its own, which are about to grow.
    for page in PageTree::read(&mut document)?.pages {
        flatten(&mut document, page)?;
    }
    // Fields of forms are drawings from now on.
    document.catalog_mut()?.remove(b"AcroForm");
    save(document)
}

fn flatten(document: &mut Document, page: ObjectId) -> Result<()> {
    let (mut kept, mut drawings) = (Vec::new(), Vec::new());
    for entry in entries(document, page) {
        let Ok((_, Object::Dictionary(dict))) = document.dereference(&entry) else { continue };
        let kind = dict.get_deref(b"Subtype", document).and_then(Object::as_name).unwrap_or_default();
        let flags = dict.get_deref(b"F", document).and_then(Object::as_i64).unwrap_or_default();
        match drawing(document, dict) {
            _ if kind == b"Link" => kept.push(entry),
            _ if kind == b"Popup" || flags & HIDDEN != 0 => {}
            Some(drawing) => drawings.push(drawing),
            // Better left as it is than lost.
            None => kept.push(entry),
        }
    }
    document.get_dictionary_mut(page)?.set("Annots", kept);
    if drawings.is_empty() {
        return Ok(());
    }

    let mut resources = copy(document, document.get_dictionary(page)?, b"Resources");
    let mut objects = copy(document, &resources, b"XObject");
    let mut operators = String::from("\nQ\n");
    for (index, (form, matrix)) in drawings.into_iter().enumerate() {
        let name = (index..).map(|number| format!("Flat{number}")).find(|name| !objects.has(name.as_bytes()));
        let name = name.unwrap_or_default();
        let matrix = matrix.map(|part| format!("{part:.6}")).join(" ");
        let _ = writeln!(operators, "q {matrix} cm /{name} Do Q");
        objects.set(name, form);
        let form = &mut document.get_object_mut(form)?.as_stream_mut()?.dict;
        form.set("Type", "XObject");
        form.set("Subtype", "Form");
    }
    resources.set("XObject", objects);

    let old = document.get_dictionary(page)?.get(b"Contents").cloned();
    let old = match old {
        Ok(Object::Reference(id)) => match document.get_object(id)? {
            Object::Array(parts) => parts.clone(),
            _ => vec![id.into()],
        },
        Ok(Object::Array(parts)) => parts,
        _ => Vec::new(),
    };
    // The page may leave its settings changed at the end.
    let start = document.add_object(Stream::new(dictionary! {}, b"q\n".to_vec()));
    let end = document.add_object(Stream::new(dictionary! {}, operators.into_bytes()));
    let contents: Vec<Object> = [vec![start.into()], old, vec![end.into()]].concat();
    let page = document.get_dictionary_mut(page)?;
    page.set("Resources", resources);
    page.set("Contents", contents);
    Ok(())
}

fn copy(document: &Document, dict: &Dictionary, key: &[u8]) -> Dictionary {
    dict.get_deref(key, document).and_then(Object::as_dict).cloned().unwrap_or_default()
}

/// What an annotation looks like, and the matrix that brings it to its place.
fn drawing(document: &Document, dict: &Dictionary) -> Option<(ObjectId, [f64; 6])> {
    let mut appearance = dict.get_deref(b"AP", document).ok()?.as_dict().ok()?.get(b"N").ok()?;
    if let Ok((_, Object::Dictionary(states))) = document.dereference(appearance) {
        // A box that can be ticked has one drawing for each state.
        appearance = states.get(dict.get_deref(b"AS", document).ok()?.as_name().ok()?).ok()?;
    }
    let id = appearance.as_reference().ok()?;
    let form = &document.get_object(id).ok()?.as_stream().ok()?.dict;
    let inner = numbers::<6>(document, form, b"Matrix").map_or(Affine::IDENTITY, Affine::new);
    let drawn = inner.transform_rect_bbox(rect(numbers(document, form, b"BBox")?));
    let place = rect(numbers(document, dict, b"Rect")?);
    if drawn.width() <= 0.0 || drawn.height() <= 0.0 {
        return None;
    }
    let (sx, sy) = (place.width() / drawn.width(), place.height() / drawn.height());
    Some((id, [sx, 0.0, 0.0, sy, place.x0 - drawn.x0 * sx, place.y0 - drawn.y0 * sy]))
}

fn rect([x0, y0, x1, y1]: [f64; 4]) -> Rect {
    Rect::new(x0, y0, x1, y1).abs()
}
