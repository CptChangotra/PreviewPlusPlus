//! A tab held over the documents, where it opens beside one of them.

use super::TabDrag;
use crate::widgets::Glyph;
use leptos::prelude::*;
use model::session::{Slot, drop_side};
use uuid::Uuid;
use wasm_bindgen::JsCast;
use web_sys::{DomRect, Element};

/// A tab must be pulled this far below the strip, so that a crooked drag along it stays one.
const MARGIN: f64 = 36.0;

#[derive(Clone, Debug, PartialEq)]
pub struct Held {
    pub at: (f64, f64),
    pub label: String,
    pub glyph: Glyph,
    pub zone: Option<Zone>,
}

/// The half of a pane where the tab would open. In pixels of the window.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Zone {
    pub pane: Uuid,
    pub is_after: bool,
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

impl TabDrag {
    /// Returns whether the tab is over the documents, where it does not move along the strip any more.
    pub(super) fn hold_over_documents(self, x: f64, y: f64) -> bool {
        let Some((pane, partner)) = self.grip.with_value(|grip| grip.as_ref().map(|grip| (grip.pane, grip.partner)))
        else {
            return false;
        };
        let session = self.app.session;
        let is_member =
            session.with_untracked(|session| session.tabs.iter().any(|tab| tab.is_split() && tab.holds(pane)));
        let was_held = self.held.with_untracked(Option::is_some);
        let is_over = canvas().is_some_and(|area| {
            (area.left()..=area.right()).contains(&x) && (area.top() + MARGIN..=area.bottom()).contains(&y)
        });
        if !is_over {
            if was_held {
                self.held.set(None);
                if !is_member {
                    session.update(|session| session.show(pane));
                }
            }
            return false;
        }
        if let Some(partner) = partner.filter(|_| !was_held && !is_member) {
            session.update(|session| session.show(partner));
        }
        let known = untrack(|| self.app.pane(pane));
        let (title, glyph) = known
            .map_or((String::new(), Glyph::Document), |pane| (pane.title().to_owned(), Glyph::for_kind(pane.kind)));
        let (label, glyph, zone) = if !is_member && partner.is_none() {
            ("Open another file to split".to_owned(), glyph, None)
        } else if !is_member && !untrack(|| self.app.has_pane_room()) {
            ("No room for another pane".to_owned(), Glyph::Split, None)
        } else {
            (title, glyph, zone_at(x, y, pane))
        };
        let held = Held { at: (x, y), label, glyph, zone };
        if self.held.with_untracked(|before| before.as_ref() != Some(&held)) {
            self.held.set(Some(held));
        }
        true
    }

    pub(super) fn held(self) -> Option<Held> {
        self.held.get()
    }
}

/// Where the documents are.
pub(super) fn canvas() -> Option<DomRect> {
    Some(document().query_selector(".content").ok()??.get_bounding_client_rect())
}

/// The side of a visible pane at this point. `moving` is no neighbour of itself.
fn zone_at(x: f64, y: f64, moving: Uuid) -> Option<Zone> {
    let panes = document().query_selector_all(".panes:not(.hidden) > .pane:not(.hidden)").ok()?;
    let mut panes = (0..panes.length()).filter_map(|index| {
        let element: Element = panes.item(index)?.unchecked_into();
        Some((element.get_attribute("data-pane")?.parse::<Uuid>().ok()?, element.get_bounding_client_rect()))
    });
    let (pane, bounds) = panes.find(|(id, bounds)| {
        *id != moving && (bounds.left()..=bounds.right()).contains(&x) && (bounds.top()..=bounds.bottom()).contains(&y)
    })?;
    let is_after = drop_side(x, Slot { left: bounds.left(), width: bounds.width() })?;
    let width = bounds.width() / 2.0;
    let left = bounds.left() + if is_after { width } else { 0.0 };
    Some(Zone { pane, is_after, left, top: bounds.top(), width, height: bounds.height() })
}
