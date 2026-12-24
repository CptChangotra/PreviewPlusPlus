//! `/`, `?`, `n` and `N`. The app has a find bar for them, which says where the matches are.

use super::{BeforeSearch, Vim};
use crate::{Search, page::Page, text::Text};
use std::ops::Range;

impl Vim {
    /// Whether the key was one of them.
    pub(super) fn search_key(&mut self, page: &mut dyn Page, sign: char) -> bool {
        match sign {
            '/' | '?' => {
                self.searches_up = sign == '?';
                self.before_search = Some(BeforeSearch { anchor: self.anchor, cursor: self.cursor, mode: self.mode });
                page.find(Search { from: self.cursor, is_forward: !self.searches_up });
            }
            'n' => page.find_next(Search { from: self.cursor, is_forward: !self.searches_up }),
            'N' => page.find_next(Search { from: self.cursor, is_forward: self.searches_up }),
            _ => return false,
        }
        true
    }

    /// Goes to a match. A selection stretches to its first letter.
    pub fn show_match(&mut self, page: &mut dyn Page, found: Range<usize>) {
        let text = Text(page.text());
        self.wanted_column = None;
        match self.mode {
            super::Mode::Insert => page.select(found.clone(), found.end),
            super::Mode::Normal => {
                let place = text.clamp(found.start);
                self.go(page, place);
            }
            _ => {
                self.cursor = found.start.min(text.before(text.len()));
                self.show_selection(page);
            }
        }
    }

    /// Enter in the find bar: the cursor stays at the match.
    pub fn finish_search(&mut self) {
        self.before_search = None;
    }

    /// Esc in the find bar: everything is as it was when `/` was typed.
    pub fn cancel_search(&mut self, page: &mut dyn Page) {
        let Some(before) = self.before_search.take() else { return };
        self.anchor = before.anchor;
        self.mode = before.mode;
        if self.mode.is_visual() {
            self.cursor = before.cursor;
            self.show_selection(page);
        } else {
            self.go(page, before.cursor);
        }
    }
}
