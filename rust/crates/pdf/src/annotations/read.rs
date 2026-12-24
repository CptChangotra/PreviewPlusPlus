//! PDF dictionaries to [`Annotation`]s.

use super::{all_numbers, entries, id_of, numbers, picture, text_style};
use crate::{Result, space::PageSpace};
use lopdf::{Dictionary, Document, Object, decode_text_string};
use model::pdf::{Annotation, AnnotationShape, Figure, InkColor, MarkupStyle, Point, Rect, TextBoxStyle};

pub fn read_all(document: &Document, spaces: &[PageSpace]) -> Result<Vec<Annotation>> {
    let mut found = Vec::new();
    for ((page, page_id), space) in document.page_iter().enumerate().zip(spaces) {
        for (position, entry) in entries(document, page_id).iter().enumerate() {
            let Ok((_, Object::Dictionary(dict))) = document.dereference(entry) else { continue };
            let reader = Reader { document, dict, space };
            if let Some((bounds, color, shape)) = reader.read() {
                found.push(Annotation { id: id_of(document, entry, page, position), page, bounds, color, shape });
            }
        }
    }
    Ok(found)
}

struct Reader<'a> {
    document: &'a Document,
    dict: &'a Dictionary,
    space: &'a PageSpace,
}

impl Reader<'_> {
    fn read(&self) -> Option<(Rect, InkColor, AnnotationShape)> {
        let kind = self.dict.get_deref(b"Subtype", self.document).ok()?.as_name().ok()?;
        let bounds = self.space.rect_to_page(numbers(self.document, self.dict, b"Rect")?);
        let shape = match kind {
            // Part of the document's own machinery rather than something a reader wrote.
            b"Link" | b"Popup" | b"Widget" => return None,
            b"Highlight" => self.markup(MarkupStyle::Highlight),
            b"Underline" | b"Squiggly" => self.markup(MarkupStyle::Underline),
            b"StrikeOut" => self.markup(MarkupStyle::Strikethrough),
            b"Text" => Some(AnnotationShape::Note { at: Point { x: bounds.x, y: bounds.y }, text: self.contents() }),
            b"FreeText" => {
                let style = text_style::read(self.document, self.dict);
                Some(AnnotationShape::TextBox { rect: bounds, text: self.contents(), style })
            }
            b"Ink" => self.ink(),
            b"Square" => self.boxed_figure(Figure::Rectangle, bounds),
            b"Circle" => self.boxed_figure(Figure::Ellipse, bounds),
            b"Line" => self.line(),
            b"Stamp" if picture::is_ours(self.dict) => {
                let place = picture::placement(self.document, self.dict, self.space, bounds);
                Some(AnnotationShape::Picture { place, png: None })
            }
            _ => None,
        };
        let shape = shape.unwrap_or_else(|| AnnotationShape::Other {
            name: String::from_utf8_lossy(kind).into_owned(),
            text: self.contents(),
        });
        let color = match &shape {
            AnnotationShape::TextBox { style: TextBoxStyle { color, .. }, .. } => {
                InkColor::nearest([color.r, color.g, color.b].map(|part| part as f32))
            }
            _ => self.color(),
        };
        Some((bounds, color, shape))
    }

    fn contents(&self) -> String {
        let contents = self.dict.get_deref(b"Contents", self.document).ok();
        contents
            .and_then(|text| decode_text_string(text).ok())
            .unwrap_or_default()
            .replace("\r\n", "\n")
            .replace('\r', "\n")
    }

    fn color(&self) -> InkColor {
        match all_numbers(self.document, self.dict, b"C").as_deref() {
            Some(&[gray]) => InkColor::nearest([gray as f32; 3]),
            Some(&[r, g, b]) => InkColor::nearest([r as f32, g as f32, b as f32]),
            _ => InkColor::default(),
        }
    }

    fn markup(&self, style: MarkupStyle) -> Option<AnnotationShape> {
        let corners = all_numbers(self.document, self.dict, b"QuadPoints")?;
        let lines = corners
            .as_chunks::<8>()
            .0
            .iter()
            .filter_map(|quad| {
                Rect::around(quad.as_chunks::<2>().0.iter().map(|p| self.space.point_to_page(p[0], p[1])))
            })
            .collect();
        Some(AnnotationShape::Markup { style, lines, text: self.contents() })
    }

    fn border_width(&self) -> f64 {
        let style = self.dict.get_deref(b"BS", self.document).ok().and_then(|style| style.as_dict().ok());
        let width = style.and_then(|style| style.get_deref(b"W", self.document).ok()?.as_float().ok());
        width.map_or(1.0, f64::from)
    }

    fn ink(&self) -> Option<AnnotationShape> {
        let strokes = self.dict.get_deref(b"InkList", self.document).ok()?.as_array().ok()?;
        let strokes = strokes
            .iter()
            .filter_map(|stroke| {
                let numbers = self.document.dereference(stroke).ok()?.1.as_array().ok()?;
                let numbers: Vec<f64> = numbers.iter().filter_map(|n| n.as_float().ok().map(f64::from)).collect();
                Some(numbers.as_chunks::<2>().0.iter().map(|p| self.space.point_to_page(p[0], p[1])).collect())
            })
            .collect();
        Some(AnnotationShape::Ink { strokes, width: self.border_width() })
    }

    fn boxed_figure(&self, figure: Figure, bounds: Rect) -> Option<AnnotationShape> {
        let width = self.border_width();
        // The outline is drawn inside the rectangle by this much, so thick lines are not cut off.
        let inset = numbers::<4>(self.document, self.dict, b"RD").map_or(width / 2.0, |inset| inset[0]);
        let outline = bounds.expanded(-inset);
        Some(AnnotationShape::Figure {
            figure,
            start: Point { x: outline.x, y: outline.y },
            end: Point { x: outline.right(), y: outline.bottom() },
            width,
        })
    }

    fn line(&self) -> Option<AnnotationShape> {
        let [x1, y1, x2, y2] = numbers(self.document, self.dict, b"L")?;
        let endings = self.dict.get_deref(b"LE", self.document).ok().and_then(|endings| endings.as_array().ok());
        let has_arrow = endings.is_some_and(|endings| {
            endings.iter().any(|ending| ending.as_name().is_ok_and(|name| name.ends_with(b"Arrow")))
        });
        Some(AnnotationShape::Figure {
            figure: if has_arrow { Figure::Arrow } else { Figure::Line },
            start: self.space.point_to_page(x1, y1),
            end: self.space.point_to_page(x2, y2),
            width: self.border_width(),
        })
    }
}
