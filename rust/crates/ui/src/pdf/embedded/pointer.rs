//! Selecting words with the pointer.

use super::state::Embedded;
use crate::{
    browser::{capture_pointer, copy_text, focus_in_place},
    pdf::geometry::selection::{Selection, Spot, line_of, nearest},
};
use leptos::{ev, prelude::*};
use model::pdf::Point;

/// How far from a word a selection may start, in points.
const REACH: f64 = 6.0;

impl Embedded {
    fn at(self, event: &web_sys::MouseEvent) -> Option<(f64, f64)> {
        let viewport = self.viewport.get_untracked()?;
        let bounds = viewport.get_bounding_client_rect();
        let x = f64::from(event.client_x()) - bounds.left() + f64::from(viewport.scroll_left());
        let y = f64::from(event.client_y()) - bounds.top() + f64::from(viewport.scroll_top());
        Some((x, y))
    }

    fn word_near(self, page: usize, point: Point, reach: f64) -> Option<Spot> {
        self.texts.with_untracked(|texts| nearest(texts.get(&page)?, page, point, reach))
    }

    fn word_at(self, event: &web_sys::MouseEvent) -> Option<Spot> {
        let (x, y) = self.at(event)?;
        let (page, point) = self.layout.with_untracked(|layout| layout.hit(x, y))?;
        self.word_near(page, point, REACH)
    }

    /// Returns what a drag extends from now on.
    pub fn press(self, event: &ev::PointerEvent) -> Option<Selection> {
        if event.button() != 0 {
            return None;
        }
        if let Some(viewport) = self.viewport.get_untracked() {
            focus_in_place(&viewport);
        }
        self.selection.set(None);
        let spot = self.word_at(event)?;
        capture_pointer(event);
        Some(Selection { anchor: spot, focus: spot })
    }

    pub fn drag(self, from: Selection, event: &ev::PointerEvent) {
        let Some((x, y)) = self.at(event) else { return };
        let Some((page, point)) = self.layout.with_untracked(|layout| layout.nearest(x, y)) else { return };
        if let Some(focus) = self.word_near(page, point, f64::INFINITY) {
            self.selection.set(Some(from.extended_to(focus)));
        }
    }

    /// Two clicks take a word, three its line. Next to the text, two fit the page again.
    pub fn click(self, event: &ev::MouseEvent) {
        let spot = self.word_at(event);
        match (event.detail(), spot) {
            (2, Some(spot)) => self.selection.set(Some(Selection { anchor: spot, focus: spot })),
            (3, Some(spot)) => self.selection.set(Some(self.texts.with_untracked(|texts| line_of(texts, spot)))),
            (2, None) => self.fit(),
            _ => {}
        }
    }

    pub fn copy(self) {
        let pages = untrack(|| self.selected());
        if !pages.is_empty() {
            copy_text(&pages.iter().map(|page| page.text.as_str()).collect::<Vec<_>>().join("\n\n"));
        }
    }
}
