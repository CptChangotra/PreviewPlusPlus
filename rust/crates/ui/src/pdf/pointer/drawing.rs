//! Lines, figures and areas to redact, while they are being drawn.

use crate::pdf::{
    tools::Tool,
    viewer::{Draft, Editing, Viewer},
};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, Figure, NOTE_SIZE, Point, Rect, RedactionMark};
use std::f64::consts::FRAC_PI_4;

const FIGURE_WIDTH: f64 = 2.5;
/// Anything smaller was not meant, in points.
const LEAST: f64 = 3.0;

impl Viewer {
    pub(super) fn begin_stroke(self, page: usize, point: Point) {
        self.ink.set(Some((page, vec![point])));
    }

    pub(super) fn continue_stroke(self, on: impl Fn(usize) -> Point) {
        self.ink.update(|ink| {
            if let Some((page, points)) = ink {
                points.push(on(*page));
            }
        });
    }

    /// Every line becomes a drawing of its own.
    pub fn finish_ink(self) {
        let Some((page, points)) = self.ink.try_update(Option::take).flatten() else { return };
        if points.len() > 1 {
            let shape = AnnotationShape::Ink { strokes: vec![points], width: self.brush() };
            self.add(Draft::new(page, self.color.get_untracked(), shape));
        }
    }

    /// Width of the pen.
    pub fn brush(self) -> f64 {
        self.app.settings.with_untracked(|settings| settings.brush_size)
    }

    pub(super) fn place_note(self, page: usize, point: Point) {
        let at = Point { x: point.x - NOTE_SIZE / 2.0, y: point.y - NOTE_SIZE / 2.0 };
        let shape = AnnotationShape::Note { at, text: String::new() };
        self.editing.set(Some(Editing::new(Draft::new(page, self.color.get_untracked(), shape), None)));
    }

    /// Shift keeps the sides equal, or lines at angles of 45 degrees.
    pub(super) fn draw_to(self, page: usize, start: Point, to: Point, is_even: bool) {
        match self.tool.get_untracked() {
            Some(Tool::Redact) => {
                let rect = Rect::spanning(start, to);
                self.mark_draft.set(self.on_page(page, rect).map(|rect| RedactionMark { page, rect }));
            }
            Some(Tool::Figure(figure)) => {
                let end = if is_even { evened(figure, start, to) } else { to };
                let shape = AnnotationShape::Figure { figure, start, end, width: FIGURE_WIDTH };
                self.drafts.set(vec![Draft::new(page, self.color.get_untracked(), shape)]);
            }
            _ => {}
        }
    }

    /// The part of an area that is on the page.
    fn on_page(self, page: usize, rect: Rect) -> Option<Rect> {
        let (width, height) = untrack(|| self.document.page_size(page))?;
        let clamp = |x: f64, y: f64| Point { x: x.clamp(0.0, width), y: y.clamp(0.0, height) };
        Some(Rect::spanning(clamp(rect.x, rect.y), clamp(rect.right(), rect.bottom())))
    }

    pub(super) fn finish_drawing(self, page: usize) {
        if let Some(mark) = self.mark_draft.try_update(Option::take).flatten()
            && mark.rect.width.min(mark.rect.height) >= LEAST
        {
            self.marks.update(|marks| marks.push(mark));
        }
        let draft = self.drafts.try_update(std::mem::take).unwrap_or_default().pop();
        let Some(draft) = draft else { return };
        let AnnotationShape::Figure { figure, start, end, .. } = draft.shape else { return };
        let (width, height) = ((end.x - start.x).abs(), (end.y - start.y).abs());
        let is_line = matches!(figure, Figure::Line | Figure::Arrow);
        let is_meant = if is_line { width.hypot(height) >= LEAST } else { width.min(height) >= LEAST };
        let size = untrack(|| self.document.page_size(page)).unwrap_or_default();
        let is_on_page = (0.0..=size.0).contains(&end.x) && (0.0..=size.1).contains(&end.y);
        if is_meant && is_on_page {
            self.add(draft);
        }
    }
}

fn evened(figure: Figure, start: Point, to: Point) -> Point {
    let (dx, dy) = (to.x - start.x, to.y - start.y);
    let (x, y) = match figure {
        Figure::Rectangle | Figure::Ellipse => {
            let side = dx.abs().min(dy.abs());
            (side.copysign(dx), side.copysign(dy))
        }
        Figure::Line | Figure::Arrow => {
            let angle = (dy.atan2(dx) / FRAC_PI_4).round() * FRAC_PI_4;
            let length = dx.hypot(dy);
            (angle.cos() * length, angle.sin() * length)
        }
    };
    Point { x: start.x + x, y: start.y + y }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shift_evens_figures_out() {
        let start = Point { x: 100.0, y: 100.0 };
        let square = evened(Figure::Rectangle, start, Point { x: 60.0, y: 190.0 });
        assert_eq!((square.x, square.y), (60.0, 140.0));

        let line = evened(Figure::Line, start, Point { x: 200.0, y: 108.0 });
        assert!((line.y - 100.0).abs() < 1e-9 && line.x > 200.0);
    }
}
