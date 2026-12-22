//! Draws annotations, so they look the same in every program.
//!
//! Everything is drawn in page space. The first operator maps that to the file's own
//! coordinates, which keeps text and pictures upright on rotated pages.

use super::typeset;
use crate::space::{PageSpace, reals};
use lopdf::{Dictionary, ObjectId, Stream, dictionary};
use model::pdf::{
    AnnotationShape, Figure, InkColor, MarkupStyle, NOTE_SIZE, Point, Rect, TEXT_BOX_LEADING, TEXT_BOX_PADDING,
};
use std::fmt::Write;

/// Control point distance that makes four Bézier curves look like a circle.
const ROUND: f64 = 0.5523;
/// Distance from the top of a line to its baseline, in font sizes.
const ASCENT: f64 = 0.93;

pub fn draw(
    space: &PageSpace,
    bounds: Rect,
    color: InkColor,
    shape: &AnnotationShape,
    picture: Option<ObjectId>,
) -> Stream {
    let mut canvas = Canvas::new(space.drawing_matrix());
    let mut resources = Dictionary::new();
    match shape {
        AnnotationShape::Markup { style, lines, .. } => {
            if *style == MarkupStyle::Highlight {
                // Multiplying keeps black text black under the colour.
                resources.set("ExtGState", dictionary! { "Mul" => dictionary! { "BM" => "Multiply" } });
                canvas.op("/Mul gs");
            }
            markup(&mut canvas, *style, lines, color);
        }
        AnnotationShape::Note { at, .. } => note(&mut canvas, *at, color),
        AnnotationShape::TextBox { rect, text, font_size } => {
            let helvetica = dictionary! {
                "Type" => "Font", "Subtype" => "Type1", "BaseFont" => "Helvetica", "Encoding" => "WinAnsiEncoding",
            };
            resources.set("Font", dictionary! { "Helv" => helvetica });
            text_box(&mut canvas, *rect, text, *font_size, color);
        }
        AnnotationShape::Ink { strokes, width } => {
            canvas.stroke_style(color, *width);
            for stroke in strokes {
                canvas.polyline(stroke);
            }
        }
        AnnotationShape::Figure { figure, start, end, width } => {
            canvas.stroke_style(color, *width);
            match figure {
                Figure::Rectangle => canvas.rectangle(Rect::spanning(*start, *end), "S"),
                Figure::Ellipse => canvas.ellipse(Rect::spanning(*start, *end)),
                Figure::Line => canvas.polyline(&[*start, *end]),
                Figure::Arrow => arrow(&mut canvas, *start, *end, *width),
            }
        }
        AnnotationShape::Picture { rect, .. } => {
            if let Some(picture) = picture {
                resources.set("XObject", dictionary! { "Pic" => picture });
                let Rect { x, y, width, height } = *rect;
                canvas.op(&format!("{width:.3} 0 0 {:.3} {x:.3} {:.3} cm /Pic Do", -height, y + height));
            }
        }
        AnnotationShape::Other { .. } => {}
    }
    let form = dictionary! {
        "Type" => "XObject",
        "Subtype" => "Form",
        "BBox" => reals(space.rect_to_user(bounds)),
        "Resources" => resources,
    };
    Stream::new(form, canvas.finish())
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

fn text_box(canvas: &mut Canvas, rect: Rect, text: &str, font_size: f64, color: InkColor) {
    canvas.fill_color(color.rgb());
    canvas.op(&format!("BT /Helv {font_size:.2} Tf"));
    let x = rect.x + TEXT_BOX_PADDING;
    let mut baseline = rect.y + TEXT_BOX_PADDING + font_size * ASCENT;
    for line in typeset::wrap(text, rect.width - 2.0 * TEXT_BOX_PADDING, font_size) {
        // Page space runs downwards, so letters are flipped back upright.
        canvas.op(&format!("1 0 0 -1 {x:.3} {baseline:.3} Tm <{}> Tj", typeset::hex(&line)));
        baseline += font_size * TEXT_BOX_LEADING;
    }
    canvas.op("ET");
}

fn arrow(canvas: &mut Canvas, start: Point, end: Point, width: f64) {
    canvas.polyline(&[start, end]);
    let angle = (end.y - start.y).atan2(end.x - start.x);
    let length = (width * 4.0).clamp(8.0, 14.0);
    let barb = |turn: f64| Point { x: end.x - length * (angle + turn).cos(), y: end.y - length * (angle + turn).sin() };
    canvas.polyline(&[barb(0.5), end, barb(-0.5)]);
}

/// Collects drawing operators.
struct Canvas(String);

impl Canvas {
    fn new(matrix: [f64; 6]) -> Self {
        let mut canvas = Self("q\n".into());
        canvas.op(&format!("{} cm", matrix.map(|part| format!("{part:.6}")).join(" ")));
        canvas
    }

    fn op(&mut self, operator: &str) {
        self.0.push_str(operator);
        self.0.push('\n');
    }

    fn fill_color(&mut self, [r, g, b]: [f32; 3]) {
        self.op(&format!("{r:.3} {g:.3} {b:.3} rg"));
    }

    fn stroke_style(&mut self, color: InkColor, width: f64) {
        let [r, g, b] = color.rgb();
        self.op(&format!("{r:.3} {g:.3} {b:.3} RG {width:.2} w 1 J 1 j"));
    }

    fn rectangle(&mut self, Rect { x, y, width, height }: Rect, paint: &str) {
        self.op(&format!("{x:.3} {y:.3} {width:.3} {height:.3} re {paint}"));
    }

    fn polyline(&mut self, points: &[Point]) {
        let Some((first, rest)) = points.split_first() else { return };
        let _ = write!(self.0, "{:.2} {:.2} m", first.x, first.y);
        // A tap leaves one point, which a line back to itself turns into a round dot.
        for point in if rest.is_empty() { points } else { rest } {
            let _ = write!(self.0, " {:.2} {:.2} l", point.x, point.y);
        }
        self.op(" S");
    }

    fn ellipse(&mut self, area: Rect) {
        let (rx, ry) = (area.width / 2.0, area.height / 2.0);
        let (cx, cy) = (area.x + rx, area.y + ry);
        let at = |x: f64, y: f64| format!("{:.3} {:.3}", cx + rx * x, cy + ry * y);
        let quarter = |a: String, b: String, c: String| format!(" {a} {b} {c} c");
        let path = [
            format!("{} m", at(1.0, 0.0)),
            quarter(at(1.0, ROUND), at(ROUND, 1.0), at(0.0, 1.0)),
            quarter(at(-ROUND, 1.0), at(-1.0, ROUND), at(-1.0, 0.0)),
            quarter(at(-1.0, -ROUND), at(-ROUND, -1.0), at(0.0, -1.0)),
            quarter(at(ROUND, -1.0), at(1.0, -ROUND), at(1.0, 0.0)),
            " h S".to_owned(),
        ];
        self.op(&path.concat());
    }

    fn finish(mut self) -> Vec<u8> {
        self.op("Q");
        self.0.into_bytes()
    }
}
