//! Putting something new on a page.

use super::shapes::area;
use crate::pdf::{
    tools::Tool,
    viewer::{Draft, Editing, Viewer},
};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, InkColor, NOTE_SIZE, Point, Rect};

pub const INK_WIDTH: f64 = 2.0;
const FIGURE_WIDTH: f64 = 1.8;
const FONT_SIZE: f64 = 13.0;
/// Shorter drags are clicks.
const MIN_DRAG: f64 = 4.0;
/// How wide a text box is that was placed with a click.
const TEXT_BOX_WIDTH: f64 = 180.0;

impl Viewer {
    pub(super) fn begin_stroke(self, page: usize, point: Point) {
        self.ink_pause.cancel();
        if self.ink.with_untracked(|ink| ink.as_ref().is_some_and(|(known, _)| *known != page)) {
            self.finish_ink();
        }
        self.ink.update(|ink| ink.get_or_insert_with(|| (page, Vec::new())).1.push(vec![point]));
    }

    pub(super) fn place_note(self, page: usize, point: Point) {
        let at = Point { x: point.x - NOTE_SIZE / 2.0, y: point.y - NOTE_SIZE / 2.0 };
        let draft = self.draft_of(page, AnnotationShape::Note { at, text: String::new() });
        self.editing.set(Some(Editing { id: None, draft }));
    }

    pub(super) fn draft_of(self, page: usize, shape: AnnotationShape) -> Draft {
        let color = match shape {
            // Yellow letters on white paper cannot be read.
            AnnotationShape::TextBox { .. } if self.color.get_untracked() == InkColor::Yellow => InkColor::Black,
            _ => self.color.get_untracked(),
        };
        Draft { page, color, shape }
    }

    /// What the current tool makes of a drag. Shift keeps the sides equal.
    pub(super) fn shape_between(self, start: Point, end: Point, is_even: bool) -> Option<AnnotationShape> {
        let end = if is_even { even(start, end) } else { end };
        let rect = Rect::spanning(start, end);
        Some(match self.tool.get_untracked()? {
            Tool::Figure(figure) => AnnotationShape::Figure { figure, start, end, width: FIGURE_WIDTH },
            Tool::TextBox => AnnotationShape::TextBox { rect, text: String::new(), font_size: FONT_SIZE },
            Tool::Picture | Tool::Signature => self.picture.get_untracked()?.placed_in(rect),
            _ => return None,
        })
    }

    pub(super) fn finish_drawing(self, page: usize, start: Point, draft: Option<Draft>) {
        let bounds = draft.as_ref().and_then(|draft| area(&draft.shape));
        let is_click = bounds.is_none_or(|bounds| bounds.width.max(bounds.height) < MIN_DRAG);
        match self.tool.get_untracked() {
            Some(Tool::TextBox) => {
                let rect = match bounds {
                    Some(bounds) if !is_click => bounds,
                    _ => {
                        let page_width = self
                            .document
                            .info
                            .with_untracked(|info| info.as_ref()?.pages.get(page).map(|page| page.width));
                        let x = start.x.min(page_width.unwrap_or(f64::MAX) - TEXT_BOX_WIDTH).max(0.0);
                        Rect { x, y: start.y - FONT_SIZE, width: TEXT_BOX_WIDTH, height: 24.0 }
                    }
                };
                let shape = AnnotationShape::TextBox { rect, text: String::new(), font_size: FONT_SIZE };
                self.editing.set(Some(Editing { id: None, draft: self.draft_of(page, shape) }));
            }
            Some(Tool::Picture | Tool::Signature) => {
                let Some(picture) = self.picture.get_untracked() else { return };
                let draft = draft.filter(|_| !is_click);
                self.add(draft.unwrap_or_else(|| self.draft_of(page, picture.placed_at(start))));
                // A picture is placed once, unlike highlights.
                self.put_tool_away();
            }
            Some(Tool::Redact) => {
                let mark = self.mark_draft.get_untracked();
                self.mark_draft.set(None);
                if let Some(mark) = mark.filter(|mark| mark.rect.width.min(mark.rect.height) >= 1.0) {
                    self.marks.update(|marks| marks.push(mark));
                }
            }
            _ => {
                if let Some(draft) = draft.filter(|_| !is_click) {
                    self.add(draft);
                }
            }
        }
    }
}

fn even(start: Point, end: Point) -> Point {
    let (dx, dy) = (end.x - start.x, end.y - start.y);
    let side = dx.abs().max(dy.abs());
    Point { x: start.x + side * dx.signum(), y: start.y + side * dy.signum() }
}
