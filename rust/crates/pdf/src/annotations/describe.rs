//! The entries that let any program understand and edit an annotation, not just show it.

use super::{picture, text_style};
use crate::space::{PageSpace, real, reals};
use lopdf::{Dictionary, Object, dictionary};
use model::pdf::{AnnotationShape, Figure, MarkupStyle, Point, Rect};

pub fn describe(dict: &mut Dictionary, space: &PageSpace, shape: &AnnotationShape) {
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
        AnnotationShape::TextBox { style, .. } => {
            dict.set("Subtype", "FreeText");
            text_style::write(dict, style);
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
        AnnotationShape::Picture { place, .. } => {
            dict.set("Subtype", "Stamp");
            picture::set_placement(dict, space, *place, false);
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
