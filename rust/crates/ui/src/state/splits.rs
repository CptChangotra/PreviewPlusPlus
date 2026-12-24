//! Whether there is room for one more pane (Swift: WorkspaceSessionController+SplitPanes.swift).

use super::App;
use leptos::prelude::*;
use model::session::{Tab, room_for_panes};
use uuid::Uuid;

impl App {
    /// How many panes fit side by side. The window and the islands decide.
    pub fn pane_room(self) -> usize {
        room_for_panes(self.canvas_width.get())
    }

    /// Whether the active tab can take one more.
    pub fn has_pane_room(self) -> bool {
        self.session.with(|session| session.active().map_or(1, |tab| tab.panes.len())) < self.pane_room()
    }

    pub(super) fn tell_no_room(self) {
        self.tell("No room for another pane. Widen the window or hide a side pane.");
    }

    /// Puts a pane to the left or right of another one. Returns whether there was room.
    pub fn split_beside(self, pane: Uuid, beside: Uuid, is_after: bool) -> bool {
        let is_full = self.session.with_untracked(|session| {
            let tab = session.tabs.iter().find(|tab| tab.holds(beside));
            tab.is_some_and(|tab| !tab.holds(pane) && tab.panes.len() >= untrack(|| self.pane_room()))
        });
        if is_full {
            self.tell_no_room();
        } else {
            self.session.update(|session| session.split_beside(pane, beside, is_after));
        }
        !is_full
    }

    /// The split view that menus of other tabs are about: the active one, or else the one before it.
    pub fn target_split(self) -> Option<Tab> {
        let last = self.last_split.get();
        self.session.with(|session| {
            let active = session.active().filter(|tab| tab.is_split());
            active.or_else(|| session.tabs.iter().find(|tab| tab.is_split() && Some(tab.id) == last)).cloned()
        })
    }

    pub(super) fn keep_last_split(self) {
        Effect::new(move || {
            let split = self.session.with(|session| session.active().filter(|tab| tab.is_split()).map(|tab| tab.id));
            if split.is_some() {
                self.last_split.set(split);
            }
        });
    }
}
