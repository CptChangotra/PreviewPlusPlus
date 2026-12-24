//! [`AnnotationShape`]s to PDF dictionaries.

use super::{appearance, describe::describe, entries, id_of, picture, set_entries};
use crate::{
    PdfError, Result,
    space::{PageSpace, reals},
};
use lopdf::{Dictionary, Document, Object, ObjectId, dictionary, text_string};
use model::pdf::{AnnotationShape, InkColor, TextBoxStyle};
use std::collections::HashSet;

/// Tells viewers to include the annotation when printing.
const PRINT_FLAG: i64 = 4;

/// What to write: an annotation without the place where it is stored.
#[derive(Clone, Copy)]
pub struct Entry<'a> {
    pub id: &'a str,
    pub page: usize,
    pub color: InkColor,
    pub shape: &'a AnnotationShape,
}

pub fn add(document: &mut Document, spaces: &[PageSpace], entry: Entry<'_>) -> Result<()> {
    if find(document, entry.id).is_some() {
        return Err(PdfError::NoSuchAnnotation);
    }
    let picture = match entry.shape {
        AnnotationShape::Picture { png, .. } => {
            Some(picture::embed(document, png.as_deref().ok_or(PdfError::BadPicture)?)?)
        }
        _ => None,
    };
    place(document, spaces, entry, picture)
}

/// Draws an annotation anew, on the page where it is from now on.
pub fn update(document: &mut Document, spaces: &[PageSpace], entry: Entry<'_>) -> Result<()> {
    let (old_page, old_id, position) = find(document, entry.id).ok_or(PdfError::NoSuchAnnotation)?;
    let mut list = entries(document, old_id);
    let picture = match entry.shape {
        // The picture itself is not sent again.
        AnnotationShape::Picture { png: None, .. } => {
            let old = document.dereference(&list[position])?.1.as_dict()?;
            Some(picture::image_of(document, old).ok_or(PdfError::BadPicture)?)
        }
        AnnotationShape::Picture { png: Some(png), .. } => Some(picture::embed(document, png)?),
        _ => None,
    };
    if old_page != entry.page {
        list.remove(position);
        set_entries(document, old_id, list)?;
        return place(document, spaces, entry, picture);
    }
    let dict = build(document, old_id, &spaces[old_page], entry, picture)?;
    match list[position].as_reference() {
        Ok(reference) => {
            document.set_object(reference, dict);
        }
        Err(_) => list[position] = document.add_object(dict).into(),
    }
    Ok(set_entries(document, old_id, list)?)
}

pub fn remove(document: &mut Document, ids: &[String]) -> Result<()> {
    let wanted: HashSet<&str> = ids.iter().map(String::as_str).collect();
    let mut removed = 0;
    let pages: Vec<ObjectId> = document.page_iter().collect();
    for (page_index, page) in pages.into_iter().enumerate() {
        let before = entries(document, page);
        let count = before.len();
        let kept: Vec<Object> = before
            .into_iter()
            .enumerate()
            .filter(|(position, entry)| !wanted.contains(id_of(document, entry, page_index, *position).as_str()))
            .map(|(_, entry)| entry)
            .collect();
        if kept.len() < count {
            removed += count - kept.len();
            set_entries(document, page, kept)?;
        }
    }
    if removed == 0 { Err(PdfError::NoSuchAnnotation) } else { Ok(()) }
}

/// The page with its number, and the position on it.
pub fn find(document: &Document, id: &str) -> Option<(usize, ObjectId, usize)> {
    document.page_iter().enumerate().find_map(|(page_index, page)| {
        let list = entries(document, page);
        let position =
            (0..list.len()).find(|&position| id_of(document, &list[position], page_index, position) == id)?;
        Some((page_index, page, position))
    })
}

/// Puts a new annotation on top of all others.
fn place(document: &mut Document, spaces: &[PageSpace], entry: Entry<'_>, picture: Option<ObjectId>) -> Result<()> {
    let missing = || PdfError::NoSuchPage(entry.page);
    let space = spaces.get(entry.page).ok_or_else(missing)?;
    let page = document.page_iter().nth(entry.page).ok_or_else(missing)?;
    let dict = build(document, page, space, entry, picture)?;
    let reference = document.add_object(dict);
    let mut list = entries(document, page);
    list.push(reference.into());
    Ok(set_entries(document, page, list)?)
}

fn build(
    document: &mut Document,
    page: ObjectId,
    space: &PageSpace,
    entry: Entry<'_>,
    picture: Option<ObjectId>,
) -> Result<Dictionary> {
    let shape = &fitted(entry.shape, space);
    let bounds = shape.bounds();
    let mut dict = dictionary! {
        "Type" => "Annot",
        "NM" => text_string(entry.id),
        "P" => page,
        "F" => PRINT_FLAG,
        "Rect" => reals(space.rect_to_user(bounds)),
        "C" => reals(entry.color.rgb().map(f64::from)),
        "Contents" => text_string(shape.text()),
    };
    describe(&mut dict, space, shape);
    let stream = appearance::draw(document, space, bounds, entry.color, shape, picture);
    let stream = document.add_object(stream);
    dict.set("AP", dictionary! { "N" => stream });
    Ok(dict)
}

/// Text boxes grow downwards until all their words fit, and stay on the page.
fn fitted(shape: &AnnotationShape, space: &PageSpace) -> AnnotationShape {
    let mut shape = shape.clone();
    if let AnnotationShape::TextBox { rect, text, style } = &mut shape {
        style.size = TextBoxStyle::valid_size(style.size);
        rect.height = rect.height.max(appearance::text_height(text, rect.width, style));
        *rect = rect.within(space.size().width, space.size().height);
    }
    shape
}
