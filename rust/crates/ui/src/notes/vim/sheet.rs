//! The note as the commands see it.

use crate::{
    browser,
    notes::{editing::Change, editor::Editor},
};
use leptos::prelude::*;
use std::{
    cell::{Cell, RefCell},
    ops::Range,
};
use vim::{Page, Search};

/// Lines are a little higher than their letters.
const LINE_HEIGHT: f64 = 1.55;

pub struct Sheet {
    editor: Editor,
    text: String,
    /// Whether the page does not show yet what was done. One command may do several things.
    is_behind: Cell<bool>,
    /// What was searched for, and whether that is the next match of the same search.
    pub searches: RefCell<Vec<(Search, bool)>>,
}

impl Sheet {
    pub fn of(editor: Editor) -> Self {
        let text = editor.document.text.get_untracked();
        Self { editor, text, is_behind: Cell::new(false), searches: RefCell::default() }
    }

    pub fn show(&self) {
        if self.is_behind.replace(false) {
            self.editor.refresh();
        }
    }

    fn reread(&mut self) {
        self.text = self.editor.document.text.get_untracked();
        self.is_behind.set(false);
    }
}

impl Page for Sheet {
    fn text(&self) -> &str {
        &self.text
    }

    fn selection(&self) -> Range<usize> {
        self.editor.selection()
    }

    fn select(&mut self, range: Range<usize>, cursor: usize) {
        self.editor.put_cursor(range, cursor);
        self.is_behind.set(true);
    }

    fn is_writable(&self) -> bool {
        untrack(|| self.editor.document.is_writable())
    }

    fn replace(&mut self, range: Range<usize>, text: &str, cursor: usize) {
        self.editor.make_unseen(Change { range, text: text.to_owned(), selection: cursor..cursor }, false);
        self.reread();
        self.is_behind.set(true);
    }

    fn new_line(&mut self) {
        self.show();
        self.editor.new_line();
        self.reread();
    }

    fn undo(&mut self) {
        self.editor.undo();
        self.reread();
    }

    fn redo(&mut self) {
        self.editor.redo();
        self.reread();
    }

    fn copy(&mut self, text: &str, range: Range<usize>) {
        self.editor.remember_look(text, range);
        browser::copy_text(text);
    }

    fn lines_on_screen(&self) -> f64 {
        let size = self.editor.document.app.settings.with_untracked(|settings| settings.notes.size);
        self.editor.height() / (f64::from(size) * LINE_HEIGHT)
    }

    fn beside(&self, from: usize, is_down: bool) -> usize {
        self.show();
        self.editor.row_beside(from, is_down)
    }

    fn find(&mut self, search: Search) {
        self.searches.borrow_mut().push((search, false));
    }

    fn find_next(&mut self, search: Search) {
        self.searches.borrow_mut().push((search, true));
    }

    fn after_signs(&self, place: usize) -> usize {
        self.show();
        self.editor.after_signs(place)
    }

    fn end_of_typed(&self, start: usize, end: usize) -> usize {
        self.editor.end_of_formula(start, end)
    }

    fn refuse(&mut self) {
        let document = self.editor.document;
        // The indented text only shows what is in the file, which itself can be edited.
        if untrack(|| document.json.is_spread()) {
            document.show_json(false);
        } else {
            document.app.tell("This text can only be read.");
        }
    }
}
