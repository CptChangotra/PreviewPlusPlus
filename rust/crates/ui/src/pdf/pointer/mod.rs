//! What dragging and clicking on the pages does (Swift: InteractivePDFView+AnnotationInput.swift).
//!
//! This file follows the pointer; what each kind of drag means is in the files next to it.

mod boxes;
mod drawing;
mod erasing;
mod hovering;
mod moving;
mod pictures;
mod selecting;

pub use hovering::Hover;
pub use pictures::{PictureHandle, STEM};

use super::{
    geometry::{grips::BoxGrip, selection::Selection},
    tools::Tool,
    viewer::{Draft, Viewer},
};
use crate::browser::closest;
use erasing::Erased;
use leptos::{ev, prelude::*};
use model::pdf::{Annotation, AnnotationShape, Placement, Point};
use moving::Move;

/// What the pointer is in the middle of.
#[derive(Clone)]
pub enum Gesture {
    /// `from` is what the first click took: nothing more than a word, or a line. `click` is the
    /// annotation that a click without a drag selects.
    Select {
        from: Option<Selection>,
        click: Option<String>,
    },
    /// A figure, or an area to redact.
    Draw {
        page: usize,
        start: Point,
    },
    /// A new text box.
    Place {
        page: usize,
        start: Point,
        position: (f64, f64),
    },
    Ink,
    Erase(Erased),
    Move(Box<Move>),
    /// A grip of a text box. `draft` is the box as it was.
    Pull {
        grip: BoxGrip,
        draft: Draft,
        start: Point,
    },
    /// The end of a figure.
    Reshape {
        annotation: Annotation,
    },
    /// A handle of a picture. `before` is its place when the drag began.
    Handle {
        handle: PictureHandle,
        annotation: Annotation,
        before: Placement,
    },
    /// The edge of the visible part of a picture, or the picture behind it.
    Crop {
        handle: Option<PictureHandle>,
        before: Placement,
        start: Point,
    },
}

/// Where the pointer is, in all the ways that matter.
#[derive(Clone, Copy)]
struct Spot {
    page: usize,
    /// On the page, in points.
    point: Point,
    /// In the scrolling area, in pixels.
    position: (f64, f64),
}

impl Viewer {
    pub fn pointer_down(self, event: ev::PointerEvent) {
        let is_control = closest(event.target(), "a, button, textarea, input, .floating").is_some();
        if event.button() != 0 || is_control {
            return;
        }
        let Some(container) = self.container.get_untracked() else { return };
        let gesture = self.begin(&event);
        if gesture.is_some() {
            let _ = container.set_pointer_capture(event.pointer_id());
        }
        self.gesture.set_value(gesture);
    }

    /// The first who feels responsible gets the click.
    fn begin(self, event: &ev::PointerEvent) -> Option<Gesture> {
        let position = self.position(event);
        let hit = self.layout.with_untracked(|layout| layout.hit(position.0, position.1));
        let nearest = hit.or_else(|| self.layout.with_untracked(|layout| layout.nearest(position.0, position.1)));
        let spot = nearest.map(|(page, point)| Spot { page, point, position })?;
        if self.tool.get_untracked() == Some(Tool::Eraser) {
            return hit.map(|(page, point)| Gesture::Erase(self.begin_erasing(page, point, event.alt_key())));
        }
        if let Some(gesture) = self.begin_pull(spot) {
            return Some(gesture);
        }
        if self.editing.with_untracked(Option::is_some) {
            // The click that ends writing does nothing else.
            self.finish_editing(false);
            return None;
        }
        if let Some(answer) = self.begin_picture(spot) {
            return answer;
        }
        self.begin_annotating(spot, hit.is_some(), event.shift_key())
    }

    fn begin_annotating(self, spot: Spot, is_on_page: bool, is_adding: bool) -> Option<Gesture> {
        let Spot { page, point, position } = spot;
        let hit = if is_on_page { self.annotation_at(page, point) } else { None };
        if self.only_lets_go(hit.as_ref(), is_on_page) {
            return None;
        }
        let tool = self.tool.get_untracked();
        let is_box = matches!(&hit, Some(hit) if matches!(hit.shape, AnnotationShape::TextBox { .. }));
        match (tool, hit) {
            (None | Some(Tool::TextBox), Some(hit)) if is_box && is_adding => {
                self.toggle_selected(&hit.id);
                None
            }
            (None | Some(Tool::TextBox | Tool::Note), Some(hit)) if self.can_move(&hit) => {
                Some(self.pick_up(hit, spot))
            }
            (None, hit) => self.begin_selecting(page, point, hit.map(|hit| hit.id)),
            (Some(Tool::Markup(_)), _) => self.begin_selecting(page, point, None),
            _ if !is_on_page => None,
            (Some(Tool::TextBox), _) => Some(Gesture::Place { page, start: point, position }),
            (Some(Tool::Note), _) => {
                self.place_note(page, point);
                None
            }
            (Some(Tool::Ink), _) => {
                self.begin_stroke(page, point);
                Some(Gesture::Ink)
            }
            (Some(Tool::Picture | Tool::Signature), _) => {
                self.place_picture(page, point);
                None
            }
            (Some(_), _) => Some(Gesture::Draw { page, start: point }),
        }
    }

