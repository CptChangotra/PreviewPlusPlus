//! The dragged tab follows the pointer along the strip.

use super::{
    Item, Lifted, TabDrag,
    row::{Row, TAB_GAP},
};
use leptos::prelude::*;
use model::session::{Slot, next_place, slots};
use uuid::Uuid;

/// How far a tab may stick out of the strip.
const PLAY: f64 = 6.0;
/// The same for a name in its split view.
const PART_PLAY: f64 = 2.0;
/// Pulled out this far, the whole split view moves instead of one name.
const EXIT: f64 = 18.0;
/// Near the ends, the strip scrolls by itself, at most this far with each picture.
const SCROLL_EDGE: f64 = 34.0;
const SCROLL_STEP: f64 = 9.0;

impl TabDrag {
    /// Takes the pressed tab out of the row.
    pub(super) fn lift(self) -> bool {
        let Some(grip) = self.grip.get_value() else { return false };
        let split = match grip.item {
            Item::Pane { tab, .. } => Some(tab),
            Item::Tab(_) => None,
        };
        let Some(row) = self.measure(split) else { return false };
        let slot = match grip.item {
            Item::Tab(tab) => row.slot(tab),
            Item::Pane { pane, tab } => {
                row.panes_of(tab).and_then(|(panes, slots)| Some(slots[panes.iter().position(|known| *known == pane)?]))
            }
        };
        let Some(slot) = slot else { return false };
        let offset = (self.along(grip.start.0) - slot.left).clamp(0.0, slot.width);
        self.grip.update_value(|grip| grip.iter_mut().for_each(|grip| grip.offset = offset));
        self.row.set(Some(row));
        self.lifted.set(Some(Lifted { item: grip.item, by: 0.0, is_settling: false }));
        self.keep_scrolling();
        true
    }

    /// How far something is drawn from its old place.
    pub fn shift(self, item: Item) -> f64 {
        match self.lifted.get() {
            None => 0.0,
            Some(lifted) if lifted.item == item => lifted.by,
            Some(_) => self.way(item),
        }
    }

    /// From the old place to the one it has now.
    pub(super) fn way(self, item: Item) -> f64 {
        self.row.with(|row| {
            let Some(row) = row else { return 0.0 };
            let way = match item {
                Item::Tab(tab) => {
                    let place = self.tabs_now(row).into_iter().find(|(id, _)| *id == tab);
                    place.zip(row.slot(tab)).map(|((_, now), then)| now.left - then.left)
                }
                Item::Pane { pane, tab } => row.panes_of(tab).and_then(|(panes, slots)| {
                    let now = self.panes_now(tab).into_iter().position(|known| known == pane)?;
                    let then = panes.iter().position(|known| *known == pane)?;
                    Some(slots.get(now)?.left - slots[then].left)
                }),
            };
            way.unwrap_or_default()
        })
    }

    /// The tabs in their new order, as wide as they were.
    fn tabs_now(self, row: &Row) -> Vec<(Uuid, Slot)> {
        let ids: Vec<Uuid> = self.app.session.with(|session| session.tabs.iter().map(|tab| tab.id).collect());
        let first = row.tabs.first().map_or(0.0, |(_, slot)| slot.left);
        let places = slots(ids.iter().map(|id| row.width(*id)), first, TAB_GAP);
        ids.into_iter().zip(places).collect()
    }

    pub(super) fn follow(self, x: f64) {
        let Some((item, offset)) = self.grip.with_value(|grip| grip.as_ref().map(|grip| (grip.item, grip.offset)))
        else {
            return;
        };
        let left = self.along(x) - offset;
        match item {
            Item::Tab(tab) => self.follow_with_tab(tab, left),
            Item::Pane { pane, tab } => self.follow_with_pane(pane, tab, left, x),
        }
    }

    fn follow_with_tab(self, tab: Uuid, wanted: f64) {
        let row = self.row.get_untracked();
        let Some((row, slot)) = row.and_then(|row| row.slot(tab).map(|slot| (row, slot))) else { return };
        let (first, last) = (row.tabs[0].1.left, row.tabs[row.tabs.len() - 1].1.right());
        let least = first - PLAY;
        let left = wanted.clamp(least, (last - slot.width + PLAY).max(least));
        self.move_to(Item::Tab(tab), left - slot.left);
        // A quick pull crosses several tabs at once.
        let dragged = Slot { left, ..slot };
        while let Some(neighbour) = untrack(|| {
            let (ids, places): (Vec<_>, Vec<_>) = self.tabs_now(&row).into_iter().unzip();
            let index = ids.iter().position(|id| *id == tab)?;
            let next = next_place(index, dragged, &places)?;
            let is_pinned =
                |id: Uuid| self.app.session.with(|session| session.tabs.iter().any(|tab| tab.id == id && tab.pinned));
            (is_pinned(tab) == is_pinned(ids[next])).then_some(ids[next])
        }) {
            self.app.session.update(|session| session.move_tab(tab, neighbour));
        }
    }

    fn follow_with_pane(self, pane: Uuid, tab: Uuid, wanted: f64, x: f64) {
        let Some(row) = self.row.get_untracked() else { return };
        let (Some(whole), Some((panes, places))) = (row.slot(tab), row.panes_of(tab)) else { return };
        let Some(index) = panes.iter().position(|known| *known == pane) else { return };
        let slot = places[index];
        if row.tabs.len() > 1 && (wanted < whole.left - EXIT || wanted + slot.width > whole.right() + EXIT) {
            let offset = (self.along(x) - whole.left).clamp(0.0, whole.width);
            self.grip.update_value(|grip| {
                if let Some(grip) = grip {
                    (grip.item, grip.offset) = (Item::Tab(tab), offset);
                }
            });
            return self.follow(x);
        }
        let least = places[0].left - PART_PLAY;
        let left = wanted.clamp(least, (places[places.len() - 1].left + PART_PLAY).max(least));
        self.move_to(Item::Pane { pane, tab }, left - slot.left);
        let dragged = Slot { left, ..slot };
        while let Some(next) = untrack(|| {
            let index = self.panes_now(tab).into_iter().position(|known| known == pane)?;
            next_place(index, dragged, places)
        }) {
            self.app.session.update(|session| session.move_pane(pane, next));
        }
    }

    fn move_to(self, item: Item, by: f64) {
        self.lifted.set(Some(Lifted { item, by, is_settling: false }));
    }

    /// Scrolls the strip while the tab is held at one of its ends.
    fn keep_scrolling(self) {
        request_animation_frame(move || {
            let is_held = self.lifted.try_with_untracked(|lifted| lifted.is_some_and(|lifted| !lifted.is_settling));
            if is_held != Some(true) {
                return;
            }
            self.scroll_at_ends();
            self.keep_scrolling();
        });
    }

    fn scroll_at_ends(self) {
        let Some(strip) = self.strip.get_untracked().filter(|_| self.held.with_untracked(Option::is_none)) else {
            return;
        };
        let Some(x) = self.grip.with_value(|grip| grip.as_ref().map(|grip| grip.x)) else { return };
        let bounds = strip.get_bounding_client_rect();
        let (left, right) = (bounds.left() + SCROLL_EDGE - x, x - bounds.right() + SCROLL_EDGE);
        let speed = |over: f64| SCROLL_STEP * (over / SCROLL_EDGE).clamp(0.15, 1.5);
        let by = if left > 0.0 {
            -speed(left)
        } else if right > 0.0 {
            speed(right)
        } else {
            return;
        };
        let before = strip.scroll_left();
        strip.set_scroll_left(before + by.round() as i32);
        if strip.scroll_left() != before {
            self.follow(x);
        }
    }
}
