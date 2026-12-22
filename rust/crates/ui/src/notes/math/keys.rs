//! Moves through formulas with the keyboard, and puts things into them.

use crate::notes::{editing::Change, editor::Editor};
use latex::{
    ends_with_command,
    generate::{Insertion, insert, replace},
    is_at_closing, next_place, previous_place,
};
use leptos::{ev, prelude::*};
use std::{ops::Range, time::Duration};

impl From<Insertion> for Change {
    fn from(insertion: Insertion) -> Self {
        Self { range: insertion.range, text: insertion.text, selection: insertion.selection }
    }
}

impl Editor {
    /// Puts a template where the cursor is, or in place of `query`, which was typed to find it.
    pub fn insert_formula(self, template: &str, query: Option<Range<usize>>) {
        let selection = self.selection();
        let insertion = self.document.text.with_untracked(|text| match query {
            Some(query) => replace(text, query, template),
            None => insert(text, selection, template),
        });
        self.apply(insertion.into());
        let cursor = self.selection().end;
        let is_behind_command = self.document.text.with_untracked(|text| ends_with_command(&text[..cursor]));
        self.math.fresh.set_value(is_behind_command.then_some(cursor));
    }

    /// Tab goes to the next place in a formula, Shift+Tab to the one before.
    pub fn formula_key(self, event: &ev::KeyboardEvent) -> bool {
        let is_tab = event.key() == "Tab" && !event.ctrl_key() && !event.meta_key() && !event.alt_key();
        is_tab && self.go_to_place(&self.selection(), event.shift_key())
    }

    /// Whether `typed` means something special in the formula at the cursor. Unlike keys, this
    /// also covers what comes from the keyboard of a phone.
    pub fn formula_input(self, typed: &str) -> bool {
        let fresh = self.math.fresh.try_update_value(Option::take).flatten();
        let selection = self.selection();
        let cursor = selection.end;
        // A phone may send a whole word at once.
        if selection.is_empty() && fresh == Some(cursor) && typed.starts_with(|c: char| c.is_ascii_alphabetic()) {
            let change = Change::insert(selection, &format!(" {typed}"));
            // The browser reports a change only after the event it is made in.
            set_timeout(move || self.apply(change), Duration::ZERO);
            return true;
        }
        let mut chars = typed.chars();
        let (Some(char), None, true) = (chars.next(), chars.next(), selection.is_empty()) else { return false };
        let is_there = self.document.text.with_untracked(|text| is_at_closing(text, cursor, char));
        if is_there {
            self.select(cursor + 1..cursor + 1);
        }
        is_there
    }

    /// Whether there was a place to go to.
    fn go_to_place(self, selection: &Range<usize>, is_back: bool) -> bool {
        let place = self.document.text.with_untracked(|text| {
            if is_back { previous_place(text, selection.start) } else { next_place(text, selection.end) }
        });
        if let Some(place) = place.clone() {
            self.select(place);
        }
        place.is_some()
    }
}
