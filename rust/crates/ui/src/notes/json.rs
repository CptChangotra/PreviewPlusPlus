//! JSON is shown neatly indented, without a change to the file. "Raw" shows the file as it is written,
//! and there it can be edited.
//!
//! Swift: PlainTextWorkspaceView in PlainTextDocumentView.swift

use super::{document::NoteDocument, editor::Editor, format};
use crate::widgets::{Glyph, Icon};
use leptos::prelude::*;
use model::document::DocumentKind;

#[derive(Clone, Copy)]
pub struct Json {
    /// The file. The text of the document is what is shown of it.
    pub raw: RwSignal<String>,
    /// The same, indented, or what is wrong with it.
    indented: Memo<Result<String, String>>,
    wants_spread: RwSignal<bool>,
}

impl Json {
    pub fn new(kind: DocumentKind) -> Self {
        let raw = RwSignal::new(String::new());
        let indented =
            Memo::new(
                move |_| {
                    if kind == DocumentKind::Json { raw.with(|raw| format::json(raw)) } else { Err(String::new()) }
                },
            );
        Self { raw, indented, wants_spread: RwSignal::new(true) }
    }

    /// Whether the indented text is shown.
    pub fn is_spread(self) -> bool {
        self.wants_spread.get() && self.indented.with(Result::is_ok)
    }

    /// Takes in a file and returns what is to be shown.
    pub fn read(self, file: String) -> String {
        self.raw.set(file);
        untrack(|| self.shown())
    }

    fn shown(self) -> String {
        match self.indented.get() {
            Ok(indented) if self.wants_spread.get() => indented,
            _ => self.raw.get(),
        }
    }
}

impl NoteDocument {
    /// "Formatted" or "Raw"
    pub fn show_json(self, is_spread: bool) {
        self.json.wants_spread.set(is_spread);
        self.text.set(untrack(|| self.json.shown()));
        self.replaced.update(|count| *count += 1);
    }

    /// "Format File". Returns whether that was possible.
    pub fn format_json(self) -> Result<(), String> {
        let indented = self.json.indented.get_untracked()?;
        if self.json.raw.with_untracked(|raw| *raw != indented) {
            self.json.raw.set(indented);
            self.changed();
        }
        Ok(())
    }
}

/// In the lower left corner.
#[component]
pub fn JsonButtons(editor: Editor) -> impl IntoView {
    let document = editor.document;
    let json = document.json;
    let is_spread = Memo::new(move |_| json.is_spread());
    let problem = Memo::new(move |_| json.indented.with(|indented| indented.as_ref().err().cloned()));
    let is_done = Memo::new(move |_| json.indented.with(|indented| json.raw.with(|raw| indented.as_ref() == Ok(raw))));
    let help =
        move || if is_spread.get() { "Show and edit the file as written" } else { "Show the file neatly indented" };
    view! {
        <div class="json-buttons">
            <button
                type="button"
                class="pill"
                title=help
                disabled=move || problem.get().is_some()
                on:click=move |_| document.show_json(!is_spread.get_untracked())
            >
                {move || if is_spread.get() {
                    view! { <Icon glyph=Glyph::TextLines small=true />"Raw" }
                } else {
                    view! { <Icon glyph=Glyph::ListIndent small=true />"Formatted" }
                }}
            </button>
            <button
                type="button"
                class="pill"
                title="Format JSON file in place (Ctrl+Alt+Shift+F)"
                disabled=move || problem.get().is_some() || is_done.get()
                on:click=move |_| editor.auto_format()
            >
                <Icon glyph=Glyph::Braces small=true />
                "Format File"
            </button>
            {move || problem.get().map(|problem| view! {
                <span class="pill json-problem" title=problem.clone()>
                    <Icon glyph=Glyph::Warning small=true />
                    <span>{problem.clone()}</span>
                </span>
            })}
        </div>
    }
}
