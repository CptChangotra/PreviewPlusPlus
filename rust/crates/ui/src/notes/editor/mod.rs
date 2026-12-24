//! Where a note is written.
//!
//! The browser moves the cursor and says what is typed. What the text then is, and how it looks, is
//! decided here: `live` draws every line, and `page` puts on the page what has changed.
//!
//! * `page` knows what is on the page and turns places there into positions in the text.
//! * `keyboard` and `pointer` take what the user does, `clipboard` what comes from elsewhere.
//! * `history` is behind undo and redo.
//! * `blocks` fetches boxes and pictures, which only the server can draw.
//!
//! Swift: MarkdownEditorCoordinator.swift, MarkdownNSTextView.swift

mod blocks;
mod clipboard;
mod history;
mod keyboard;
mod page;
mod pointer;
mod view;

pub use pointer::show_copied;
pub use view::EditorView;

use super::{
    armed::Format,
    completion::Completion,
    document::NoteDocument,
    editing::{self, Change},
    embeds::Embeds,
    math::Math,
    offsets::start_of_line,
    rich,
    vim::VimKeys,
};
use crate::{browser, find::Find};
use blocks::Blocks;
use history::{History, Rewrite};
use leptos::{html, prelude::*};
use live::Note;
use model::settings::NoteSettings;
use page::Shown;
use pointer::Press;
use rtf::Runs;
use std::{ops::Range, sync::Arc};

/// Handles to one editor on the page.
#[derive(Clone, Copy)]
pub struct Editor {
    pub document: NoteDocument,
    /// Holds one element for every line.
    host: NodeRef<html::Div>,
    /// What the note looks like, for reading it.
    pub page: NodeRef<html::Article>,
    pub completion: Completion,
    pub math: Math,
    pub vim: VimKeys,
    pub find: Find,
    /// Where the words are that were searched for.
    pub matches: RwSignal<Vec<Range<usize>>>,
    selected: StoredValue<Selected>,
    /// What the browser says about the selection after it was put on the page.
    written: StoredValue<Option<Selected>>,
    shown: StoredValue<Shown>,
    history: RwSignal<History>,
    blocks: Blocks,
    pub embeds: Embeds,
    /// What the next selection becomes.
    pub armed: RwSignal<Option<Format>>,
    /// The text, read as Markdown.
    note: Memo<Arc<Note>>,
    /// What is being dragged out of the text.
    dragged: StoredValue<Option<Range<usize>>>,
    /// While the browser puts a letter together, such as `´` and `e`.
    is_composing: StoredValue<bool>,
    /// Changes when the text has been scrolled.
    pub scrolls: RwSignal<u32>,
    /// While a mouse button is down.
    press: StoredValue<Option<Press>>,
}

/// A selection knows which of its ends moves.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct Selected {
    anchor: usize,
    focus: usize,
}

impl Selected {
    fn range(self) -> Range<usize> {
        self.anchor.min(self.focus)..self.anchor.max(self.focus)
    }
}

impl From<Range<usize>> for Selected {
    fn from(range: Range<usize>) -> Self {
        Self { anchor: range.start, focus: range.end }
    }
}

impl Editor {
    pub fn new(document: NoteDocument) -> Self {
        Self {
            document,
            host: NodeRef::new(),
            page: NodeRef::new(),
            completion: Completion::new(),
            math: Math::new(document),
            vim: VimKeys::new(),
            find: Find::new(document.app),
            matches: RwSignal::new(Vec::new()),
            selected: StoredValue::default(),
            written: StoredValue::new(None),
            shown: StoredValue::default(),
            history: RwSignal::default(),
            blocks: Blocks::new(document),
            embeds: Embeds::new(),
            armed: RwSignal::new(None),
            note: Self::keep_note(document),
            dragged: StoredValue::new(None),
            is_composing: StoredValue::new(false),
            scrolls: RwSignal::new(0),
            press: StoredValue::new(None),
        }
    }

    /// The selection in bytes.
    pub fn selection(self) -> Range<usize> {
        let range = self.selected.get_value().range();
        // The text may have been replaced since.
        self.document
            .text
            .with_untracked(|text| text.floor_char_boundary(range.start)..text.floor_char_boundary(range.end))
    }

    /// Changes the text, in one step for undo.
    pub fn apply(self, change: Change) {
        self.change(change, false);
        self.focus();
    }

    /// `is_typed` joins it with what was typed right before.
    fn change(self, change: Change, is_typed: bool) {
        if untrack(|| self.document.is_writable()) {
            self.make(change, is_typed);
            self.completion.look(self);
        }
    }

    /// Ticks a task or takes the tick away, also in a note that is only being read.
    pub fn toggle_task(self, line: usize) {
        let change = self.document.text.with_untracked(|text| editing::toggle_task(text, line));
        if let Some(change) = change {
            self.make(Change { selection: self.selection(), ..change }, false);
        }
    }

    fn make(self, change: Change, is_typed: bool) {
        self.make_unseen(change, is_typed);
        self.refresh();
    }

