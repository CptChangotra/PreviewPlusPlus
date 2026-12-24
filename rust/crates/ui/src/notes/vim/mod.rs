//! Vim's keys in the editor. What they mean says the crate `vim`.
//!
//! * `keyboard` hands over what is typed, `sheet` lets the commands work on the note.
//! * `searching` connects `/`, `n` and `N` with the find bar.
//! * `block` is the cursor of Normal mode, `pill` shows the mode.
//! * `typed` knows what was written, for `.` to write it again.
//!
//! Swift: VimTextView.swift

mod block;
mod keyboard;
mod pill;
mod searching;
mod sheet;
mod typed;

pub use block::BlockCursor;
pub use pill::{ModeName, ModePill};

use super::editor::Editor;
use leptos::{html, prelude::*};
use model::document::DocumentKind;
use sheet::Sheet;
use vim::{Key, Mode, Search, Vim};

/// What one editor remembers.
#[derive(Clone, Copy)]
pub struct VimKeys {
    vim: StoredValue<Vim>,
    mode: RwSignal<Mode>,
    /// Keys that were typed while the clipboard is being read.
    waiting: StoredValue<Option<Vec<Key>>>,
    /// Set while the find bar was opened with `/` or `?`.
    search: StoredValue<Option<Search>>,
    /// What `n` or `N` asked for before the matches were known.
    next: StoredValue<Option<Search>>,
    block: NodeRef<html::Div>,
}

impl VimKeys {
    pub fn new() -> Self {
        Self {
            vim: StoredValue::default(),
            mode: RwSignal::default(),
            waiting: StoredValue::default(),
            search: StoredValue::new(None),
            next: StoredValue::new(None),
            block: NodeRef::new(),
        }
    }
}

impl Editor {
    /// Whether keys can be commands. A note that is only read has no cursor.
    pub fn has_vim(self) -> bool {
        let app = self.document.app;
        app.settings.with(|settings| settings.notes.vim)
            && !app.is_floating()
            && (self.document.kind != DocumentKind::Markdown || self.document.is_writable())
    }

    pub fn vim_mode(self) -> Option<Mode> {
        self.has_vim().then(|| self.vim.mode.get())
    }

    /// Whether a letter is a command now, and not text.
    pub fn takes_commands(self) -> bool {
        untrack(|| self.vim_mode()).is_some_and(|mode| mode != Mode::Insert)
    }

    /// Lets Vim do something, and shows what has become of it.
    fn with_vim<T>(self, act: impl FnOnce(&mut Vim, &mut Sheet) -> T) -> Option<T> {
        let mut sheet = Sheet::of(self);
        // The page is drawn in between, which asks for the block. So nothing stays borrowed here.
        let mut vim = self.vim.vim.try_update_value(std::mem::take)?;
        let done = act(&mut vim, &mut sheet);
        let mode = vim.mode();
        self.vim.vim.set_value(vim);
        if self.vim.mode.get_untracked() != mode {
            self.vim.mode.set(mode);
        }
        if mode != Mode::Insert {
            self.completion.close();
        }
        sheet.show();
        self.place_block();
        for (search, is_next) in sheet.searches.take() {
            if is_next { self.find_next_from(search) } else { self.find_from(search) }
        }
        Some(done)
    }
}
