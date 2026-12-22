//! [`AnnotationShape`]s to PDF dictionaries.

use super::{PICTURE_KEY, appearance, entries, id_of, picture, set_entries, typeset};
use crate::{
    PdfError, Result,
    space::{PageSpace, real, reals},
};
use lopdf::{Dictionary, Document, Object, ObjectId, dictionary, text_string};
use model::pdf::{AnnotationShape, Figure, InkColor, MarkupStyle, NOTE_SIZE, Point, Rect, TEXT_BOX_PADDING};
use std::collections::HashSet;

/// Tells viewers to include the annotation when printing.
const PRINT_FLAG: i64 = 4;
/// Room for an arrow's head beside its line.
const ARROW_MARGIN: f64 = 14.0;

pub fn add(
    document: &mut Document,
    page: ObjectId,
    space: &PageSpace,
    color: InkColor,
    shape: &AnnotationShape,
) -> Result<()> {
    let id = uuid::Uuid::new_v4().to_string();
    let dict = build(document, page, space, color, shape, &id)?;
    let reference = document.add_object(dict);
    let mut list = entries(document, page);
    list.push(reference.into());
    Ok(set_entries(document, page, list)?)
}

pub fn update(
    document: &mut Document,
    spaces: &[PageSpace],
    id: &str,
    color: InkColor,
    shape: &AnnotationShape,
) -> Result<()> {
    let (page_index, page, position) = find(document, id).ok_or(PdfError::NoSuchAnnotation)?;
    let space = &spaces[page_index];
    let mut list = entries(document, page);
    let replacement = match shape {
        // The picture itself is not sent again. Viewers stretch it to the new rectangle.
        AnnotationShape::Picture { rect, png: None } => {
            let mut dict = document.dereference(&list[position])?.1.as_dict()?.clone();
            dict.set("Rect", reals(space.rect_to_user(*rect)));
            dict
        }
        _ => build(document, page, space, color, shape, id)?,
    };
    match list[position].as_reference() {
        Ok(reference) => {
            document.set_object(reference, replacement);
        }
        Err(_) => list[position] = document.add_object(replacement).into(),
    }
    Ok(set_entries(document, page, list)?)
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

fn find(document: &Document, id: &str) -> Option<(usize, ObjectId, usize)> {
    document.page_iter().enumerate().find_map(|(page_index, page)| {
        let list = entries(document, page);
        let position =
            (0..list.len()).find(|&position| id_of(document, &list[position], page_index, position) == id)?;
        Some((page_index, page, position))
    })
}

fn build(
    document: &mut Document,
    page: ObjectId,
    space: &PageSpace,
    color: InkColor,
    shape: &AnnotationShape,
    id: &str,
) -> Result<Dictionary> {
    let shape = &fitted(shape);
    let bounds = bounds(shape);
    let mut dict = dictionary! {
        "Type" => "Annot",
        "NM" => text_string(id),
        "P" => page,
        "F" => PRINT_FLAG,
        "Rect" => reals(space.rect_to_user(bounds)),
        "C" => reals(color.rgb().map(f64::from)),
        "Contents" => text_string(shape.text()),
    };
    describe(&mut dict, space, color, shape);
    let picture = match shape {
        AnnotationShape::Picture { png, .. } => {
            Some(picture::embed(document, png.as_deref().ok_or(PdfError::BadPicture)?)?)
        }
        _ => None,
    };
    let stream = appearance::draw(space, bounds, color, shape, picture);
    let stream = document.add_object(stream);
    dict.set("AP", dictionary! { "N" => stream });
    Ok(dict)
}

/// The entries that let any program understand and edit the annotation, not just show it.
fn describe(dict: &mut Dictionary, space: &PageSpace, color: InkColor, shape: &AnnotationShape) {
    let points = |points: &[Point]| reals(points.iter().flat_map(|p| space.point_to_user(*p)));
    let border = |width: f64| dictionary! { "Type" => "Border", "W" => real(width), "S" => "S" };
    match shape {
        AnnotationShape::Markup { style, lines, .. } => {
            let subtype = match style {
                MarkupStyle::Highlight => "Highlight",
                MarkupStyle::Underline => "Underline",
                MarkupStyle::Strikethrough => "StrikeOut",
            };
            let corners: Vec<Point> = lines.iter().flat_map(corners).collect();
            dict.set("Subtype", subtype);
            dict.set("QuadPoints", points(&corners));
        }
        AnnotationShape::Note { .. } => {
            dict.set("Subtype", "Text");
            dict.set("Name", "Note");
        }
        AnnotationShape::TextBox { font_size, .. } => {
            let [r, g, b] = color.rgb();
            dict.set("Subtype", "FreeText");
            dict.set("DA", Object::string_literal(format!("/Helv {font_size} Tf {r} {g} {b} rg")));
            // Here `C` would be the background, which stays clear.
            dict.remove(b"C");
        }
        AnnotationShape::Ink { strokes, width } => {
            dict.set("Subtype", "Ink");
            dict.set("InkList", Object::Array(strokes.iter().map(|stroke| points(stroke)).collect()));
            dict.set("BS", border(*width));
        }
        AnnotationShape::Figure { figure, start, end, width } => {
            dict.set("BS", border(*width));
            match figure {
                Figure::Rectangle | Figure::Ellipse => {
                    dict.set("Subtype", if *figure == Figure::Rectangle { "Square" } else { "Circle" });
                    dict.set("RD", reals([*width; 4]));
                }
                Figure::Line | Figure::Arrow => {
                    let ending = if *figure == Figure::Arrow { "OpenArrow" } else { "None" };
                    dict.set("Subtype", "Line");
                    dict.set("L", points(&[*start, *end]));
                    dict.set("LE", vec!["None".into(), ending.into()]);
                }
            }
        }
        AnnotationShape::Picture { .. } => {
            dict.set("Subtype", "Stamp");
            dict.set(PICTURE_KEY, true);
        }
        AnnotationShape::Other { name, .. } => dict.set("Subtype", name.as_str()),
    }
}

/// Top left, top right, bottom left, bottom right: the order viewers expect.
fn corners(line: &Rect) -> [Point; 4] {
    [
        Point { x: line.x, y: line.y },
        Point { x: line.right(), y: line.y },
        Point { x: line.x, y: line.bottom() },
        Point { x: line.right(), y: line.bottom() },
    ]
}

/// Text boxes grow downwards until all their words fit.
fn fitted(shape: &AnnotationShape) -> AnnotationShape {
    let mut shape = shape.clone();
    if let AnnotationShape::TextBox { rect, text, font_size } = &mut shape {
        *font_size = font_size.clamp(4.0, 200.0);
        let needed = typeset::height(text, rect.width - 2.0 * TEXT_BOX_PADDING, *font_size) + 2.0 * TEXT_BOX_PADDING;
        rect.height = rect.height.max(needed);
    }
    shape
}

fn bounds(shape: &AnnotationShape) -> Rect {
    match shape {
        AnnotationShape::Markup { lines, .. } => {
            lines.iter().copied().reduce(|area, line| area.union(&line)).unwrap_or_default()
        }
        AnnotationShape::Note { at, .. } => Rect { x: at.x, y: at.y, width: NOTE_SIZE, height: NOTE_SIZE },
        AnnotationShape::TextBox { rect, .. } | AnnotationShape::Picture { rect, .. } => *rect,
        AnnotationShape::Ink { strokes, width } => {
            Rect::around(strokes.iter().flatten().copied()).unwrap_or_default().expanded(*width)
        }
        AnnotationShape::Figure { figure, start, end, width } => {
            let margin = if *figure == Figure::Arrow { width + ARROW_MARGIN } else { *width };
            Rect::spanning(*start, *end).expanded(margin)
        }
        AnnotationShape::Other { .. } => Rect::default(),
    }
}
