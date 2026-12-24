//! Opening documents and going to places in them.

use super::{App, Side};
use crate::browser;
use leptos::prelude::*;
use model::{
    document::DocumentKind,
    floating::Followed,
    search::{Place, SearchHit},
    session::{Location, Session, Tab, ViewState},
};
use uuid::Uuid;

/// Where to go in a document once it is open.
#[derive(Clone, Debug, PartialEq)]
pub enum Jump {
    Place(Place),
    /// To where the reader of a book has been before.
    Back(Location),
    /// The id of a heading.
    Heading(String),
    /// A line, which becomes the first one that can be seen.
    Top(usize),
    /// What a search in all files has found.
    Match {
        query: String,
        hit: SearchHit,
    },
}

impl Jump {
    /// What a link says after its `#`: a heading, or something like `page=3`.
    pub fn to_anchor(anchor: String) -> Self {
        Place::from_anchor(&anchor).map_or(Self::Heading(anchor), Self::Place)
    }
}

impl App {
    /// Opens a document in a tab of its own.
    pub fn open(self, path: &str) {
        if !self.leads_outside(Followed::Document { path: path.to_owned(), anchor: None }) {
            self.open_as(path, None, Session::open);
        }
    }

    /// Shows a document instead of the one in front, as a click on its name does.
    pub fn open_here(self, path: &str) {
        self.open_in_front(path, None);
    }

    fn open_in_front(self, path: &str, jump: Option<Jump>) {
        let Some(front) = untrack(|| self.focused_pane()) else { return self.open_as(path, jump, Session::open) };
        // What cannot be saved yet has to stay.
        if self.trouble(front).is_some() {
            return self.open_as(path, jump, Session::open);
        }
        let kind = DocumentKind::detect(path);
        let goes_on = self.session.with_untracked(|session| {
            session.active().is_some_and(|tab| tab.is_split() && tab.panes.iter().all(|pane| pane.path != path))
        });
        match kind.filter(|_| goes_on) {
            // A pane of a split view stays, and with it the way back.
            Some(kind) => {
                let new = self.go_on_in(front, path, kind);
                self.open_as(path, jump, |_, _, _| new);
            }
            None => self.open_as(path, jump, Session::open_here),
        }
    }

    /// Opens a document that a list, a link or a search has led to, in the pane of a split view
    /// or else in a tab of its own.
    pub fn open_at(self, path: &str, jump: Option<Jump>) {
        if self.session.with_untracked(|session| session.active().is_some_and(Tab::is_split)) {
            self.open_in_front(path, jump);
        } else {
            self.open_as(path, jump, Session::open);
        }
    }

    /// Opens what a search has found, in a new tab if asked to.
    pub fn open_match(self, query: String, hit: SearchHit, in_new_tab: bool) {
        let path = hit.path.clone();
        let jump = (!hit.is_name).then_some(Jump::Match { query, hit });
        if in_new_tab {
            self.open_as(&path, jump, Session::open);
        } else {
            self.open_at(&path, jump);
        }
    }

    fn open_as(self, path: &str, jump: Option<Jump>, open: impl FnOnce(&mut Session, &str, DocumentKind) -> Uuid) {
        let Some(kind) = DocumentKind::detect(path) else {
            return self.fail("The app cannot open that kind of file.");
        };
        self.stop_countdown();
        // A group takes in everything that is opened in it.
        let group = untrack(|| self.current_group()).filter(|group| !group.files.iter().any(|file| file == path));
        if let Some(group) = group {
            self.put_on_list(group.id, path.to_owned());
        }
        if browser::is_narrow() {
            // The list of files covers the document there.
            self.open_island(Side::Left, false);
        }
        let pane = self.open_with(|session| open(session, path, kind));
        if let (Some(pane), Some(jump)) = (pane, jump) {
            self.jump.set(Some((pane, jump)));
        }
    }

    /// Opens a tab without going there.
    pub fn open_behind(self, path: &str) {
        let Some(kind) = DocumentKind::detect(path) else { return };
        let front = self.session.with_untracked(|session| session.active_tab);
        self.open_with(|session| session.open_behind(path, kind).unwrap_or_default());
        // Without any tab, there is nothing it could be behind.
        if front.is_none() {
            self.open(path);
        }
    }

    pub fn open_beside(self, path: &str) {
        if self.is_floating() {
            self.open(path);
        } else if let Some(kind) = DocumentKind::detect(path) {
            let is_open = self.session.with_untracked(|session| {
                let tab = session.tabs.iter().find(|tab| tab.panes.iter().any(|pane| pane.path == path));
                tab.is_some_and(|tab| tab.is_split() || session.active_tab == Some(tab.id))
            });
            if is_open || untrack(|| self.has_pane_room()) {
                self.open_with(|session| session.open_beside(path, kind));
            } else {
                self.open_with(|session| session.open(path, kind));
                self.tell_no_room();
            }
        }
    }

    /// A new pane looks as the settings say.
    pub(super) fn open_with(self, open: impl FnOnce(&mut Session) -> Uuid) -> Option<Uuid> {
        let start = self.settings.with_untracked(ViewState::starting);
        self.session.try_update(|session| {
            let known: Vec<Uuid> = session.tabs.iter().flat_map(|tab| &tab.panes).map(|pane| pane.id).collect();
            let id = open(session);
            if let Some(pane) = session.pane_mut(id).filter(|_| !known.contains(&id)) {
                pane.view = start;
            }
            id
        })
    }

    pub fn open_graph(self) {
        self.session.update(|session| {
            session.open("", DocumentKind::Graph);
        });
    }

    /// Follows a link from the note in a pane. `anchor` is a target such as `heading` or `page=3`.
    pub fn open_link(self, from: Uuid, path: &str, anchor: Option<String>) {
        if self.leads_outside(Followed::Document { path: path.to_owned(), anchor: anchor.clone() }) {
            return;
        }
        let jump = anchor.map(Jump::to_anchor);
        let is_visible = self.session.with_untracked(|session| {
            session.active().is_some_and(|tab| tab.is_split() && tab.panes.iter().any(|pane| pane.path == path))
        });
        // From note to note, the reader stays in the tab.
        let kind = DocumentKind::detect(path).filter(|kind| *kind == DocumentKind::Markdown && !is_visible);
        match kind.filter(|_| self.is_saved_note(from)) {
            Some(kind) => {
                let new = self.go_on_in(from, path, kind);
                self.open_as(path, jump, |_, _, _| new);
            }
            None => self.open_at(path, jump),
        }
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
