//! What is typed.
//!
//! The browser only says what it was about to do. The text is changed here, and drawn from that.
//!
//! Swift: doCommandBy and shouldChangeTextIn in MarkdownEditorCoordinator.swift

use super::{Editor, history::History};
use crate::notes::{
    editing::{self, Change, ItemKey},
    offsets::{line_end, line_start, to_bytes},
    pairs,
};
use latex::formula_at;
use leptos::{ev, prelude::*};
use model::document::DocumentKind;
use wasm_bindgen::prelude::*;

#[wasm_bindgen(module = "/js/editor.js")]
extern "C" {
    /// How many units of a line belong to the letter or word at its end, or at its start.
    #[wasm_bindgen(js_name = lengthOfStep)]
    fn length_of_step(line: &str, is_word: bool, is_forward: bool) -> u32;
}

/// How much one key deletes.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Step {
    Letter,
    Word,
    Line,
}

impl Editor {
    fn is_note(self) -> bool {
        self.document.kind == DocumentKind::Markdown
    }

    /// Whether the key was handled here.
    pub(super) fn key(self, event: &ev::KeyboardEvent) -> bool {
        if event.is_composing() {
            return false;
        }
        // With keys in quick succession, the browser has not said yet where the last one led.
        self.selection_changed();
        if self.vim_key(event) {
            return true;
        }
        if self.completion.key(self, event) {
            return true;
        }
        let ctrl = event.ctrl_key() || event.meta_key();
        if !event.alt_key() && ctrl {
            return match (event.key().to_lowercase().as_str(), event.shift_key()) {
                ("z", false) => {
                    self.undo();
                    true
                }
                ("z", true) | ("y", false) => {
                    self.redo();
                    true
                }
                ("a", false) => {
                    let end = self.document.text.with_untracked(String::len);
                    self.selected.set_value((0..end).into());
                    self.moved();
                    self.draw();
                    true
                }
                _ => false,
            };
        }
        match event.key().as_str() {
            _ if event.alt_key() || ctrl => false,
            "Tab" => {
                self.tab(event);
                true
            }
            "ArrowDown" => self.go_beside(true, true, event.shift_key()),
            "ArrowUp" => self.go_beside(false, true, event.shift_key()),
            "ArrowRight" => self.go_beside(true, false, event.shift_key()),
            "ArrowLeft" => self.go_beside(false, false, event.shift_key()),
            _ => false,
        }
    }

    fn go_beside(self, is_down: bool, is_vertical: bool, is_selecting: bool) -> bool {
        let selected = self.selected.get_value();
        if !is_selecting && selected.anchor != selected.focus {
            return false;
        }
        let Some(focus) = self.beside(is_down, is_vertical) else { return false };
        self.selected.update_value(|selected| {
            selected.focus = focus;
            if !is_selecting {
                selected.anchor = focus;
            }
        });
        self.history.update_untracked(History::pause);
        self.moved();
        self.draw();
        self.reveal();
        true
    }

    fn tab(self, event: &ev::KeyboardEvent) {
        if self.is_note() && self.formula_key(event) {
            return;
        }
        let selection = self.selection();
        let key = if event.shift_key() { ItemKey::BackTab } else { ItemKey::Tab };
        if selection.is_empty() && self.shift_item(key) {
            return;
        }
        self.edit(|text, selection| editing::indent(text, selection, event.shift_key()));
    }

    /// Whether the cursor is in a list.
    fn shift_item(self, key: ItemKey) -> bool {
        let cursor = self.selection().start;
        if !self.is_note() || self.note.with_untracked(|note| note.is_code(cursor)) {
            return false;
        }
        let change = self.document.text.with_untracked(|text| editing::shift_item(text, cursor, key));
        let is_item = change.is_some();
        if let Some(change) = change {
            self.apply(change);
        }
        is_item
    }

