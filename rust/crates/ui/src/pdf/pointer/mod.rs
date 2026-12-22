//! What dragging and clicking on the pages does.
//!
//! This file follows the pointer; what each kind of drag means is in the files next to it.

mod drawing;
mod erasing;
mod selecting;
mod shapes;

pub use drawing::INK_WIDTH;
pub use shapes::handle;

use super::{
    selection::Selection,
    tools::Tool,
    viewer::{Draft, Viewer},
};
use crate::browser::closest;
use leptos::{ev, prelude::*};
use model::pdf::{Annotation, PdfEdit, Point, Rect, RedactionMark};
use shapes::resized;
use std::collections::BTreeMap;

/// What the pointer is in the middle of.
#[derive(Clone)]
pub enum Gesture {
    /// `from` is what the first click took: nothing more than a word, or a line.
    Select {
        from: Selection,
    },
    Draw {
        page: usize,
        start: Point,
    },
    Ink,
    Erase {
        page: usize,
        last: Point,
        drawings: BTreeMap<String, Vec<Vec<Point>>>,
    },
    Move {
        annotation: Annotation,
        grab: Point,
    },
    Resize {
        annotation: Annotation,
    },
}

impl Viewer {
    pub fn pointer_down(self, event: ev::PointerEvent) {
        let is_control = closest(event.target(), "a, button, textarea, input, .floating").is_some();
        if event.button() != 0 || is_control {
            return;
        }
        let Some(container) = self.container.get_untracked() else { return };
        let (x, y) = self.position(&event);
        let Some((page, point)) = self.layout.with_untracked(|layout| layout.hit(x, y)) else {
            self.selection.set(None);
            return self.selected.set(None);
        };
        let gesture = match self.tool.get_untracked() {
            None => self.begin_browsing(page, point),
            Some(Tool::Markup(_)) => self.begin_selecting(page, point),
            Some(Tool::Note) => {
                self.place_note(page, point);
                event.prevent_default();
                None
            }
            Some(Tool::Ink) => {
                self.begin_stroke(page, point);
                Some(Gesture::Ink)
            }
            Some(Tool::Eraser) => {
                self.finish_ink();
                Some(Gesture::Erase { page, last: point, drawings: BTreeMap::new() })
            }
            Some(Tool::Picture | Tool::Signature) if self.picture.with_untracked(Option::is_none) => None,
            Some(_) => Some(Gesture::Draw { page, start: point }),
        };
        if gesture.is_some() {
            let _ = container.set_pointer_capture(event.pointer_id());
        }
        self.gesture.set_value(gesture);
    }

    pub fn pointer_move(self, event: ev::PointerEvent) {
        let Some(mut gesture) = self.gesture.try_update_value(Option::take).flatten() else { return };
        let (x, y) = self.position(&event);
        let on = |page: usize| self.layout.with_untracked(|layout| layout.point_on(page, x, y));
        match &mut gesture {
            Gesture::Select { from } => {
                let hit = self.layout.with_untracked(|layout| layout.nearest(x, y));
                if let Some(focus) = hit.and_then(|(page, point)| self.word_at(page, point, f64::MAX)) {
                    self.selection.set(Some(from.extended_to(focus)));
                }
            }
            Gesture::Draw { page, start } => {
                let end = on(*page);
                if self.tool.get_untracked() == Some(Tool::Redact) {
                    self.mark_draft.set(Some(RedactionMark { page: *page, rect: Rect::spanning(*start, end) }));
                } else {
                    let shape = self.shape_between(*start, end, event.shift_key());
                    self.draft.set(shape.map(|shape| self.draft_of(*page, shape)));
                }
            }
            Gesture::Ink => self.ink.update(|ink| {
                if let Some((page, strokes)) = ink {
                    let point = on(*page);
                    let stroke = strokes.last_mut();
                    // Points closer than this add bytes to the file and nothing to the line.
                    let is_apart = |last: &Point| (last.x - point.x).hypot(last.y - point.y) > 0.7;
                    if let Some(stroke) = stroke.filter(|stroke| stroke.last().is_none_or(is_apart)) {
                        stroke.push(point);
                    }
                }
            }),
            Gesture::Erase { page, last, drawings } => {
                let to = on(*page);
                self.rub(*page, *last, to, drawings);
                *last = to;
            }
            Gesture::Move { annotation, grab } => {
                let to = on(annotation.page);
                let shape = annotation.shape.moved(to.x - grab.x, to.y - grab.y);
                self.draft.set(Some(Draft { page: annotation.page, color: annotation.color, shape }));
            }
            Gesture::Resize { annotation } => {
                if let Some(shape) = resized(&annotation.shape, on(annotation.page)) {
                    self.draft.set(Some(Draft { page: annotation.page, color: annotation.color, shape }));
                }
            }
        }
        self.gesture.set_value(Some(gesture));
    }

    pub fn pointer_up(self) {
        let Some(gesture) = self.gesture.try_update_value(Option::take).flatten() else { return };
        let draft = self.draft.try_update_untracked(Option::take).flatten();
        self.draft.notify();
        match gesture {
            Gesture::Select { .. } => {
                if let Some(Tool::Markup(style)) = self.tool.get_untracked() {
                    self.mark_selection(style, self.color.get_untracked());
                }
            }
            Gesture::Draw { page, start } => self.finish_drawing(page, start, draft),
            Gesture::Ink => self.ink_pause.run(move || self.finish_ink()),
            Gesture::Erase { drawings, .. } => self.finish_erasing(drawings),
            Gesture::Move { annotation, .. } | Gesture::Resize { annotation } => {
                if let Some(draft) = draft.filter(|draft| draft.shape != annotation.shape) {
                    let edit = PdfEdit::UpdateAnnotation { id: annotation.id, color: draft.color, shape: draft.shape };
                    self.document.edit(edit);
                }
            }
        }
    }

    pub fn double_click(self) {
        if self.tool.get_untracked().is_none() && self.selected.with_untracked(Option::is_some) {
            self.edit_selected();
        }
    }

    /// The pointer in the coordinates of the scrolling area.
    fn position(self, event: &ev::PointerEvent) -> (f64, f64) {
        let Some(container) = self.container.get_untracked() else { return (0.0, 0.0) };
        let bounds = container.get_bounding_client_rect();
        (
            f64::from(event.client_x()) - bounds.left() + f64::from(container.scroll_left()),
            f64::from(event.client_y()) - bounds.top() + f64::from(container.scroll_top()),
        )
    }
}
