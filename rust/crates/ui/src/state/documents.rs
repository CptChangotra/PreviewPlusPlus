//! Opening documents and going to places in them.

use super::App;
use crate::{api, browser};
use leptos::{prelude::*, task::spawn_local};
use model::{document::DocumentKind, search::Place};
use uuid::Uuid;

/// Where to go in a document once it is open.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Jump {
    Place(Place),
    /// The id of a heading.
    Heading(String),
}

impl App {
    pub fn open(self, path: &str) {
        self.open_at(path, None);
    }

    pub fn open_at(self, path: &str, jump: Option<Jump>) {
        let Some(kind) = DocumentKind::detect(path) else {
            return self.fail("The app cannot open that kind of file.");
        };
        let starts_dark = self.settings.with_untracked(|settings| settings.dark_pdf_pages);
        let pane = self.session.try_update(|session| {
            let known: Vec<Uuid> = session.tabs.iter().flat_map(|tab| &tab.panes).map(|pane| pane.id).collect();
            let id = session.open(path, kind);
            if let Some(pane) = session.pane_mut(id).filter(|_| starts_dark && !known.contains(&id)) {
                pane.view.dark_pages = true;
            }
            if browser::is_narrow() {
                // The list of files covers the document there.
                session.sidebar.left_open = false;
            }
            id
        });
        if let (Some(pane), Some(jump)) = (pane, jump) {
            self.jump.set(Some((pane, jump)));
        }
    }

    pub fn open_beside(self, path: &str) {
        if let Some(kind) = DocumentKind::detect(path) {
            self.session.update(|session| {
                session.open_beside(path, kind);
            });
        }
    }

    pub fn open_graph(self) {
        self.session.update(|session| {
            session.open("", DocumentKind::Graph);
        });
    }

    /// Follows a link target such as `Heading` or `page=3`.
    pub fn open_link(self, path: &str, anchor: Option<String>) {
        let jump =
            anchor.map(|anchor| match anchor.strip_prefix("page=").and_then(|page| page.parse::<usize>().ok()) {
                Some(page) => Jump::Place(Place::Page(page.saturating_sub(1))),
                None => Jump::Heading(anchor),
            });
        self.open_at(path, jump);
    }

    /// Asks the desktop for a file, which may lie outside every workspace.
    pub fn pick_document(self) {
        spawn_local(async move {
            match api::pick_document().await {
                Ok(Some(opened)) => {
                    if let Ok(workspaces) = api::workspaces().await {
                        self.workspaces.set(workspaces);
                    }
                    self.enter(opened.workspace).await;
                    self.open(&opened.path);
                }
                Ok(None) => {}
                Err(error) => self.report(error),
            }
        });
    }

    /// Hands a jump to the pane it is meant for, once.
    pub fn take_jump(self, pane: Uuid) -> Option<Jump> {
        let is_mine = self.jump.with(|jump| jump.as_ref().is_some_and(|(target, _)| *target == pane));
        if !is_mine {
            return None;
        }
        self.jump.try_update_untracked(Option::take).flatten().map(|(_, jump)| jump)
    }
}
