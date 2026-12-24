//! Finding words in the open document.
//!
//! This is the bar and what it remembers. Each kind of document looks by itself and says
//! how much it has found (Swift: DocumentFindBar.swift).

mod bar;
mod options;

pub use bar::FindBar;
pub use options::{FindOptionsControls, flip_option};

use crate::state::App;
use leptos::prelude::*;
use model::search::FindOptions;

#[derive(Clone, Copy)]
pub struct Find {
    pub is_open: RwSignal<bool>,
    /// The same in the whole window, like the options.
    pub query: RwSignal<String>,
    pub options: RwSignal<FindOptions>,
    /// How many matches there are. `None` while looking.
    pub total: RwSignal<Option<usize>>,
    /// Which one is shown, counted from zero.
    pub current: RwSignal<usize>,
    /// What is wrong with a regular expression.
    pub problem: RwSignal<Option<String>>,
    /// Whether the bar takes the keyboard when it opens.
    takes_keys: StoredValue<bool>,
}

impl Find {
    pub fn new(app: App) -> Self {
        Self {
            is_open: RwSignal::new(false),
            query: app.find_query,
            options: app.find_options,
            total: RwSignal::new(Some(0)),
            current: RwSignal::new(0),
            problem: RwSignal::new(None),
            takes_keys: StoredValue::new(true),
        }
    }

    /// Opens the bar, or moves the cursor back into it.
    pub fn open(self) {
        self.takes_keys.set_value(true);
        self.is_open.set(false);
        self.is_open.set(true);
    }

    /// Opens the bar while the user goes on in the document.
    pub fn show(self) {
        self.takes_keys.set_value(false);
        self.is_open.set(true);
    }

    pub fn close(self) {
        self.is_open.set(false);
    }

    /// What to look for now, unless there is nothing.
    pub fn wanted(self) -> Option<(String, FindOptions)> {
        let query = self.query.get();
        (self.is_open.get() && !query.trim().is_empty()).then(|| (query, self.options.get()))
    }

    /// The match after or before the current one, going around at the ends.
    pub fn step(self, by: isize) -> Option<usize> {
        let count = self.total.get_untracked().filter(|count| *count > 0)? as isize;
        let next = (self.current.get_untracked() as isize + by).rem_euclid(count) as usize;
        self.current.set(next);
        Some(next)
    }
}
