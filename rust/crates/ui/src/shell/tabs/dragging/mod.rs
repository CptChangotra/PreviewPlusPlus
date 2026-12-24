//! Dragging a tab along the strip, or down into a split view (Swift: TabStripDragController.swift).
//!
//! * `row` is the strip as it was when the drag began. The tabs keep these places, and only seem to move.
//! * `follow` moves the tab with the pointer and lets its neighbours give way.
//! * `drop` is about a tab that is held over the documents, and `preview` shows where it would open.

mod drop;
mod follow;
mod preview;
mod row;

pub use preview::DropPreview;

use crate::{
    browser,
    state::{App, use_app},
};
use drop::Held;
use leptos::{ev, html, prelude::*};
use model::session::Tab;
use row::Row;
use std::time::Duration;
use uuid::Uuid;

/// The pointer has to move this far before a click becomes a drag.
const THRESHOLD: f64 = 4.0;
/// How long a tab takes to its new place, and a little more.
const SETTLING: Duration = Duration::from_millis(220);

/// What follows the pointer.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Item {
    Tab(Uuid),
    /// One name in the wide tab of a split view.
    Pane {
        pane: Uuid,
        tab: Uuid,
    },
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Lifted {
    item: Item,
    /// How far it is from the place it had.
    by: f64,
    /// The pointer has let go, and it slides to its new place.
    is_settling: bool,
}

/// The button of the mouse is down on a tab.
#[derive(Clone)]
struct Grip {
    item: Item,
    pane: Uuid,
    start: (f64, f64),
    /// Where the pointer is now.
    x: f64,
    /// Where in the tab it holds it.
    offset: f64,
    /// The pane to show while the tab is held over the documents, so that it can be dropped beside it.
    partner: Option<Uuid>,
    /// The tabs before the drag, for Escape.
    before: Vec<Tab>,
    active: Option<Uuid>,
}

#[derive(Clone, Copy)]
pub struct TabDrag {
    app: App,
    pub strip: NodeRef<html::Div>,
    grip: StoredValue<Option<Grip>>,
    row: RwSignal<Option<Row>>,
    lifted: RwSignal<Option<Lifted>>,
    held: RwSignal<Option<Held>>,
    /// Counts the drags, so that the end of one does not end the next.
    turn: StoredValue<u32>,
}

/// The one drag of a window. Call it once, above everything that uses it.
pub fn provide_tab_drag() {
    let drag = TabDrag {
        app: use_app(),
        strip: NodeRef::new(),
        grip: StoredValue::new(None),
        row: RwSignal::new(None),
        lifted: RwSignal::new(None),
        held: RwSignal::new(None),
        turn: StoredValue::new(0),
    };
    // Nothing else may hear of the Escape that ends a drag.
    browser::on_first_key(move |event| {
        if event.key() == "Escape" && drag.cancel() {
            event.prevent_default();
            event.stop_immediate_propagation();
        }
    });
    provide_context(drag);
}

pub fn use_tab_drag() -> TabDrag {
    expect_context()
}

impl TabDrag {
    pub fn is_active(self) -> bool {
        self.lifted.with(Option::is_some)
    }

    pub fn is_settling(self) -> bool {
        self.lifted.with(|lifted| lifted.is_some_and(|lifted| lifted.is_settling))
    }

    pub fn is_lifted(self, item: Item) -> bool {
        self.lifted.with(|lifted| lifted.is_some_and(|lifted| lifted.item == item))
    }

    /// The tabs in the order in which they are drawn.
    pub fn tabs(self) -> Vec<Uuid> {
        self.row.with(|row| match row {
            Some(row) => row.tabs.iter().map(|(id, _)| *id).collect(),
            None => self.app.session.with(|session| session.tabs.iter().map(|tab| tab.id).collect()),
        })
    }

    /// The panes of a tab in the order in which they are drawn.
    pub fn panes(self, tab: Uuid) -> Vec<Uuid> {
        let frozen = self.row.with(|row| Some(row.as_ref()?.panes_of(tab)?.0.to_vec()));
        frozen.unwrap_or_else(|| self.panes_now(tab))
    }

    fn panes_now(self, tab: Uuid) -> Vec<Uuid> {
        self.app.session.with(|session| {
            let tab = session.tabs.iter().find(|known| known.id == tab);
            tab.map(|tab| tab.panes.iter().map(|pane| pane.id).collect()).unwrap_or_default()
        })
    }

