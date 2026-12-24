//! Back and forward inside each pane, like in a browser (Swift: WorkspaceSessionController+Navigation.swift).

use super::{App, Jump, OpenDocument};
use leptos::prelude::*;
use model::{
    document::DocumentKind,
    search::Place,
    session::{History, Location},
};
use uuid::Uuid;

/// Reading on by a page or two is no jump worth going back from.
const NEARBY: usize = 2;

impl App {
    /// Remembers that a pane is somewhere else now. Only jumps can be undone with "Back".
    pub fn moved_to(self, pane: Uuid, place: usize, is_jump: bool) {
        let Some(path) = untrack(|| self.pane(pane)).map(|pane| pane.path) else { return };
        let is_near = self.histories.with_untracked(|all| {
            let known = all.get(&pane).and_then(History::current);
            known.is_none_or(|known| known.path == path && known.place.abs_diff(place) <= NEARBY)
        });
        let here = Location::new(path, place);
        if is_jump && !is_near {
            self.histories.update(|all| all.entry(pane).or_default().visit(here));
        } else {
            // Nothing that is on screen depends on it.
            self.histories.update_untracked(|all| all.entry(pane).or_default().follow(here));
        }
    }

    /// A book turns to another chapter, or to another place in this one. `from` is where the reader was, which is
    /// only looked at now: scrolling makes no entries.
    pub fn jumped(self, pane: Uuid, from: Location, chapter: usize) {
        let to = Location::new(from.path.clone(), chapter);
        self.histories.update(|all| {
            let history = all.entry(pane).or_default();
            history.follow(from);
            history.visit(to);
        });
    }

    pub fn can_go(self, forward: bool) -> bool {
        let Some(pane) = self.focused_pane() else { return false };
        let is_outside = matches!(self.focused_document(), Some(OpenDocument::Book(book)) if book.is_outside.get());
        if is_outside && !forward {
            return true;
        }
        let test = if forward { History::can_go_forward } else { History::can_go_back };
        self.histories.with(|all| all.get(&pane).is_some_and(test))
    }

    pub fn go(self, forward: bool) {
        let Some(pane) = untrack(|| self.focused_pane()) else { return };
        if let Some(OpenDocument::Book(book)) = untrack(|| self.focused_document()) {
            if !forward && book.leave_outside() {
                return;
            }
            self.histories.update_untracked(|all| all.entry(pane).or_default().follow(book.location()));
        }
        let step = if forward { History::go_forward } else { History::go_back };
        let location = self.histories.try_update(|all| all.get_mut(&pane).and_then(step)).flatten();
        let (Some(location), Some(document)) = (location, untrack(|| self.focused_document())) else { return };
        if untrack(|| self.pane(pane)).is_some_and(|pane| pane.path != location.path) {
            return self.go_to_file(pane, location);
        }
        let Location { place, spot, .. } = location;
        match document {
            OpenDocument::Pdf(viewer) => viewer.show_page(place),
            OpenDocument::Book(book) => book.return_to(place, spot.unwrap_or_default()),
            OpenDocument::Note(_) => self.jump.set(Some((pane, Jump::Place(Place::Line(place))))),
            OpenDocument::Picture(_) => {}
        }
    }

    fn go_to_file(self, pane: Uuid, location: Location) {
        let (path, place) = (&location.path, location.place);
        let Some(kind) = DocumentKind::detect(path) else { return };
        let new = self.replace_pane(pane, path, kind);
        let jump = match kind {
            DocumentKind::Pdf => return self.update_view(new, |view| view.page = place),
            DocumentKind::Epub => Jump::Back(location),
            DocumentKind::Markdown | DocumentKind::Text | DocumentKind::Rtf | DocumentKind::Json => {
                Jump::Place(Place::Line(place))
            }
            DocumentKind::Image | DocumentKind::Graph => return,
        };
        self.jump.set(Some((new, jump)));
    }

    /// Puts another document into a pane. Back and forward go on as before.
    pub(super) fn replace_pane(self, pane: Uuid, path: &str, kind: DocumentKind) -> Uuid {
        let new = self.open_with(|session| session.replace(pane, path, kind)).unwrap_or(pane);
        self.histories.update(|all| {
            if let Some(history) = all.remove(&pane) {
                all.insert(new, history);
            }
        });
        new
    }

    /// Like [`replace_pane`](Self::replace_pane), for a document nobody has been to yet.
    pub(super) fn go_on_in(self, pane: Uuid, path: &str, kind: DocumentKind) -> Uuid {
        let new = self.replace_pane(pane, path, kind);
        self.histories.update(|all| all.entry(new).or_default().visit(Location::new(path, 0)));
        new
    }
}