    pub fn pointer_move(self, event: ev::PointerEvent) {
        let position = self.position(&event);
        let Some(mut gesture) = self.gesture.try_update_value(Option::take).flatten() else {
            return self.hover(&event, position);
        };
        self.follow_pointer(&event, position, &gesture);
        let on = |page: usize| self.layout.with_untracked(|layout| layout.point_on(page, position.0, position.1));
        match &mut gesture {
            Gesture::Select { from, .. } => self.select_to(from.as_ref(), position),
            Gesture::Draw { page, start } => self.draw_to(*page, *start, on(*page), event.shift_key()),
            Gesture::Place { .. } => {}
            Gesture::Ink => self.continue_stroke(on),
            Gesture::Erase(erased) => self.erase_to(erased, on(erased.page), event.alt_key()),
            Gesture::Move(motion) => self.move_to(motion, position, event.alt_key()),
            Gesture::Pull { grip, draft, start } => self.pull_to(*grip, draft, *start, on(draft.page)),
            Gesture::Reshape { annotation } => {
                let mut draft = Draft::of(annotation);
                if let AnnotationShape::Figure { end, .. } = &mut draft.shape {
                    *end = on(annotation.page);
                }
                self.drafts.set(vec![draft]);
            }
            Gesture::Handle { handle, annotation, before } => {
                let place = handle.dragged(*before, on(annotation.page), event.shift_key(), event.alt_key());
                self.show_picture(annotation, annotation.page, place);
            }
            Gesture::Crop { handle, before, start } => self.crop_to(*handle, *before, *start, on),
        }
        self.gesture.set_value(Some(gesture));
    }

    pub fn pointer_up(self, event: ev::PointerEvent) {
        let Some(gesture) = self.gesture.try_update_value(Option::take).flatten() else { return };
        let position = self.position(&event);
        self.guides.set(None);
        match gesture {
            Gesture::Select { click, .. } => match (self.tool.get_untracked(), click) {
                (Some(Tool::Markup(style)), _) => self.mark_selection(style, self.color.get_untracked()),
                (None, Some(id)) if self.selection.with_untracked(Option::is_none) => self.select_only(id),
                _ => {}
            },
            Gesture::Draw { page, .. } => self.finish_drawing(page),
            Gesture::Place { page, start, position: from } => self.place_text_box(page, start, from, position),
            Gesture::Ink => self.finish_ink(),
            Gesture::Erase(erased) => self.finish_erasing(erased),
            Gesture::Move(_) | Gesture::Pull { .. } | Gesture::Reshape { .. } | Gesture::Handle { .. } => {
                self.keep_drafts();
            }
            Gesture::Crop { .. } => {}
        }
        self.motion.set(None);
    }

    /// The system has taken the pointer away, or Escape was pressed. Everything is as it was before.
    pub fn cancel_gesture(self) -> bool {
        let was_busy = self.gesture.try_update_value(Option::take).flatten().is_some();
        self.drafts.update(Vec::clear);
        self.mark_draft.set(None);
        self.ink.set(None);
        self.guides.set(None);
        self.motion.set(None);
        was_busy
    }

    pub fn double_click(self, event: ev::MouseEvent) {
        let (x, y) = self.position(&event);
        let Some((page, point)) = self.layout.with_untracked(|layout| layout.hit(x, y)) else { return };
        let Some(hit) = self.annotation_at(page, point) else { return };
        if self.document.is_locked() || self.editing.with_untracked(Option::is_some) {
            return;
        }
        match (&hit.shape, self.tool.get_untracked()) {
            (AnnotationShape::Picture { .. }, _) => self.begin_crop(hit),
            (AnnotationShape::TextBox { .. }, None | Some(Tool::TextBox))
            | (AnnotationShape::Note { .. }, None | Some(Tool::Note)) => self.edit(&hit, Some(point)),
            _ => {}
        }
    }

    /// The topmost annotation at a point.
    pub fn annotation_at(self, page: usize, point: Point) -> Option<Annotation> {
        self.document.annotations.with_untracked(|all| {
            // The last one was drawn on top.
            let mut there = all.iter().rev().filter(|annotation| annotation.page == page);
            there.find(|annotation| super::geometry::hits::is_hit(annotation, point)).cloned()
        })
    }

    /// The pointer in the coordinates of the scrolling area.
    pub fn position(self, event: &web_sys::MouseEvent) -> (f64, f64) {
        let Some(container) = self.container.get_untracked() else { return (0.0, 0.0) };
        let bounds = container.get_bounding_client_rect();
        (
            f64::from(event.client_x()) - bounds.left() + f64::from(container.scroll_left()),
            f64::from(event.client_y()) - bounds.top() + f64::from(container.scroll_top()),
        )
    }

    /// Points for a number of pixels on the screen.
    pub(super) fn points(self, pixels: f64) -> f64 {
        pixels / self.layout.with_untracked(|layout| layout.scale).max(0.01)
    }
}
