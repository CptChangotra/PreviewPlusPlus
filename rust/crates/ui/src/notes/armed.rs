//! Formats for words that are yet to be selected.
//!
//! Without a selection, "Bold" waits: from then on, whatever is selected with the mouse becomes bold.
//!
//! Swift: MarkdownArmedFormat, triggerMarkdownFormat in WorkspaceSessionController+Markdown.swift

use super::{
    editing::{self, Change},
    editor::Editor,
};
use crate::browser::on_window_key;
use leptos::prelude::*;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Bold,
    Italic,
    InlineCode,
}

impl Format {
    const fn marker(self) -> &'static str {
        match self {
            Self::Bold => "**",
            Self::Italic => "*",
            Self::InlineCode => "`",
        }
    }

    const fn label(self) -> &'static str {
        match self {
            Self::Bold => "Bold",
            Self::Italic => "Italic",
            Self::InlineCode => "Inline Code",
        }
    }
}

impl Editor {
    /// Changes the selected words, or gets ready to change those that are selected next.
    pub fn format(self, format: Format) {
        let app = self.document.app;
        let label = format.label();
        if !self.selection().is_empty() {
            self.apply_format(format);
            self.armed.set(None);
            app.tell(format!("Applied {label}"));
        } else if self.armed.get_untracked() == Some(format) {
            self.armed.set(None);
            app.tell(format!("{label} disarmed"));
        } else {
            self.armed.set(Some(format));
            app.tell(format!("{label} armed — select any text to apply"));
        }
    }

    fn apply_format(self, format: Format) {
        self.edit(|text, selection| {
            let change = editing::toggle_around(text, selection, format.marker());
            // Behind the words, ready to go on.
            Change { selection: change.selection.end..change.selection.end, ..change }
        });
    }

    /// Words were selected with the mouse.
    pub fn use_armed_format(self) {
        if let Some(format) = self.armed.get_untracked().filter(|_| !self.selection().is_empty()) {
            self.apply_format(format);
        }
    }
}

#[component]
pub fn ArmedPill(editor: Editor) -> impl IntoView {
    view! {
        <Show when=move || editor.armed.get().is_some()>
            <Pill editor />
        </Show>
    }
}

#[component]
fn Pill(editor: Editor) -> impl IntoView {
    on_window_key(move |event| {
        if event.key() == "Escape" && !event.default_prevented() {
            event.prevent_default();
            editor.armed.set(None);
        }
    });
    let label = move || editor.armed.get().map(|format| format!("{} Armed — select text to apply", format.label()));
    view! {
        <div class="pill status-pill start armed-pill">
            <span>{label}</span>
            <button type="button" on:click=move |_| editor.armed.set(None)>"Done"</button>
        </div>
    }
}