    /// The page does not show the change yet.
    pub fn make_unseen(self, change: Change, is_typed: bool) {
        if !self.is_rich() {
            return self.rewrite(change, None, is_typed);
        }
        let known = if is_typed { None } else { rich::look_of(&change.text) };
        let (change, look) = self.document.text.with_untracked(|text| match known {
            Some(look) => (change, look),
            None => {
                let change = rich::trimmed(change, text);
                let look = self.document.rich.look_of(text, &change);
                (change, look)
            }
        });
        self.rewrite(change, Some(look), is_typed);
    }

    /// Changes the text, and in rich text also how it looks.
    pub fn rewrite(self, change: Change, look: Option<Runs>, is_typed: bool) {
        let before = self.selection();
        let mut text = self.document.text.get_untracked();
        let looks = look.map(|look| (self.document.rich.replace(change.range.clone(), &look), look));
        self.history.update(|history| history.record(&text, &change, looks, before, is_typed));
        text.replace_range(change.range, &change.text);
        self.put(text, change.selection);
    }

    /// Remembers a change that was made elsewhere, so that it can be undone.
    pub fn record(self, text: &str, change: &Change) {
        self.history.update(|history| history.record(text, change, None, change.selection.clone(), false));
    }

    /// Words are being copied, and may come back.
    pub fn remember_look(self, copied: &str, range: Range<usize>) {
        if self.is_rich() {
            let mut look = self.document.rich.runs.with_untracked(|runs| runs.slice(range));
            let missing = copied.len().saturating_sub(look.len());
            let last = look.at(look.len().saturating_sub(1)).cloned();
            look.push(missing, last.unwrap_or_default());
            rich::remember(copied, look);
        }
    }

    fn put(self, text: String, selection: Range<usize>) {
        self.document.typed(text);
        self.math.typed();
        self.selected.set_value(selection.into());
    }

    /// Shows the text and the cursor as they are now.
    pub fn refresh(self) {
        self.moved();
        self.draw();
        self.reveal();
    }

    /// The `cursor` is the end of the selection that moves. The page does not show it yet.
    pub fn put_cursor(self, range: Range<usize>, cursor: usize) {
        let anchor = if cursor == range.start { range.end } else { range.start };
        self.selected.set_value(Selected { anchor, focus: cursor });
        self.document.rich.moved();
        self.history.update_untracked(History::pause);
    }

    pub fn undo(self) {
        self.step(History::undo);
    }

    pub fn redo(self) {
        self.step(History::redo);
    }

    fn step(self, step: fn(&mut History) -> Option<Rewrite>) {
        if !untrack(|| self.document.is_writable()) {
            return;
        }
        let Some((change, look)) = self.history.try_update(step).flatten() else { return };
        if let Some(look) = look {
            self.document.rich.replace(change.range.clone(), &look);
        }
        let mut text = self.document.text.get_untracked();
        text.replace_range(change.range, &change.text);
        self.focus();
        self.put(text, change.selection);
        self.refresh();
        self.completion.close();
    }

    /// Whether there is something to undo, and to redo.
    pub fn can_step(self) -> (bool, bool) {
        self.history.with(|history| (history.can_undo(), history.can_redo()))
    }

    pub fn focus(self) {
        let Some(host) = self.host.get_untracked() else { return };
        // The browser forgets where the cursor was, but its own idea of it comes too late to matter.
        let selected = self.selected.get_value();
        // It would scroll to the first line.
        browser::focus_in_place(&host);
        self.selected.set_value(selected);
        self.moved();
        self.draw();
    }

    pub fn select(self, range: Range<usize>) {
        self.put_cursor(range.clone(), range.end);
        self.refresh();
    }

    /// What floats next to the text moves with it.
    pub fn scrolled(self) {
        self.scrolls.update(|times| *times += 1);
        self.completion.follow(self);
    }

    /// Called whenever the cursor may be somewhere else.
    fn moved(self) {
        let cursor = self.has_focus().then(|| self.selected.get_value().focus);
        // Listeners also want to know when only the other end of the selection moved.
        if cursor.is_some() || self.document.cursor.get_untracked().is_some() {
            self.document.cursor.set(cursor);
        }
    }

    /// Applies one of the functions in [`super::editing`] to the current text and selection.
    pub fn edit(self, make: impl FnOnce(&str, Range<usize>) -> Change) {
        let selection = self.selection();
        let change = self.document.text.with_untracked(|text| make(text, selection));
        self.apply(change);
    }

    pub fn go_to_line(self, line: usize) {
        let start = self.document.text.with_untracked(|text| start_of_line(text, line));
        self.focus();
        self.select(start..start);
        self.reveal_line(line);
    }

    /// Selects a place in the text and scrolls to it.
    pub fn show(self, range: Range<usize>) {
        let line = self.document.text.with_untracked(|text| text[..range.start.min(text.len())].matches('\n').count());
        self.focus();
        self.select(range);
        self.reveal_line(line);
    }

    /// Reads the settings for notes, as they are now.
    fn settings<T>(self, read: impl FnOnce(&NoteSettings) -> T) -> T {
        self.document.app.settings.with_untracked(|settings| read(&settings.notes))
    }
}
