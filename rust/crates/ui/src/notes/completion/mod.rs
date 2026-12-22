//! The list of suggestions next to the cursor.
//!
//! `suggest` decides what is offered, `list` shows it.

mod list;
mod suggest;

pub use list::CompletionList;

use super::{
    editor::Editor,
    math::Sizing,
    offsets::{line_start, to_units},
    typing::{Typing, typing},
};
use leptos::{ev, prelude::*};
use model::document::DocumentKind;
use suggest::{Action, Suggestion, blocks, formulas, links, words};
use wasm_bindgen::prelude::*;

#[wasm_bindgen(module = "/js/caret.js")]
extern "C" {
    #[wasm_bindgen(js_name = caretPosition)]
    fn caret_position(layer: &web_sys::HtmlElement, line: u32, column: u32) -> Vec<f64>;
}

#[derive(Clone, Copy)]
pub struct Completion {
    suggestions: RwSignal<Vec<Suggestion>>,
    /// `None` when Enter and Tab should do what they always do.
    selected: RwSignal<Option<usize>>,
    /// Where the list appears, in window coordinates.
    position: RwSignal<(f64, f64)>,
}

impl Completion {
    pub fn new() -> Self {
        Self {
            suggestions: RwSignal::new(Vec::new()),
            selected: RwSignal::new(None),
            position: RwSignal::new((0.0, 0.0)),
        }
    }

    pub fn close(self) {
        if self.suggestions.with_untracked(|suggestions| !suggestions.is_empty()) {
            self.suggestions.set(Vec::new());
        }
    }

    /// A click into an unfinished link goes on with it. Formulas would only be in the way.
    pub fn look_after_click(self, editor: Editor) {
        let cursor = editor.selection().start;
        let is_link =
            editor.document.text.with_untracked(|text| matches!(typing(text, cursor), Some(Typing::Link { .. })));
        if is_link { self.look(editor) } else { self.close() }
    }

    /// Looks at what is being typed and offers to finish it.
    pub fn look(self, editor: Editor) {
        let selection = editor.selection();
        let is_note = editor.document.kind == DocumentKind::Markdown;
        if !is_note || !selection.is_empty() {
            return self.close();
        }
        let cursor = selection.start;
        // Words can be meant as they are. All others were started to find something.
        let mut selected = Some(0);
        let suggestions = editor.document.text.with_untracked(|text| match typing(text, cursor) {
            Some(Typing::Link { from, query }) => {
                let is_closed = text[cursor..].starts_with("]]");
                let range = from..if is_closed { cursor + 2 } else { cursor };
                editor.document.app.tree.with_untracked(|tree| links(tree, &query, range))
            }
            Some(Typing::Block { from, query }) => {
                let mut found = blocks(&query, from..cursor);
                found.extend(formulas(&query, from..cursor));
                found
            }
            Some(Typing::Formula { from, query }) => formulas(&query, from..cursor),
            Some(Typing::Word { from, query }) => {
                let (found, is_exact) = words(&query, from..cursor);
                selected = is_exact.then_some(0);
                found
            }
            None => Vec::new(),
        });
        if suggestions.is_empty() {
            return self.close();
        }
        self.position.set(position_of(editor, cursor));
        self.selected.set(selected);
        self.suggestions.set(suggestions);
    }

    /// Whether the key was meant for the list.
    pub fn key(self, editor: Editor, event: &ev::KeyboardEvent) -> bool {
        let count = self.suggestions.with_untracked(Vec::len);
        if count == 0 {
            return false;
        }
        match (event.key().as_str(), self.selected.get_untracked()) {
            ("ArrowDown", selected) => self.selected.set(Some(selected.map_or(0, |index| (index + 1) % count))),
            ("ArrowUp", selected) => self.selected.set(Some((selected.unwrap_or(0) + count - 1) % count)),
            ("Enter" | "Tab", Some(index)) => self.choose(editor, index),
            ("Enter" | "Tab", None) => {
                self.close();
                return false;
            }
            ("Escape", _) => {
                event.stop_propagation();
                self.close();
            }
            _ => return false,
        }
        true
    }

    fn choose(self, editor: Editor, index: usize) {
        let chosen = self.suggestions.with_untracked(|suggestions| suggestions.get(index).cloned());
        let (x, y) = self.position.get_untracked();
        self.close();
        match chosen.map(|chosen| chosen.action) {
            Some(Action::Change(change)) => editor.apply(change),
            Some(Action::Formula { template, query }) => editor.insert_formula(&template, Some(query)),
            Some(Action::Table { environment, query }) => {
                editor.math.sizing.set(Some(Sizing { environment, query: Some(query), position: (x, y + 4.0) }));
            }
            None => {}
        }
        // Applying it was a keystroke like any other and may have opened the list again.
        self.close();
    }
}

fn position_of(editor: Editor, cursor: usize) -> (f64, f64) {
    let Some(layer) = editor.layer.get_untracked() else { return (0.0, 0.0) };
    let (line, column) = editor.document.text.with_untracked(|text| {
        let start = line_start(text, cursor);
        (text[..start].matches('\n').count() as u32, to_units(&text[start..], cursor - start))
    });
    match caret_position(&layer, line, column)[..] {
        [x, y] => (x, y),
        _ => (0.0, 0.0),
    }
}