    /// The button went down on a tab. It is shown at once, as in any browser.
    pub fn press(self, event: &ev::PointerEvent, tab: Uuid) {
        // Fingers push the strip instead.
        if event.button() != 0
            || event.pointer_type() == "touch"
            || browser::closest(event.target(), ".tab-close").is_some()
        {
            return;
        }
        self.finish();
        let session = self.app.session;
        let Some((panes, focused)) = session.with_untracked(|session| {
            let tab = session.tabs.iter().find(|known| known.id == tab)?;
            Some((tab.panes.len(), tab.focused_pane))
        }) else {
            return;
        };
        let part = browser::closest(event.target(), "[data-pane]").and_then(|part| part.get_attribute("data-pane"));
        let pane = part.and_then(|id| id.parse().ok()).unwrap_or(focused);
        let item = if panes > 1 { Item::Pane { pane, tab } } else { Item::Tab(tab) };
        let previous = session.with_untracked(|session| session.focused().map(|pane| pane.id));
        let partner = match item {
            // It moves within its split view.
            Item::Pane { .. } => None,
            Item::Tab(_) => previous.filter(|previous| *previous != pane).or_else(|| {
                let mut others = untrack(|| self.app.panes_by_use()).into_iter().map(|(_, pane)| pane.id);
                others.find(|other| *other != pane)
            }),
        };
        let (before, active) = session.with_untracked(|session| (session.tabs.clone(), session.active_tab));
        if previous != Some(pane) {
            session.update(|session| session.show(pane));
        }
        // A quick pull may leave the tab at once, and a book would keep the pointer for itself.
        browser::capture_pointer(event);
        let (x, y) = browser::pointer(event);
        self.grip.set_value(Some(Grip { item, pane, start: (x, y), x, offset: 0.0, partner, before, active }));
    }

    pub fn moved(self, event: &ev::PointerEvent) {
        let (x, y) = browser::pointer(event);
        let Some(start) = self.grip.with_value(|grip| grip.as_ref().map(|grip| grip.start)) else { return };
        if self.lifted.with_untracked(Option::is_none) {
            if (x - start.0).hypot(y - start.1) < THRESHOLD {
                return;
            }
            if !self.lift() {
                return self.grip.set_value(None);
            }
        }
        self.grip.update_value(|grip| grip.iter_mut().for_each(|grip| grip.x = x));
        if !self.hold_over_documents(x, y) {
            self.follow(x);
        }
    }

    pub fn released(self) {
        let Some(grip) = self.grip.try_update_value(Option::take).flatten() else { return };
        if self.lifted.with_untracked(Option::is_none) {
            return;
        }
        if let Some(held) = self.held.try_update(Option::take).flatten() {
            if held.zone.is_some_and(|zone| self.app.split_beside(grip.pane, zone.pane, zone.is_after)) {
                return self.finish();
            }
            self.app.session.update(|session| session.show(grip.pane));
        }
        self.settle();
    }

    /// Puts everything back as it was. Returns whether there was a drag.
    fn cancel(self) -> bool {
        if self.lifted.with_untracked(|lifted| lifted.is_none_or(|lifted| lifted.is_settling)) {
            return false;
        }
        let Some(grip) = self.grip.try_update_value(Option::take).flatten() else { return false };
        self.held.set(None);
        self.app.session.update(|session| {
            session.arrange_as(&grip.before);
            session.active_tab = grip.active;
        });
        self.settle();
        true
    }

    /// Lets the tab slide to its place.
    fn settle(self) {
        let place = self.lifted.with_untracked(|lifted| lifted.map(|lifted| untrack(|| self.way(lifted.item))));
        self.lifted.update(|lifted| {
            if let Some(lifted) = lifted {
                (lifted.by, lifted.is_settling) = (place.unwrap_or_default(), true);
            }
        });
        let turn = self.turn.get_value();
        set_timeout(
            move || {
                if self.turn.try_get_value() == Some(turn) {
                    self.finish();
                }
            },
            SETTLING,
        );
    }

    /// The tabs are drawn where they really are again.
    fn finish(self) {
        self.turn.update_value(|turn| *turn += 1);
        if self.lifted.with_untracked(Option::is_some) {
            self.lifted.set(None);
            self.row.set(None);
        }
    }
}
