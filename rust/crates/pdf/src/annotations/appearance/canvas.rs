//! Collects drawing operators and what they refer to.
//!
//! Everything is drawn in page space. The first operator maps that to the file's own
//! coordinates, which keeps text and pictures upright on rotated pages.

use crate::space::{PageSpace, reals};
use lopdf::{Dictionary, Object, Stream, dictionary};
use model::pdf::{Point, Rect, Rgba};
use std::fmt::Write;

/// Control point distance that makes four Bézier curves look like a circle.
const ROUND: f64 = 0.5523;

pub struct Canvas {
    operators: String,
    resources: Dictionary,
}

impl Canvas {
    pub fn new(space: &PageSpace) -> Self {
        let mut canvas = Self { operators: "q\n".into(), resources: Dictionary::new() };
        canvas.transform(space.drawing_matrix());
        canvas
    }

    pub fn op(&mut self, operator: &str) {
        self.operators.push_str(operator);
        self.operators.push('\n');
    }

    pub fn transform(&mut self, matrix: [f64; 6]) {
        self.op(&format!("{} cm", matrix.map(|part| format!("{part:.6}")).join(" ")));
    }

    /// Makes a font, picture or setting known under a name.
    pub fn register(&mut self, kind: &str, name: &str, object: impl Into<Object>) {
        if !self.resources.has(kind.as_bytes()) {
            self.resources.set(kind, Dictionary::new());
        }
        if let Ok(known) = self.resources.get_mut(kind.as_bytes()).and_then(Object::as_dict_mut) {
            known.set(name, object);
        }
    }

    pub fn fill_color(&mut self, [r, g, b]: [f32; 3]) {
        self.op(&format!("{r:.3} {g:.3} {b:.3} rg"));
    }

    /// Fills and letters have this colour from now on, opacity included.
    pub fn fill_with(&mut self, color: Rgba) {
        self.fill_color([color.r, color.g, color.b].map(|part| part as f32));
        self.opacity(color.a);
    }

    pub fn stroke_with(&mut self, color: Rgba) {
        self.op(&format!("{:.3} {:.3} {:.3} RG", color.r, color.g, color.b));
        self.opacity(color.a);
    }

    fn opacity(&mut self, opacity: f64) {
        let name = format!("A{:.0}", opacity.clamp(0.0, 1.0) * 100.0);
        // Everything starts out opaque.
        if name != "A100" || self.resources.has(b"ExtGState") {
            let (fill, stroke) = (crate::space::real(opacity), crate::space::real(opacity));
            self.register("ExtGState", &name, dictionary! { "ca" => fill, "CA" => stroke });
            self.op(&format!("/{name} gs"));
        }
    }

    pub fn stroke_style(&mut self, [r, g, b]: [f32; 3], width: f64) {
        self.op(&format!("{r:.3} {g:.3} {b:.3} RG {width:.2} w 1 J 1 j"));
    }

    pub fn rectangle(&mut self, Rect { x, y, width, height }: Rect, paint: &str) {
        self.op(&format!("{x:.3} {y:.3} {width:.3} {height:.3} re {paint}"));
    }

    pub fn polyline(&mut self, points: &[Point]) {
        let Some((first, rest)) = points.split_first() else { return };
        let _ = write!(self.operators, "{:.2} {:.2} m", first.x, first.y);
        // A tap leaves one point, which a line back to itself turns into a round dot.
        for point in if rest.is_empty() { points } else { rest } {
            let _ = write!(self.operators, " {:.2} {:.2} l", point.x, point.y);
        }
        self.op(" S");
    }

    pub fn ellipse(&mut self, area: Rect) {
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

    /// The finished drawing. `bounds` is all that can be seen of it, in page space.
    pub fn finish(mut self, space: &PageSpace, bounds: Rect) -> Stream {
        self.op("Q");
        let form = dictionary! {
            "Type" => "XObject",
            "Subtype" => "Form",
            "BBox" => reals(space.rect_to_user(bounds)),
            "Resources" => self.resources,
        };
        Stream::new(form, self.operators.into_bytes())
    }
}
