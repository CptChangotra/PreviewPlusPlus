//! A text field with coloured text.
//!
//! The browser's own text field does the editing, with all its keyboard, spelling and
//! undo support. Its letters are invisible. The coloured ones lie right below them.

use super::{
    completion::{Completion, CompletionList},
    document::NoteDocument,
    editing::{self, Change},
    math::{Math, SizePicker},
    offsets::{to_bytes, to_units},
};
use crate::browser;
use highlight::{Span, code, note, to_html_lines};
use leptos::{ev, html, prelude::*};
use model::document::DocumentKind;
use std::ops::Range;

/// Colouring longer texts on every keystroke would be felt.
const MAX_COLORED: usize = 400_000;
/// Where pasted pictures go.
const ATTACHMENTS: &str = "attachments";

/// Handles to one editor on the page.
#[derive(Clone, Copy)]
pub struct Editor {
    pub document: NoteDocument,
    pub field: NodeRef<html::Textarea>,
    /// The layer of coloured letters.
    pub layer: NodeRef<html::Div>,
    pub completion: Completion,
    pub math: Math,
    /// While the app itself types something.
    is_applying: StoredValue<bool>,
}

impl Editor {
    pub fn new(document: NoteDocument) -> Self {
        Self {
            document,
            field: NodeRef::new(),
            layer: NodeRef::new(),
            completion: Completion::new(),
            math: Math::new(document),
            is_applying: StoredValue::new(false),
        }
    }

    /// The selection in bytes.
    pub fn selection(self) -> Range<usize> {
        let Some(field) = self.field.get_untracked() else { return 0..0 };
        let position = |units: Result<Option<u32>, _>| units.ok().flatten().unwrap_or(0);
        let (start, end) = (position(field.selection_start()), position(field.selection_end()));
        self.document.text.with_untracked(|text| to_bytes(text, start)..to_bytes(text, end))
    }

    /// Goes through the browser, so that its undo covers the change.
    pub fn apply(self, change: Change) {
        self.focus();
        self.select(change.range);
        self.is_applying.set_value(true);
        browser::type_text(&change.text);
        self.is_applying.set_value(false);
        self.select(change.selection);
    }

    pub fn focus(self) {
        if let Some(field) = self.field.get_untracked() {
            let _ = field.focus();
        }
    }

    pub fn select(self, range: Range<usize>) {
        let Some(field) = self.field.get_untracked() else { return };
        self.document.text.with_untracked(|text| {
            let limit = |position: usize| to_units(text, position.min(text.len()));
            let _ = field.set_selection_range(limit(range.start), limit(range.end));
        });
        self.moved();
    }

    /// Selects a place in the text and scrolls to it.
    pub fn show(self, range: Range<usize>) {
        let line = self.document.text.with_untracked(|text| text[..range.start.min(text.len())].matches('\n').count());
        self.go_to_line(line);
        self.select(range);
    }

    /// Called whenever the cursor may be somewhere else.
    fn moved(self) {
        let cursor = Some(self.selection().end);
        if self.document.cursor.get_untracked() != cursor {
            self.document.cursor.set(cursor);
        }
    }

    /// Applies one of the functions in [`editing`] to the current text and selection.
    pub fn edit(self, make: impl FnOnce(&str, Range<usize>) -> Change) {
        let selection = self.selection();
        let change = self.document.text.with_untracked(|text| make(text, selection));
        self.apply(change);
    }

    pub fn go_to_line(self, line: usize) {
        let Some(field) = self.field.get_untracked() else { return };
        let start = self.document.text.with_untracked(|text| to_units(text, super::offsets::start_of_line(text, line)));
        let _ = field.focus();
        let _ = field.set_selection_range(start, start);
        if let Some(row) = self.layer.get_untracked().and_then(|layer| layer.children().item(line as u32)) {
            let centered = web_sys::ScrollIntoViewOptions::new();
            centered.set_block(web_sys::ScrollLogicalPosition::Center);
            row.scroll_into_view_with_scroll_into_view_options(&centered);
        }
    }

