//! Closing tabs without losing what was written.

use super::{App, OpenDocument, Question};
use crate::{browser, notes::Status};
use leptos::prelude::*;
use model::{
    file::{below, file_name},
    session::{Pane, Session},
};
use std::time::Duration;
use uuid::Uuid;

/// How often to look whether a note was saved, twenty times a second.
const MOST_WAITS: usize = 100;

impl App {
    /// Changes the tabs. Asks first if something in one that disappears could not be saved.
    pub fn close(self, close: impl Fn(&mut Session) + Send + Sync + 'static) {
        let mut after = self.session.get_untracked();
        close(&mut after);
        let close = move || self.session.update(|session| close(session));
        let is_gone = |pane: &&Pane| after.pane(pane.id).is_none();
        let lost = self.session.with_untracked(|session| {
            let mut panes = session.tabs.iter().flat_map(|tab| &tab.panes).filter(is_gone);
            panes.find_map(|pane| self.trouble(pane.id).map(|trouble| (file_name(&pane.path).to_owned(), trouble)))
        });
        match lost {
            None => close(),
            Some((name, trouble)) => self.ask(
                Question::new(format!("Close “{name}”?"), "Close Anyway", close)
                    .text(format!("{trouble} Closing it now loses what you wrote.")),
            ),
        }
    }

    pub fn close_tab(self, tab: Uuid) {
        self.close(move |session| session.close_tab(tab));
    }

    /// Why what was written in a pane is in no file.
    pub(super) fn trouble(self, pane: Uuid) -> Option<String> {
        match self.status_of(pane)? {
            Status::Stuck(trouble) if trouble.is_written => Some(trouble.text),
            _ => None,
        }
    }

    /// Saves the notes on screen that are, or are in, one of these. Returns whether that worked.
    pub(super) async fn save_documents_in(self, paths: &[String]) -> bool {
        let panes = self.session.with_untracked(|session| {
            let all = session.panes().filter(|pane| paths.iter().any(|path| below(&pane.path, path).is_some()));
            all.map(|pane| (pane.id, pane.path.clone())).collect::<Vec<_>>()
        });
        for (pane, path) in panes {
            self.saved(pane).await;
            if self.trouble(pane).is_some() {
                self.fail(format!("“{}” is not saved. Decide what to do with it first.", file_name(&path)));
                return false;
            }
        }
        true
    }

    /// Waits until what was typed last is in the files, so that a search finds it.
    pub async fn save_all_notes(self) {
        let panes: Vec<Uuid> = self.session.with_untracked(|session| session.panes().map(|pane| pane.id).collect());
        for pane in panes {
            self.saved(pane).await;
        }
    }

    /// Gives a note the time to be saved, and says how it is then.
    async fn saved(self, pane: Uuid) -> Option<Status> {
        for _ in 0..MOST_WAITS {
            if self.status_of(pane) != Some(Status::Unsaved) {
                break;
            }
            browser::pause(Duration::from_millis(50)).await;
        }
        self.status_of(pane)
    }

    pub(super) fn is_saved_note(self, pane: Uuid) -> bool {
        self.status_of(pane) == Some(Status::Saved)
    }

    /// `None` for everything but notes.
    fn status_of(self, pane: Uuid) -> Option<Status> {
        match untrack(|| self.document(pane))? {
            OpenDocument::Note(note) => Some(note.document.status.get_untracked()),
            _ => None,
        }
    }
}
