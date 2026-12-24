//! What was open last without a workspace, and the books (Swift: RecentIndependentFile, RecentEPUBBook).

use super::{App, OpenDocument};
use crate::{api, browser::Debounce};
use leptos::{prelude::*, task::spawn_local};
use model::{document::DocumentKind, recent::Recent};

impl App {
    /// The books that were read last.
    pub fn books(self) -> Vec<Recent> {
        self.recents.with(|all| all.iter().filter(|recent| recent.kind == DocumentKind::Epub).cloned().collect())
    }

    pub fn recent_files(self) -> Vec<Recent> {
        self.recents.with(|all| all.iter().filter(|recent| recent.kind != DocumentKind::Epub).cloned().collect())
    }

    pub(super) async fn refresh_recents(self) {
        if let Ok(recents) = api::recents().await {
            self.recents.set(recents);
        }
    }

    /// Opens it in here, without a workspace.
    pub fn open_recent(self, recent: Recent) {
        if !untrack(|| self.is_solo()) {
            self.become_solo();
        }
        self.stop_countdown();
        self.open_files(vec![recent.path]);
    }

    pub fn forget_recent(self, path: String) {
        spawn_local(async move {
            if let Err(error) = api::forget_recent(&path).await {
                self.report(error);
            }
            self.refresh_recents().await;
        });
    }

    /// Remembers the documents of Solo windows, and every book with the place in it.
    pub(super) fn keep_recents(self) {
        let current = Memo::new(move |_| {
            let is_solo = self.is_solo();
            let place = self.current_workspace()?;
            self.session.with(|session| {
                let pane = session.focused().filter(|pane| pane.is_file())?;
                let is_book = pane.kind == DocumentKind::Epub;
                (is_solo || is_book).then(|| (place.absolute(&pane.path), pane.kind, pane.title().to_owned()))
            })
        });
        let pause = Debounce::new(800);
        Effect::new(move || {
            let Some((path, kind, title)) = current.get() else { return };
            let title = match self.focused_document() {
                Some(OpenDocument::Book(book)) => book.title().unwrap_or(title),
                _ => title,
            };
            let place = match self.focused_document() {
                Some(OpenDocument::Book(book)) => Some(book.place()),
                _ => None,
            };
            pause.run(move || {
                spawn_local(async move {
                    // Losing an entry of the list is not worth a message.
                    let _ = api::remember_recent(&Recent { path, kind, title, place, opened: 0 }).await;
                    self.refresh_recents().await;
                });
            });
        });
    }
}
