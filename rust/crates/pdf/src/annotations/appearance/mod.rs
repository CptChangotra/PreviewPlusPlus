//! Draws annotations, so they look the same in every program.

mod canvas;
mod font;
mod text_box;

pub use text_box::height as text_height;

use crate::space::PageSpace;
use canvas::Canvas;
use lopdf::{Document, ObjectId, Stream, dictionary};
use model::pdf::{AnnotationShape, Figure, InkColor, MarkupStyle, NOTE_SIZE, Placement, Point, Rect};

/// `picture` is the image of an [`AnnotationShape::Picture`], which is in the document already.
pub fn draw(
    document: &mut Document,
    space: &PageSpace,
    bounds: Rect,
    color: InkColor,
    shape: &AnnotationShape,
    picture: Option<ObjectId>,
) -> Stream {
    let mut canvas = Canvas::new(space);
    match shape {
        AnnotationShape::Markup { style, lines, .. } => {
            if *style == MarkupStyle::Highlight {
                // Multiplying keeps black text black under the colour.
                canvas.register("ExtGState", "Mul", dictionary! { "BM" => "Multiply" });
                canvas.op("/Mul gs");
            }
            markup(&mut canvas, *style, lines, color);
        }
        AnnotationShape::Note { at, .. } => note(&mut canvas, *at, color),
        AnnotationShape::TextBox { rect, text, style } => text_box::draw(document, &mut canvas, *rect, text, style),
        AnnotationShape::Ink { strokes, width } => {
            canvas.stroke_style(color.rgb(), *width);
            for stroke in strokes {
                canvas.polyline(stroke);
            }
        }
        AnnotationShape::Figure { figure, start, end, width } => {
            canvas.stroke_style(color.rgb(), *width);
            match figure {
                Figure::Rectangle => canvas.rectangle(Rect::spanning(*start, *end), "S"),
                Figure::Ellipse => canvas.ellipse(Rect::spanning(*start, *end)),
                Figure::Line => canvas.polyline(&[*start, *end]),
                Figure::Arrow => arrow(&mut canvas, *start, *end, *width),
            }
        }
        AnnotationShape::Picture { place, .. } => {
            if let Some(picture) = picture {
                canvas.register("XObject", "Pic", picture);
                image(&mut canvas, *place);
            }
        }
        AnnotationShape::Other { .. } => {}
    }
    canvas.finish(space, bounds)
}

fn markup(canvas: &mut Canvas, style: MarkupStyle, lines: &[Rect], color: InkColor) {
    // The palette is made for thin strokes. A softer tint suits a large area.
    let tint = color.rgb().map(|part| if style == MarkupStyle::Highlight { 0.45 + 0.55 * part } else { part });
    canvas.fill_color(tint);
    for line in lines {
        let thickness = (line.height * 0.07).max(0.8);
        let area = match style {
            MarkupStyle::Highlight => *line,
            MarkupStyle::Underline => Rect { y: line.bottom() - thickness, height: thickness, ..*line },
            MarkupStyle::Strikethrough => Rect { y: line.y + line.height * 0.52, height: thickness, ..*line },
        };
        canvas.rectangle(area, "f");
    }
}

fn note(canvas: &mut Canvas, at: Point, color: InkColor) {
    let paper = Rect { x: at.x + 1.0, y: at.y + 1.0, width: NOTE_SIZE - 2.0, height: NOTE_SIZE - 2.0 };
    canvas.fill_color(color.rgb());
    canvas.rectangle(paper, "f");
    let ink = if color == InkColor::Black { [1.0; 3] } else { [0.15, 0.15, 0.18] };
    canvas.fill_color(ink);
    for (line, width) in [(5.0, 10.0), (9.0, 10.0), (13.0, 6.0)] {
        canvas.rectangle(Rect { x: at.x + 5.0, y: at.y + line, width, height: 1.4 }, "f");
    }
}

fn arrow(canvas: &mut Canvas, start: Point, end: Point, width: f64) {
    canvas.polyline(&[start, end]);
    let angle = (end.y - start.y).atan2(end.x - start.x);
    let length = (width * 4.0).clamp(8.0, 14.0);
    let barb = |turn: f64| Point { x: end.x - length * (angle + turn).cos(), y: end.y - length * (angle + turn).sin() };
    canvas.polyline(&[barb(0.5), end, barb(-0.5)]);
}

/// The whole picture, cut off at the edges of its visible part.
fn image(canvas: &mut Canvas, place: Placement) {
    let (middle, Rect { width, height, .. }) = (place.rect.center(), place.rect);
    let (sin, cos) = place.turn.to_radians().sin_cos();
    canvas.transform([cos, sin, -sin, cos, middle.x, middle.y]);
    let visible = Rect { x: -width / 2.0, y: -height / 2.0, width, height };
    if place.is_cropped() {
        canvas.rectangle(visible, "W n");
    }
    let (whole_width, whole_height) = (width / place.crop.width, height / place.crop.height);
    let (left, top) = (visible.x - place.crop.x * whole_width, visible.y - place.crop.y * whole_height);
    // Pictures stand on their lower edge, and page space runs downwards.
    canvas.transform([whole_width, 0.0, 0.0, -whole_height, left, top + whole_height]);
    canvas.op("/Pic Do");
}
