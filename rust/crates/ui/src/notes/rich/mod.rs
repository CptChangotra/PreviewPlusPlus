//! Rich text.
//!
//! The editor writes plain text, as it does for notes. How the letters look is kept next to it, and
//! both change together. Only the file has them in one: the source of rich text.
//!
//! * `draw` puts letters and paragraphs on the page the way they look.
//! * `formatting` is what the menus do.
//! * `panel` has the fonts and colours to choose from.
//! * `copied` remembers the look of what was copied, `html` is for what comes from other programs.
//!
//! Swift: WorkspaceSessionController+RTF.swift, and RTFDocument.swift

mod copied;
mod draw;
mod formatting;
mod html;
mod panel;

pub use copied::{look_of, remember};
pub use draw::{page, rich_html};
pub use formatting::RichFormat;
pub use html::{from_html, to_html};
pub use panel::{LockPill, Panel, RichPanel};

use super::editing::Change;
use leptos::prelude::*;
use rtf::{Head, Lock, NotRichText, Runs, Style};
use std::{ops::Range, sync::Arc};

/// Handles to how a text looks. Empty for all other kinds of text.
#[derive(Clone, Copy)]
pub struct Rich {
    head: StoredValue<Head>,
    pub runs: RwSignal<Runs>,
    /// Why nothing can be written.
    pub lock: RwSignal<Option<Lock>>,
    /// The look that was chosen for the next letter, and where that is.
    next: StoredValue<Option<(usize, Arc<Style>)>>,
    pub panel: RwSignal<Option<Panel>>,
}

impl Rich {
    pub fn new() -> Self {
        Self {
            head: StoredValue::default(),
            runs: RwSignal::default(),
            lock: RwSignal::new(None),
            next: StoredValue::new(None),
            panel: RwSignal::new(None),
        }
    }

    /// Takes in a file and returns its words.
    pub fn read(self, source: &str) -> Result<String, NotRichText> {
        let document = rtf::read(source)?;
        self.head.set_value(document.head);
        self.runs.set(document.runs);
        self.lock.set(document.lock);
        self.next.set_value(None);
        Ok(document.text)
    }

    /// What belongs into the file.
    pub fn source(self, text: &str) -> String {
        self.head.with_value(|head| self.runs.with_untracked(|runs| rtf::write(head, text, runs)))
    }

    /// How letters look that take the place of others, or are typed between them.
    pub fn look_at(self, text: &str, range: &Range<usize>) -> Arc<Style> {
        let chosen = self.next.with_value(Clone::clone).filter(|(at, _)| *at == range.start);
        chosen.map_or_else(|| self.runs.with_untracked(|runs| runs.for_typing(text, range)), |(_, style)| style)
    }

    /// The look of what a change puts in.
    pub fn look_of(self, text: &str, change: &Change) -> Runs {
        let look = Runs::uniform(self.look_at(text, &change.range), change.text.len());
        self.next.set_value(None);
        look
    }

    /// Returns the look of what is no longer there.
    pub fn replace(self, range: Range<usize>, by: &Runs) -> Runs {
        let removed = self.runs.with_untracked(|runs| runs.slice(range.clone()));
        self.runs.update(|runs| runs.replace(range, by));
        removed
    }

    /// The cursor is somewhere else, and so is the next letter.
    pub fn moved(self) {
        self.next.set_value(None);
    }
}

/// Leaves out what stays the same, so that it keeps its look.
pub fn trimmed(change: Change, text: &str) -> Change {
    let old = &text[change.range.clone()];
    let same = |(a, b): &(char, char)| a == b;
    let start: usize = old.chars().zip(change.text.chars()).take_while(same).map(|(letter, _)| letter.len_utf8()).sum();
    let (old_rest, new_rest) = (&old[start..], &change.text[start..]);
    let ends = old_rest.chars().rev().zip(new_rest.chars().rev());
    let end: usize = ends.take_while(same).map(|(letter, _)| letter.len_utf8()).sum();
    Change {
        range: change.range.start + start..change.range.end - end,
        text: new_rest[..new_rest.len() - end].to_owned(),
        selection: change.selection,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_what_is_new_loses_its_look() {
        let change = |range: Range<usize>, text: &str| {
            let change = Change { range, text: text.to_owned(), selection: 0..0 };
            let trimmed = trimmed(change, "über den Fluss");
            (trimmed.range, trimmed.text)
        };
        assert_eq!(change(0..5, "über"), (5..5, String::new()));
        assert_eq!(change(0..15, "über dem Fluss"), (8..9, "m".to_owned()));
        assert_eq!(change(6..9, "den"), (9..9, String::new()));
        assert_eq!(change(6..6, "x"), (6..6, "x".to_owned()));
        assert_eq!(change(13..15, "sss"), (15..15, "s".to_owned()));
    }
}