    fn key(self, event: &ev::KeyboardEvent) -> bool {
        if self.completion.key(self, event) {
            return true;
        }
        let ctrl = event.ctrl_key() || event.meta_key();
        let is_note = self.document.kind == DocumentKind::Markdown;
        if is_note && self.formula_key(event) {
            return true;
        }
        match event.key().to_lowercase().as_str() {
            "tab" if !ctrl && !event.alt_key() => {
                let is_back = event.shift_key();
                self.edit(|text, selection| editing::indent(text, selection, is_back));
            }
            "enter" if is_note && !ctrl && !event.shift_key() => {
                let selection = self.selection();
                let next = self.document.text.with_untracked(|text| editing::continue_list(text, selection.end));
                match next.filter(|_| selection.is_empty()) {
                    Some(change) => self.apply(change),
                    None => return false,
                }
            }
            "b" if is_note && ctrl => self.edit(|text, selection| editing::toggle_around(text, selection, "**")),
            "i" if is_note && ctrl => self.edit(|text, selection| editing::toggle_around(text, selection, "*")),
            "k" if is_note && ctrl => self.edit(editing::link),
            _ => return false,
        }
        true
    }

    /// Puts files into the workspace and shows them in the note.
    fn insert_files(self, files: Vec<web_sys::File>) {
        self.document.app.upload(ATTACHMENTS.to_owned(), files, move |paths| {
            let links = paths.iter().map(|path| format!("![[{path}]]")).collect::<Vec<_>>().join("\n");
            if !links.is_empty() {
                self.edit(|_, selection| Change::insert(selection, &links));
            }
        });
    }
}

fn files_in(data: Option<web_sys::DataTransfer>) -> Vec<web_sys::File> {
    let Some(files) = data.and_then(|data| data.files()) else { return Vec::new() };
    (0..files.length()).filter_map(|index| files.get(index)).collect()
}

fn colors(kind: DocumentKind, text: &str) -> Vec<Span> {
    match kind {
        _ if text.len() > MAX_COLORED => Vec::new(),
        DocumentKind::Markdown => note::spans(text),
        DocumentKind::Json => code::spans("json", text),
        _ => Vec::new(),
    }
}

#[component]
pub fn EditorView(editor: Editor) -> impl IntoView {
    let document = editor.document;
    let app = document.app;
    // The field is only written to when the text comes from somewhere else. Anything more would move the cursor.
    Effect::new(move || {
        let times_loaded = document.replaced.get();
        if let Some(field) = editor.field.get() {
            document.text.with_untracked(|text| field.set_value(text));
            // An empty note was opened to be written.
            if times_loaded == 1 && document.text.with_untracked(String::is_empty) {
                let _ = field.focus();
            }
        }
    });
    let colored = move || {
        document.text.with(|text| {
            let lines = editor.math.marks.with(|marks| to_html_lines(text, &colors(document.kind, text), marks));
            lines.into_iter().map(|line| format!("<div class=\"line\">{line}</div>")).collect::<String>()
        })
    };
    let on_input = move |event| {
        document.typed(event_target_value(&event));
        editor.math.typed();
        editor.moved();
        editor.completion.look(editor);
    };
    let on_before_input = move |event: web_sys::InputEvent| {
        let is_typed = event.input_type() == "insertText" && !editor.is_applying.get_value();
        if is_typed
            && document.kind == DocumentKind::Markdown
            && editor.formula_input(&event.data().unwrap_or_default())
        {
            event.prevent_default();
        }
    };
    let on_paste = move |event: ev::ClipboardEvent| {
        let files = files_in(event.clipboard_data());
        if !files.is_empty() {
            event.prevent_default();
            editor.insert_files(files);
        }
    };
    let on_drop = move |event: ev::DragEvent| {
        let files = files_in(event.data_transfer());
        if !files.is_empty() {
            event.prevent_default();
            event.stop_propagation();
            editor.insert_files(files);
        }
    };
    view! {
        <div
            class="editor-sheet"
            class:numbered=move || app.settings.with(|settings| settings.line_numbers)
            style:font-size=move || app.settings.with(|settings| format!("{}px", settings.editor_font_size))
        >
            <div class="editor-colors" aria-hidden="true" node_ref=editor.layer inner_html=colored></div>
            <textarea
                class="editor-field"
                aria-label="Text"
                spellcheck=(document.kind == DocumentKind::Markdown).to_string()
                autocapitalize="off"
                node_ref=editor.field
                on:beforeinput=on_before_input
                on:input=on_input
                on:keydown=move |event| if editor.key(&event) { event.prevent_default() }
                on:keyup=move |_| editor.moved()
                on:focus=move |_| editor.moved()
                on:click=move |_| {
                    editor.moved();
                    editor.completion.look_after_click(editor);
                }
                on:blur=move |_| {
                    editor.completion.close();
                    document.cursor.set(None);
                }
                on:paste=on_paste
                on:drop=on_drop
            ></textarea>
        </div>
        <CompletionList editor />
        <SizePicker editor />
    }
}