    /// Everything that writes or deletes, also from the keyboard of a phone or the menu for a misspelt word.
    pub(super) fn before_input(self, event: &web_sys::InputEvent) {
        let kind = event.input_type();
        if self.is_composing.get_value() || kind.contains("Composition") {
            return;
        }
        event.prevent_default();
        self.selection_changed();
        let data = || event.data().or_else(|| event.data_transfer()?.get_data("text/plain").ok()).unwrap_or_default();
        if self.takes_commands() {
            match kind.as_str() {
                "insertText" => return self.vim_type(&data()),
                "insertParagraph" | "insertLineBreak" => return self.vim_type("\n"),
                "deleteContentBackward" => return self.vim_type("\u{8}"),
                _ => {}
            }
        }
        match kind.as_str() {
            "insertText" => self.write(&data()),
            "insertReplacementText" => {
                let range = self.replaced_range(event).unwrap_or_else(|| self.selection());
                self.change(Change::insert(range, &data()), false);
            }
            "insertParagraph" => self.new_line(),
            "insertLineBreak" => self.write_plainly("\n"),
            "deleteContentBackward" | "deleteContent" => self.delete(Step::Letter, false),
            "deleteContentForward" => self.delete(Step::Letter, true),
            "deleteWordBackward" => self.delete(Step::Word, false),
            "deleteWordForward" => self.delete(Step::Word, true),
            "deleteSoftLineBackward" | "deleteHardLineBackward" => self.delete(Step::Line, false),
            "deleteSoftLineForward" | "deleteHardLineForward" => self.delete(Step::Line, true),
            "historyUndo" => self.undo(),
            "historyRedo" => self.redo(),
            // The clipboard has its own events, and bold and italic have their commands.
            _ => {}
        }
    }

    /// Writes `text` as if it had been typed.
    pub fn write(self, text: &str) {
        if text == "\n" {
            return self.new_line();
        }
        if self.is_note() {
            if self.formula_input(text) {
                return self.completion.look(self);
            }
            let selection = self.selection();
            let cursor = selection.start;
            let change = selection.is_empty().then(|| {
                let with_stars = !self.note.with_untracked(|note| note.is_code(cursor));
                self.document.text.with_untracked(|note| {
                    pairs::typed(note, cursor, text, with_stars && formula_at(note, cursor).is_none())
                })
            });
            if let Some(change) = change.flatten() {
                return self.change(change, true);
            }
        }
        self.write_plainly(text);
    }

    fn write_plainly(self, text: &str) {
        self.change(Change::insert(self.selection(), text), true);
    }

    pub fn new_line(self) {
        let selection = self.selection();
        let is_code = !self.is_note() || self.note.with_untracked(|note| note.is_code(selection.start));
        let next = (selection.is_empty() && !is_code)
            .then(|| self.document.text.with_untracked(|text| editing::continue_list(text, selection.start)))
            .flatten();
        match next {
            Some(change) => self.change(change, false),
            None => self.write_plainly("\n"),
        }
    }

    fn delete(self, step: Step, is_forward: bool) {
        let selection = self.selection();
        if !selection.is_empty() {
            return self.change(Change::insert(selection, ""), false);
        }
        if !is_forward && step == Step::Letter && self.shift_item(ItemKey::Backspace) {
            return;
        }
        let cursor = selection.start;
        let range = self.document.text.with_untracked(|text| {
            let line = if is_forward { cursor..line_end(text, cursor) } else { line_start(text, cursor)..cursor };
            if line.is_empty() {
                // The line break goes, and the lines become one.
                return if is_forward {
                    cursor..(cursor + 1).min(text.len())
                } else {
                    cursor.saturating_sub(1)..cursor
                };
            }
            let line_text = &text[line.clone()];
            if step == Step::Line {
                return line;
            }
            let length = length_of_step(line_text, step == Step::Word, is_forward);
            if is_forward {
                cursor..cursor + to_bytes(line_text, length)
            } else {
                line.start + to_bytes(line_text, crate::notes::offsets::to_units(line_text, line_text.len()) - length)
                    ..cursor
            }
        });
        if !range.is_empty() {
            self.change(Change::insert(range, ""), step == Step::Letter);
        }
    }

    /// The browser now puts a letter together in the page itself.
    pub(super) fn composition_started(self) {
        self.is_composing.set_value(true);
        self.completion.close();
    }

    pub(super) fn composition_ended(self, text: &str) {
        self.is_composing.set_value(false);
        self.forget_page();
        if text.is_empty() {
            self.draw();
        } else if self.takes_commands() {
            // A key such as `^`, which other keyboards put together with the next one.
            self.draw();
            self.vim_type(text);
        } else {
            self.write(text);
        }
    }
}
