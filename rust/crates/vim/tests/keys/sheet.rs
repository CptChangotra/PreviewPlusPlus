//! A text that keys can be typed into, without any window.

use std::ops::Range;
use vim::{Key, Mode, Page, Search, Vim};

pub const ESC: &str = "\u{1b}";

#[derive(Default)]
pub struct Sheet {
    pub text: String,
    pub selection: Range<usize>,
    pub is_read_only: bool,
    pub clipboard: String,
    pub searches: Vec<Search>,
    pub steps: Vec<Search>,
    pub refused: usize,
    done: Vec<String>,
    undone: Vec<String>,
}

impl Page for Sheet {
    fn text(&self) -> &str {
        &self.text
    }

    fn selection(&self) -> Range<usize> {
        self.selection.clone()
    }

    fn select(&mut self, range: Range<usize>, cursor: usize) {
        assert!(cursor == range.start || cursor == range.end, "{cursor} is at no end of {range:?}");
        assert!(self.text.get(range.clone()).is_some(), "{range:?} is no part of {:?}", self.text);
        self.selection = range;
    }

    fn is_writable(&self) -> bool {
        !self.is_read_only
    }

    fn replace(&mut self, range: Range<usize>, text: &str, cursor: usize) {
        assert!(!self.is_read_only);
        self.done.push(self.text.clone());
        self.text.replace_range(range, text);
        self.selection = cursor..cursor;
    }

    fn new_line(&mut self) {
        let at = self.selection.start;
        self.replace(at..at, "\n", at + 1);
    }

    fn undo(&mut self) {
        if let Some(text) = self.done.pop() {
            self.undone.push(std::mem::replace(&mut self.text, text));
            self.selection = 0..0;
        }
    }

    fn redo(&mut self) {
        if let Some(text) = self.undone.pop() {
            self.done.push(std::mem::replace(&mut self.text, text));
            self.selection = 0..0;
        }
    }

    fn copy(&mut self, text: &str, _: Range<usize>) {
        text.clone_into(&mut self.clipboard);
    }

    fn lines_on_screen(&self) -> f64 {
        4.0
    }

    fn beside(&self, from: usize, is_down: bool) -> usize {
        if is_down { self.text.len() } else { from.min(1) }
    }

    fn find(&mut self, search: Search) {
        self.searches.push(search);
    }

    fn find_next(&mut self, search: Search) {
        self.steps.push(search);
    }

    fn refuse(&mut self) {
        self.refused += 1;
    }
}

/// A sheet with its keys.
#[derive(Default)]
pub struct Editor {
    pub sheet: Sheet,
    pub vim: Vim,
}

impl Editor {
    pub fn at(text: &str, cursor: usize) -> Self {
        let sheet = Sheet { text: text.to_owned(), selection: cursor..cursor, ..Sheet::default() };
        Self { sheet, vim: Vim::default() }
    }

    pub fn of(text: &str) -> Self {
        Self::at(text, 0)
    }

    pub fn press(&mut self, keys: &str) -> &mut Self {
        for sign in keys.chars() {
            let key = Key::plain(sign);
            if sign == '\u{1b}' {
                self.vim.escape(&mut self.sheet);
            } else if self.vim.mode() == Mode::Insert {
                let at = self.sheet.selection.start;
                self.sheet.replace(at..at, &sign.to_string(), at + sign.len_utf8());
            } else {
                if self.vim.wants_clipboard(key) {
                    self.vim.pastes(self.sheet.clipboard.clone());
                }
                self.vim.press(&mut self.sheet, key);
            }
        }
        self
    }

    pub fn ctrl(&mut self, sign: char) -> &mut Self {
        self.vim.press(&mut self.sheet, Key::ctrl(sign));
        self
    }

    pub fn selected(&self) -> Range<usize> {
        self.sheet.selection.clone()
    }
}

/// What becomes of `text` when `keys` are typed `at` a place.
#[track_caller]
pub fn check(text: &str, at: usize, keys: &str, expected: &str) {
    assert_eq!(Editor::at(text, at).press(keys).sheet.text, expected, "{keys:?} in {text:?}");
}

/// Where the cursor is after `keys`.
#[track_caller]
pub fn check_cursor(text: &str, at: usize, keys: &str, expected: usize) {
    assert_eq!(Editor::at(text, at).press(keys).selected(), expected..expected, "{keys:?} in {text:?}");
}
