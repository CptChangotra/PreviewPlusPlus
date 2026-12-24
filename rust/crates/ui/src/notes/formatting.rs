//! What the menus do to a note.

use super::{
    editing::{self, Change},
    editor::Editor,
    format,
};
use leptos::prelude::*;
use model::document::DocumentKind;

const TABLE: &str = "\n| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n";

impl Editor {
    pub fn checklist(self) {
        self.edit(|text, selection| editing::toggle_prefix(text, selection.start, "- [ ] "));
    }

    pub fn code_block(self) {
        self.armed.set(None);
        self.edit(editing::fence);
    }

    pub fn table(self) {
        self.edit(|_, selection| Change::insert(selection, TABLE));
    }

    pub fn link(self) {
        self.edit(editing::link);
    }

    /// Tidies up the whole text.
    pub fn auto_format(self) {
        let app = self.document.app;
        let text = self.document.text.get_untracked();
        let (formatted, name) = if self.document.kind == DocumentKind::Json {
            if untrack(|| self.document.json.is_spread()) {
                // It looks like that already, only the file does not.
                let raw = self.document.written();
                if self.document.format_json().is_ok() {
                    let change = Change { range: 0..raw.len(), text: self.document.written(), selection: 0..0 };
                    self.record(&raw, &change);
                    app.tell("Formatted JSON");
                }
                return;
            }
            match format::json(&text) {
                Ok(formatted) => (formatted, "JSON"),
                Err(problem) => return app.fail(format!("Invalid JSON: {problem}")),
            }
        } else {
            (format::markdown(&text), "Markdown")
        };
        if formatted != text {
            let cursor = self.selection().start.min(formatted.len());
            let cursor = formatted.floor_char_boundary(cursor);
            self.apply(Change { range: 0..text.len(), text: formatted, selection: cursor..cursor });
        }
        app.tell(format!("Formatted {name}"));
    }
}
