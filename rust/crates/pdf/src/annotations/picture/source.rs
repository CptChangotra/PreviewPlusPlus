//! Gets the whole picture back out of an annotation that shows it turned or cropped.

use crate::{PageImage, PdfError, PdfFile, Result, create, render};
use lopdf::{Dictionary, Document, Object, ObjectId, Stream, dictionary};
use std::sync::Arc;

/// The macOS app nests its drawing a few times.
const DEEPEST: usize = 6;

/// The picture an annotation draws.
pub fn image_of(document: &Document, annotation: &Dictionary) -> Option<ObjectId> {
    let appearance = annotation.get_deref(b"AP", document).ok()?.as_dict().ok()?;
    image_in(document, appearance.get_deref(b"N", document).ok()?.as_stream().ok()?, DEEPEST)
}

fn image_in(document: &Document, form: &Stream, depth: usize) -> Option<ObjectId> {
    let resources = form.dict.get_deref(b"Resources", document).ok()?.as_dict().ok()?;
    let objects = resources.get_deref(b"XObject", document).ok()?.as_dict().ok()?;
    objects.iter().find_map(|(_, entry)| {
        let id = entry.as_reference().ok()?;
        let stream = document.get_object(id).ok()?.as_stream().ok()?;
        match stream.dict.get_deref(b"Subtype", document).ok()?.as_name().ok()? {
            b"Image" => Some(id),
            b"Form" if depth > 0 => image_in(document, stream, depth - 1),
            _ => None,
        }
    })
}

/// Draws it on a page of its own, which works for every kind of compression and colour.
pub fn render(mut document: Document, image: ObjectId) -> Result<PageImage> {
    let picture = &document.get_object(image)?.as_stream()?.dict;
    let side = |key: &[u8]| -> Result<i64> { Ok(picture.get_deref(key, &document)?.as_i64()?) };
    let (width, height) = (side(b"Width")?, side(b"Height")?);
    if width < 1 || height < 1 {
        return Err(PdfError::BadPicture);
    }
    let draw = format!("{width} 0 0 {height} 0 0 cm /Pic Do");
    let content = document.add_object(Stream::new(dictionary! {}, draw.into_bytes()));
    let page = document.add_object(dictionary! {
        "Type" => "Page",
        "MediaBox" => vec![0.into(), 0.into(), width.into(), height.into()],
        "Resources" => dictionary! { "XObject" => dictionary! { "Pic" => Object::Reference(image) } },
        "Contents" => content,
    });
    document.trailer = Dictionary::new();
    let file = PdfFile::open(Arc::new(create::finish(document, vec![page])?))?;
    Ok(render::transparent(file.page(0)?))
}
