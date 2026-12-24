//! Copying, pasting and dropping. What leaves the editor is always the source.
//!
//! Swift: paste and performDragOperation in MarkdownNSTextView.swift

use super::Editor;
use crate::{
    browser::files_of,
    notes::{editing::Change, rich},
};
use leptos::{ev, prelude::*};
use model::document::DocumentKind;
use rtf::Runs;
use std::ops::Range;

impl Editor {
    fn selected_text(self) -> String {
        self.document.text.with_untracked(|text| text[self.selection()].to_owned())
    }

    /// Whether anything was copied.
    pub(super) fn copy(self, event: &ev::ClipboardEvent) -> bool {
        let text = self.selected_text();
        event.prevent_default();
        if text.is_empty() {
            return false;
        }
        self.remember_look(&text, self.selection());
        event.clipboard_data().is_some_and(|data| {
            if self.is_rich() {
                let _ = data.set_data("text/html", &self.selected_html());
            }
            data.set_data("text/plain", &text).is_ok()
        })
    }

    pub(super) fn cut(self, event: &ev::ClipboardEvent) {
        if self.copy(event) {
            self.change(Change::insert(self.selection(), ""), false);
        }
    }

    pub(super) fn paste(self, event: &ev::ClipboardEvent) {
        event.prevent_default();
        let Some(data) = event.clipboard_data() else { return };
        let files = files_of(data.files());
        if !files.is_empty() {
            let folder = self.document.path.with_untracked(|note| self.settings(|settings| settings.pasted_into(note)));
            return self.insert_files(files, folder);
        }
        let text = data.get_data("text/plain").unwrap_or_default().replace("\r\n", "\n").replace('\r', "\n");
        if self.is_rich() && self.paste_rich(&data, &text) {
            return;
        }
        if text.is_empty() {
            return;
        }
        let label = self.selected_text();
        let is_link = self.document.kind == DocumentKind::Markdown && !label.is_empty() && is_address(&text);
        let text = if is_link { format!("[{label}](<{}>)", text.trim()) } else { text };
        self.change(Change::insert(self.selection(), &text), false);
        // A command that was pasted is meant as it is.
        self.completion.close();
    }

    fn selected_html(self) -> String {
        let fonts = self.document.app.fonts;
        let font = |style: &rtf::Style| fonts.rich_css(&style.font, style.bold, style.italic);
        let look = self.document.rich.runs.with_untracked(|runs| runs.slice(self.selection()));
        rich::to_html(&self.selected_text(), &look, font)
    }

    /// Takes over how the words look. `false` if nothing is known about that.
    fn paste_rich(self, data: &web_sys::DataTransfer, text: &str) -> bool {
        // Our own words come back exactly as they were.
        if rich::look_of(text).is_some() || !untrack(|| self.document.is_writable()) {
            return false;
        }
        let own = |kind: &str| data.get_data(kind).ok().filter(|data| !data.is_empty());
        let as_rtf = || rtf::read(&own("text/rtf")?).ok().map(|document| (document.text, document.runs));
        let as_html = || rich::from_html(&own("text/html")?, &self.look_here());
        let Some((text, look)) = as_rtf().or_else(as_html).filter(|(text, _)| !text.is_empty()) else { return false };
        self.rewrite(Change::insert(self.selection(), &text), Some(look), false);
        self.refresh();
        true
    }

    /// The source is dragged, not what it looks like.
    pub(super) fn drag_started(self, event: &ev::DragEvent) {
        // The button is not reported as released after this.
        self.press.set_value(None);
        let selection = self.selection();
        if let Some(data) = event.data_transfer().filter(|_| !selection.is_empty()) {
            let _ = data.set_data("text/plain", &self.selected_text());
            self.dragged.set_value(Some(selection));
        }
    }

    pub(super) fn dropped(self, event: &ev::DragEvent) {
        event.prevent_default();
        let Some(data) = event.data_transfer() else { return };
        let point = (event.client_x().into(), event.client_y().into());
        let at = self.position_at(point.0, point.1).unwrap_or_else(|| self.selection().end);
        let files = files_of(data.files());
        if !files.is_empty() {
            event.stop_propagation();
            self.select(at..at);
            let folder =
                self.document.path.with_untracked(|note| self.settings(|settings| settings.attachments_of(note)));
            return self.insert_files(files, folder);
        }
        let text = data.get_data("text/plain").unwrap_or_default();
        if text.is_empty() {
            return;
        }
        event.stop_propagation();
        let source = self.dragged.try_update_value(Option::take).flatten().filter(|_| !event.ctrl_key());
        match source {
            Some(source) if source.start <= at && at <= source.end => {}
            Some(source) => {
                let look =
                    self.is_rich().then(|| self.document.rich.runs.with_untracked(|runs| move_look(runs, &source, at)));
                let change = self.document.text.with_untracked(|all| move_text(all, source, at));
                match look {
                    Some(look) => {
                        self.rewrite(change, Some(look), false);
                        self.refresh();
                    }
                    None => self.apply(change),
                }
            }
            None => self.apply(Change { range: at..at, selection: at..at + text.len(), text }),
        }
        self.completion.close();
    }

    /// Puts files into the workspace and shows them in the note.
    fn insert_files(self, files: Vec<web_sys::File>, folder: String) {
        let note = self.document.path.get_untracked();
        self.document.app.upload(folder, files, move |paths| {
            let link = |path: &String| self.settings(|settings| settings.attachment_link(&note, path));
            let links = paths.iter().map(link).collect::<Vec<_>>().join("\n");
            if !links.is_empty() {
                self.edit(|_, selection| Change::insert(selection, &links));
                self.completion.close();
            }
        });
    }
}

/// One change that takes `source` out and puts it in at another place.
fn move_text(text: &str, source: Range<usize>, to: usize) -> Change {
    let moved = &text[source.clone()];
    if to < source.start {
        let between = &text[to..source.start];
        Change { range: to..source.end, text: format!("{moved}{between}"), selection: to..to + moved.len() }
    } else {
        let between = &text[source.end..to];
        let start = source.start + between.len();
        Change { range: source.start..to, text: format!("{between}{moved}"), selection: start..start + moved.len() }
    }
}

/// How the words of [`move_text`] look.
fn move_look(runs: &Runs, source: &Range<usize>, to: usize) -> Runs {
    let mut look = Runs::default();
    let parts = if to < source.start { [source.clone(), to..source.start] } else { [source.end..to, source.clone()] };
    parts.into_iter().for_each(|part| look.extend(&runs.slice(part)));
    look
}

fn is_address(text: &str) -> bool {
    let text = text.trim();
    let host = text.strip_prefix("https://").or_else(|| text.strip_prefix("http://"));
    host.is_some_and(|host| !host.is_empty() && !host.starts_with('/')) && !text.contains([' ', '\n', '\t', '<', '>'])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dragged_words_move_in_one_step() {
        let back = move_text("one two three", 4..8, 0);
        assert_eq!((back.apply("one two three").as_str(), back.selection), ("two one three", 0..4));
        let forth = move_text("one two three", 0..4, 8);
        assert_eq!((forth.apply("one two three").as_str(), forth.selection), ("two one three", 4..8));
    }

    #[test]
    fn only_whole_addresses_make_links() {
        assert!(is_address("https://example.org/a?b=c") && is_address(" http://a.b\n"));
        assert!(!is_address("see https://a.b") && !is_address("https://") && !is_address("ftp://a.b"));
    }
}
