//! Text boxes: putting new ones down and pulling their grips.

use super::{Gesture, Spot};
use crate::pdf::{
    geometry::grips::BoxGrip,
    tools::Tool,
    viewer::{Draft, Viewer},
};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, Point, Rect};

/// How far from the middle of a grip it can be taken, in pixels.
pub const REACH: f64 = 7.0;
/// Shorter drags are clicks, in pixels.
const LEAST_DRAG: f64 = 5.0;
/// The size of a box that was put down with a click.
const NEW: (f64, f64) = (140.0, 28.0);

impl Viewer {
    /// The text box with grips: the one being written, or the one selected last.
    pub fn box_with_grips(self) -> Option<Draft> {
        if self.document.is_locked() || !matches!(self.tool.get(), None | Some(Tool::TextBox)) {
            return None;
        }
        let Some(editing) = self.editing.get() else {
            let draft = Draft::of(&self.selected_annotation()?);
            return matches!(draft.shape, AnnotationShape::TextBox { .. }).then_some(draft);
        };
        let (mut draft, (_, current)) = (editing.draft, self.edited_box()?);
        if let AnnotationShape::TextBox { rect, .. } = &mut draft.shape {
            *rect = current;
        }
        Some(draft)
    }

    pub(super) fn begin_pull(self, spot: Spot) -> Option<Gesture> {
        let draft = untrack(|| self.box_with_grips()).filter(|draft| draft.page == spot.page)?;
        let grip = BoxGrip::at(draft.shape.bounds(), spot.point, self.points(REACH))?;
        Some(Gesture::Pull { grip, draft, start: spot.point })
    }

    pub(super) fn pull_to(self, grip: BoxGrip, before: &Draft, start: Point, to: Point) {
        let Some(page) = untrack(|| self.document.page_size(before.page)) else { return };
        let pulled = grip.pulled(before.shape.bounds(), (to.x - start.x, to.y - start.y), page);
        if self.editing.with_untracked(Option::is_some) {
            return self.editing.update(|editing| {
                if let Some(AnnotationShape::TextBox { rect, .. }) = editing.as_mut().map(|e| &mut e.draft.shape) {
                    *rect = pulled;
                }
            });
        }
        let mut draft = before.clone();
        if let AnnotationShape::TextBox { rect, .. } = &mut draft.shape {
            *rect = pulled;
        }
        self.drafts.set(vec![draft]);
    }

    pub(super) fn place_text_box(self, page: usize, start: Point, from: (f64, f64), to: (f64, f64)) {
        let Some((width, height)) = untrack(|| self.document.page_size(page)) else { return };
        let end = self.layout.with_untracked(|layout| layout.point_on(page, to.0, to.1));
        let is_click = (to.0 - from.0).hypot(to.1 - from.1) < LEAST_DRAG;
        let area = if is_click {
            Rect { x: start.x, y: start.y, width: NEW.0, height: NEW.1 }
        } else {
            Rect::spanning(start, end)
        };
        self.write_text_box(page, area.within(width, height));
    }
}
