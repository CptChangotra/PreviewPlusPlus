//! Ctrl+W and a letter.

use crate::{
    browser::{focus_in_place, leave_field},
    commands::Command,
    state::{App, OpenDocument, Side},
};
use leptos::prelude::*;
use model::session::{MarkdownMode, SidebarPanel};
use std::time::Duration;
use uuid::Uuid;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Way {
    Left,
    Right,
    Next,
    Previous,
}

impl Way {
    /// Where it leads from one of several places in a row.
    fn from(self, current: usize, count: usize) -> usize {
        match self {
            Self::Left => current.saturating_sub(1),
            Self::Right => (current + 1).min(count - 1),
            Self::Next => (current + 1) % count,
            Self::Previous => (current + count - 1) % count,
        }
    }
}

impl App {
    pub(super) fn pane_key(self, key: &str) {
        let active = self.session.with_untracked(|session| session.active().filter(|tab| tab.is_split()).map(|t| t.id));
        match key {
            "h" => self.move_keyboard(Way::Left),
            "l" => self.move_keyboard(Way::Right),
            "w" => self.move_keyboard(Way::Next),
            "W" => self.move_keyboard(Way::Previous),
            "j" if untrack(|| self.is_terminal_visible()) => self.enter_terminal(),
            "v" | "s" => Command::SplitPane.run(self),
            "c" | "q" if active.is_some() => {
                if let Some(pane) = untrack(|| self.focused_pane()) {
                    self.close(move |session| session.close_pane(pane));
                }
                self.enter_document(None);
            }
            "o" => active.into_iter().for_each(|tab| self.session.update(|session| session.unsplit(tab))),
            "=" => active.into_iter().for_each(|tab| self.session.update(|session| session.equalize(tab))),
            _ => {}
        }
    }

    /// Moves between the left island, the panes and the terminal, in the order they are on screen.
    fn move_keyboard(self, way: Way) {
        let has_list = untrack(|| self.is_island_open(Side::Left));
        let (panes, focused) = self.session.with_untracked(|session| {
            let panes = session.active().map(|tab| tab.panes.iter().map(|pane| pane.id).collect::<Vec<_>>());
            (panes.unwrap_or_default(), session.focused().map(|pane| pane.id))
        });
        // The left island is the place before the first document.
        let places: Vec<Option<Uuid>> =
            has_list.then_some(None).into_iter().chain(panes.into_iter().map(Some)).collect();
        if places.is_empty() {
            return;
        }
        let is_in_list = self.steering.is_in_list.get_untracked();
        let current = if is_in_list { 0 } else { places.iter().position(|place| *place == focused).unwrap_or(0) };
        let has_terminal = untrack(|| self.right_island_shows_terminal() && self.is_right_island_open());
        if way == Way::Right && current + 1 == places.len() && has_terminal {
            return self.enter_terminal();
        }
        match places[way.from(current, places.len())] {
            Some(pane) => self.enter_document(Some(pane)),
            None => self.enter_list(),
        }
    }

    fn enter_terminal(self) {
        self.steering.leave_list();
        self.focus_terminal();
    }

    /// Gives the keyboard to the left island.
    pub fn enter_list(self) {
        leave_field();
        self.steering.is_in_list.set(true);
        if untrack(|| self.space()) == Some(SidebarPanel::Files) {
            self.choose_some_file();
        }
    }

    /// Gives the keyboard to a document, by default the one in front.
    pub fn enter_document(self, pane: Option<Uuid>) {
        leave_field();
        self.steering.leave_list();
        let Some(pane) = pane.or_else(|| untrack(|| self.focused_pane())) else { return };
        if !untrack(|| self.is_focused(pane)) {
            self.session.update(|session| session.focus(pane));
        }
        // One that was parked or behind another tab still has to appear.
        let enter = move || match untrack(|| self.is_focused(pane).then(|| self.document(pane)).flatten()) {
            Some(OpenDocument::Note(editor)) if untrack(|| editor.document.mode() == MarkdownMode::Edit) => {
                editor.focus()
            }
            Some(OpenDocument::Pdf(viewer)) => {
                viewer.container.get_untracked().iter().for_each(|pages| focus_in_place(pages));
            }
            _ => {}
        };
        set_timeout(enter, Duration::from_millis(25));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sides_end_and_the_round_does_not() {
        assert_eq!([Way::Left, Way::Right, Way::Next, Way::Previous].map(|way| way.from(0, 3)), [0, 1, 1, 2]);
        assert_eq!([Way::Left, Way::Right, Way::Next, Way::Previous].map(|way| way.from(2, 3)), [1, 2, 0, 1]);
    }
}
