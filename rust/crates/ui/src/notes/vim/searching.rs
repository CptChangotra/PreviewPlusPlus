//! `/`, `?`, `n` and `N` use the app's own find bar.
//!
//! Swift: openVimSearch, submitFind and closeFind in WorkspaceSessionController+Search.swift

use crate::notes::editor::Editor;
use leptos::prelude::*;
use std::ops::Range;
use vim::{Search, Vim};

impl Editor {
    pub(super) fn find_from(self, search: Search) {
        self.vim.search.set_value(Some(search));
        self.find.open();
    }

    pub(super) fn find_next_from(self, search: Search) {
        if self.find.query.with_untracked(|query| query.trim().is_empty()) {
            return self.find_from(search);
        }
        if self.find.is_open.get_untracked() {
            self.go_to_match(search);
        } else {
            // The last search still counts after the bar was closed.
            self.vim.next.set_value(Some(search));
            self.find.show();
        }
    }

    /// Which of the new matches comes first.
    pub fn first_match(self, matches: &[Range<usize>]) -> usize {
        let search = self.vim.next.try_update_value(Option::take).flatten().or(self.vim.search.get_value());
        search.and_then(|search| search.first_of(matches)).unwrap_or(0)
    }

    fn go_to_match(self, search: Search) {
        if let Some(index) = self.matches.with_untracked(|matches| search.first_of(matches)) {
            self.find.current.set(index);
            self.show_match(index);
        }
    }

    /// Moves the cursor to a match. Returns whether that is what Vim does here.
    pub fn vim_shows(self, found: Range<usize>) -> bool {
        let has_vim = untrack(|| self.has_vim());
        if has_vim {
            self.with_vim(|vim, sheet| vim.show_match(sheet, found));
        }
        has_vim
    }

    /// Enter in the find bar. After `/` the keys go back to the text, and `n` leads on from there.
    pub fn submit_find(self) {
        let Some(search) = self.vim.search.try_update_value(Option::take).flatten() else {
            return self.step_match(1);
        };
        self.vim.vim.update_value(Vim::finish_search);
        self.go_to_match(search);
        self.focus();
    }

    /// The find bar closes. After `/` the cursor goes back to where it was.
    pub fn leave_find(self) {
        let was_search = self.vim.search.try_update_value(Option::take).flatten().is_some();
        self.find.close();
        if was_search {
            self.with_vim(|vim, sheet| vim.cancel_search(sheet));
        }
        if untrack(|| self.document.mode()) == model::session::MarkdownMode::Edit {
            self.focus();
        }
    }
}
