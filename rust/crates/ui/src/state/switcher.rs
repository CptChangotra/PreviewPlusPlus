//! The tab switcher: Ctrl+Tab goes through the documents in the order they were last used, and letting go
//! of Ctrl opens the chosen one.
//!
//! Swift: stepTabSwitcher and the functions after it in WorkspaceSessionController+Tabs.swift

use super::App;
use leptos::{ev, prelude::*};
use uuid::Uuid;
use web_sys::KeyboardEvent;

/// The switcher while it is on screen.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Switcher {
    /// The highlighted pane.
    pub selected: Uuid,
    /// The key that keeps the switcher open, as events call it.
    held: &'static str,
}

impl App {
    pub(super) fn keep_recent_panes(self) {
        Effect::new(move || {
            let focused = self.focused_pane();
            self.recent_panes.update_value(|recent| {
                recent.retain(|pane| Some(*pane) != focused);
                recent.splice(0..0, focused);
            });
        });
        let released = window_event_listener(ev::keyup, move |event| {
            if self.switcher.get_untracked().is_some_and(|switcher| switcher.held == event.key()) {
                self.commit_switcher();
            }
        });
        // Whoever goes to another window will let go of the key there.
        let left = window_event_listener(ev::blur, move |_| self.switcher.set(None));
        on_cleanup(move || {
            released.remove();
            left.remove();
        });
    }

    /// The tab and the pane of every open document, most recently used first.
    pub fn panes_by_use(self) -> Vec<(Uuid, model::session::Pane)> {
        self.session.with(|session| self.recent_panes.with_value(|recent| session.panes_by_use(recent)))
    }

    /// Shows the switcher, or goes on to the next or previous line.
    pub fn step_switcher(self, is_backward: bool, event: &KeyboardEvent) {
        let ids: Vec<Uuid> = untrack(|| self.panes_by_use()).into_iter().map(|(_, pane)| pane.id).collect();
        let known = self.switcher.get_untracked();
        if ids.len() < 2 && known.is_none() {
            return;
        }
        let current = known.and_then(|switcher| ids.iter().position(|id| *id == switcher.selected)).unwrap_or(0);
        let next = (current + if is_backward { ids.len() - 1 } else { 1 }) % ids.len().max(1);
        let Some(selected) = ids.get(next).copied() else { return };
        let held = if event.ctrl_key() { "Control" } else { "Alt" };
        self.switcher.set(Some(Switcher { selected, held }));
    }

    /// Keys that mean something else while the switcher is open. Returns whether this was one.
    pub fn switcher_key(self, event: &KeyboardEvent) -> bool {
        if self.switcher.get_untracked().is_none() {
            return false;
        }
        match event.key().to_lowercase().as_str() {
            "escape" => self.switcher.set(None),
            // Holding the key down must not close one tab after another.
            "w" if !event.repeat() => self.close_switched(),
            "s" if !event.repeat() => self.split_switched(),
            "w" | "s" => {}
            _ => return false,
        }
        true
    }

    pub fn commit_switcher(self) {
        let Some(switcher) = self.switcher.get_untracked() else { return };
        self.switcher.set(None);
        self.session.update(|session| session.show(switcher.selected));
    }

    fn close_switched(self) {
        let Some(switcher) = self.switcher.get_untracked() else { return };
        let ids = || untrack(|| self.panes_by_use()).into_iter().map(|(_, pane)| pane.id).collect::<Vec<_>>();
        let index = ids().iter().position(|id| *id == switcher.selected).unwrap_or_default();
        self.close(move |session| session.close_pane(switcher.selected));
        let left = ids();
        let next = left.get(index).or(left.last()).copied();
        self.switcher.set(next.map(|selected| Switcher { selected, ..switcher }));
    }

    /// Opens the highlighted document beside the active one.
    fn split_switched(self) {
        let Some(switcher) = self.switcher.get_untracked() else { return };
        self.switcher.set(None);
        let active = untrack(|| self.focused_pane());
        // On the document that is already open, the one used before it joins in.
        let others =
            untrack(|| self.panes_by_use()).into_iter().map(|(_, pane)| pane.id).filter(|id| Some(*id) != active);
        let wanted =
            if Some(switcher.selected) == active { others.into_iter().next() } else { Some(switcher.selected) };
        if let Some((wanted, active)) = wanted.zip(active) {
            self.split_beside(wanted, active, true);
        }
    }
}
