//! Dragging without a drawing tool: picking up annotations and selecting words.

use super::{
    Gesture,
    shapes::{handle, is_hit},
};
use crate::pdf::{
    selection::{Selection, Spot, line_of, nearest},
    viewer::Viewer,
};
use leptos::{ev, prelude::*};
use model::pdf::Point;

/// How far from a word a selection may start, in points.
const REACH: f64 = 14.0;

impl Viewer {
    pub(super) fn word_at(self, page: usize, point: Point, reach: f64) -> Option<Spot> {
        self.document.texts.with_untracked(|texts| nearest(texts.get(&page)?, page, point, reach))
    }

    pub(super) fn begin_browsing(self, page: usize, point: Point) -> Option<Gesture> {
        if let Some(annotation) = untrack(|| self.selected_annotation())
            && annotation.page == page
            && handle(&annotation.shape).is_some_and(|handle| handle.contains(point))
        {
            return Some(Gesture::Resize { annotation });
        }
        let hit = self.document.annotations.with_untracked(|all| {
            // The last one was drawn on top.
            all.iter().rev().find(|annotation| annotation.page == page && is_hit(annotation, point)).cloned()
        });
        self.selected.set(hit.as_ref().map(|annotation| annotation.id.clone()));
        match hit {
            Some(annotation) => {
                self.selection.set(None);
                self.color.set(annotation.color);
                let is_movable = annotation.shape.is_movable() && !untrack(|| self.document.is_read_only());
                is_movable.then_some(Gesture::Move { annotation, grab: point })
            }
            None => self.begin_selecting(page, point),
        }
    }

    pub(super) fn begin_selecting(self, page: usize, point: Point) -> Option<Gesture> {
        self.selection.set(None);
        let spot = self.word_at(page, point, REACH)?;
        Some(Gesture::Select { from: Selection { anchor: spot, focus: spot } })
    }

    /// Two clicks take a word, three its line.
    ///
    /// Browsers count clicks for `mousedown` only, which follows every `pointerdown`.
    pub fn mouse_down(self, event: ev::MouseEvent) {
        let Some(Gesture::Select { from }) = self.gesture.get_value() else { return };
        let taken = match (event.detail(), self.tool.get_untracked()) {
            (2, _) => from,
            (3, None) => self.document.texts.with_untracked(|texts| line_of(texts, from.anchor)),
            // With a highlighter in hand, the second click has marked the word already.
            _ => return,
        };
        self.selection.set(Some(taken));
        self.gesture.set_value(Some(Gesture::Select { from: taken }));
    }
}
