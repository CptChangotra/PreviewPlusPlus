//! Selecting words, with or without a pen for marking them.

use super::Gesture;
use crate::pdf::{
    geometry::selection::{Selection, Spot, line_of, nearest},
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

    pub(super) fn begin_selecting(self, page: usize, point: Point, click: Option<String>) -> Option<Gesture> {
        self.selection.set(None);
        let from = self.word_at(page, point, REACH).map(|spot| Selection { anchor: spot, focus: spot });
        (from.is_some() || click.is_some()).then_some(Gesture::Select { from, click })
    }

    pub(super) fn select_to(self, from: Option<&Selection>, (x, y): (f64, f64)) {
        let Some((page, point)) = self.layout.with_untracked(|layout| layout.nearest(x, y)) else { return };
        if let (Some(from), Some(focus)) = (from, self.word_at(page, point, f64::INFINITY)) {
            let selection = Some(from.extended_to(focus));
            if self.selection.get_untracked() != selection {
                self.selection.set(selection);
            }
        }
    }

    /// Two clicks take a word, three its line.
    ///
    /// Browsers count clicks for `mousedown` only, which follows every `pointerdown`.
    pub fn mouse_down(self, event: ev::MouseEvent) {
        let Some(Gesture::Select { from: Some(from), click }) = self.gesture.get_value() else { return };
        let taken = match (event.detail(), self.tool.get_untracked()) {
            (2, _) => from,
            (3, None) => self.document.texts.with_untracked(|texts| line_of(texts, from.anchor)),
            // With a highlighter in hand, the second click has marked the word already.
            _ => return,
        };
        self.selection.set(Some(taken));
        self.gesture.set_value(Some(Gesture::Select { from: Some(taken), click }));
    }
}
