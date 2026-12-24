//! What the pointer looks like, and what follows it (Swift: InteractivePDFView+PointerPreview.swift).

use super::{Gesture, boxes::REACH};
use crate::pdf::{geometry::grips::BoxGrip, tools::Tool, viewer::Viewer};
use leptos::prelude::*;
use model::{
    pdf::{AnnotationShape, Point},
    settings::EraserMode,
};

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Hover {
    /// Where something follows the pointer, in the scrolling area.
    pub pointer: Option<(f64, f64)>,
    pub cursor: Option<&'static str>,
    /// The drawing that a click would remove.
    pub doomed: Option<String>,
    /// What the eraser does while Alt is held or not.
    pub is_partial: bool,
}

impl Viewer {
    pub(super) fn hover(self, event: &web_sys::MouseEvent, position: (f64, f64)) {
        let hit = self.layout.with_untracked(|layout| layout.hit(position.0, position.1));
        let is_eraser = self.tool.get_untracked() == Some(Tool::Eraser);
        let mode = self.eraser_mode(event.alt_key());
        let doomed = hit.filter(|_| is_eraser && mode == EraserMode::Stroke);
        self.show_hover(Hover {
            pointer: self.follower_at(position),
            cursor: hit.and_then(|(page, point)| self.cursor_at(page, point)),
            doomed: doomed.and_then(|(page, point)| self.drawing_at(page, point)),
            is_partial: mode == EraserMode::Partial,
        });
    }

    /// While something is being dragged, only what follows the pointer matters.
    pub(super) fn follow_pointer(self, event: &web_sys::MouseEvent, position: (f64, f64), gesture: &Gesture) {
        let cursor = match gesture {
            Gesture::Move(_) if self.motion.with_untracked(Option::is_some) => Some("grabbing"),
            _ => self.hover.with_untracked(|hover| hover.cursor),
        };
        self.show_hover(Hover {
            pointer: self.follower_at(position),
            cursor,
            doomed: None,
            is_partial: self.eraser_mode(event.alt_key()) == EraserMode::Partial,
        });
    }

    fn show_hover(self, hover: Hover) {
        if self.hover.with_untracked(|known| *known != hover) {
            self.hover.set(hover);
        }
    }

    pub fn pointer_leave(self) {
        if self.gesture.with_value(Option::is_none) {
            self.show_hover(Hover::default());
        }
    }

    /// Selecting and redacting have nothing that follows the pointer.
    fn follower_at(self, position: (f64, f64)) -> Option<(f64, f64)> {
        self.tool.get_untracked().filter(|tool| *tool != Tool::Redact).map(|_| position)
    }

    fn cursor_at(self, page: usize, point: Point) -> Option<&'static str> {
        const HAND: Option<&str> = Some("grab");
        let tool = self.tool.get_untracked();
        if matches!(tool, Some(Tool::Eraser | Tool::Redact)) {
            return Some("crosshair");
        }
        if self.cropping.with_untracked(Option::is_some) {
            return HAND;
        }
        if let Some((_, handle)) = self.picture_handle_at(page, point) {
            return if handle == super::PictureHandle::Turn { Some("crosshair") } else { HAND };
        }
        let hit = self.annotation_at(page, point);
        if hit.as_ref().is_some_and(|hit| matches!(hit.shape, AnnotationShape::Picture { .. })) {
            return HAND;
        }
        if matches!(tool, None | Some(Tool::TextBox | Tool::Note)) {
            let grips = untrack(|| self.box_with_grips()).filter(|draft| draft.page == page);
            let grip = grips.and_then(|draft| BoxGrip::at(draft.shape.bounds(), point, self.points(REACH)));
            if let Some(grip) = grip {
                return Some(grip.cursor());
            }
            if hit.is_some_and(|hit| self.can_move(&hit)) {
                return HAND;
            }
        }
        let is_for_words = matches!(tool, None | Some(Tool::Markup(_)));
        (is_for_words && self.word_at(page, point, 1.0).is_some()).then_some("text")
    }
}
