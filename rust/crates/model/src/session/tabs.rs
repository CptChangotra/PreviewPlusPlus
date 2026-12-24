//! What happens to tabs when documents are opened, closed and moved.

use super::{Pane, Session, Tab};
use crate::{document::DocumentKind, file::below};
use uuid::Uuid;

/// How many closed tabs can be reopened.
const MAX_CLOSED: usize = 20;

impl Session {
    pub fn active(&self) -> Option<&Tab> {
        let id = self.active_tab?;
        self.tabs.iter().find(|tab| tab.id == id)
    }

    /// The pane that shortcuts and menus act on.
    pub fn focused(&self) -> Option<&Pane> {
        self.active()?.focused()
    }

    pub fn panes(&self) -> impl Iterator<Item = &Pane> {
        self.tabs.iter().flat_map(|tab| &tab.panes)
    }

    pub fn pane(&self, id: Uuid) -> Option<&Pane> {
        self.panes().find(|pane| pane.id == id)
    }

    pub fn pane_mut(&mut self, id: Uuid) -> Option<&mut Pane> {
        self.tabs.iter_mut().flat_map(|tab| &mut tab.panes).find(|pane| pane.id == id)
    }

    /// Shows a document in a tab of its own, or wherever it is open already.
    pub fn open(&mut self, path: &str, kind: DocumentKind) -> Uuid {
        let open = self.tabs.iter().flat_map(|tab| tab.panes.iter().map(move |pane| (tab.id, pane)));
        if let Some((tab, pane)) =
            open.filter(|(_, pane)| pane.path == path && pane.kind == kind).map(|(tab, pane)| (tab, pane.id)).next()
        {
            self.active_tab = Some(tab);
            self.focus(pane);
            return pane;
        }
        let pane = Pane::new(path, kind);
        let id = pane.id;
        self.insert(Tab::new(pane));
        id
    }

    /// Adds a tab without leaving the one in front. Returns its pane, if the document was not open yet.
    pub fn open_behind(&mut self, path: &str, kind: DocumentKind) -> Option<Uuid> {
        if self.tabs.iter().flat_map(|tab| &tab.panes).any(|pane| pane.path == path && pane.kind == kind) {
            return None;
        }
        let active = self.active_tab;
        let id = self.open(path, kind);
        self.active_tab = active.or(self.active_tab);
        Some(id)
    }

    /// Shows a document in the place of the one in front. What is visible already gets the focus.
    pub fn open_here(&mut self, path: &str, kind: DocumentKind) -> Uuid {
        let Some((front, is_split)) = self.active().map(|tab| (tab.focused_pane, tab.is_split())) else {
            return self.open(path, kind);
        };
        // In a split view, the other tabs do not count.
        let mut panes = self.tabs.iter().filter(|tab| !is_split || Some(tab.id) == self.active_tab);
        let known = panes.find_map(|tab| tab.panes.iter().find(|pane| pane.path == path && pane.kind == kind));
        match known.map(|pane| pane.id) {
            Some(pane) => {
                self.show(pane);
                pane
            }
            None => self.replace(front, path, kind),
        }
    }

    /// Puts another document into a pane, which gets a new id.
    pub fn replace(&mut self, pane: Uuid, path: &str, kind: DocumentKind) -> Uuid {
        let new = Pane::new(path, kind);
        let id = new.id;
        if let Some(tab) = self.tabs.iter_mut().find(|tab| tab.panes.iter().any(|known| known.id == pane)) {
            if tab.focused_pane == pane {
                tab.focused_pane = id;
            }
            tab.panes.iter_mut().filter(|known| known.id == pane).for_each(|known| {
                *known = Pane { weight: known.weight, ..new.clone() };
            });
        }
        id
    }

    /// Every pane with its tab. The ones in `recent` come first, in that order.
    pub fn panes_by_use(&self, recent: &[Uuid]) -> Vec<(Uuid, Pane)> {
        let mut panes: Vec<_> =
            self.tabs.iter().flat_map(|tab| tab.panes.iter().map(|pane| (tab.id, pane.clone()))).collect();
        panes.sort_by_key(|(_, pane)| recent.iter().position(|id| *id == pane.id).unwrap_or(usize::MAX));
        panes
    }

    /// Goes to a pane, whichever tab it is in.
    pub fn show(&mut self, pane: Uuid) {
        self.focus(pane);
        let tab = self.tabs.iter().find(|tab| tab.panes.iter().any(|known| known.id == pane));
        self.active_tab = tab.map(|tab| tab.id).or(self.active_tab);
    }

    pub fn focus(&mut self, pane: Uuid) {
        if let Some(tab) = self.tabs.iter_mut().find(|tab| tab.panes.iter().any(|p| p.id == pane)) {
            tab.focused_pane = pane;
        }
    }

    pub fn close_tab(&mut self, id: Uuid) {
        let Some(index) = self.tabs.iter().position(|tab| tab.id == id) else { return };
        let tab = self.tabs.remove(index);
        if self.active_tab == Some(id) {
            self.active_tab = self.tabs.get(index).or(self.tabs.last()).map(|tab| tab.id);
        }
        self.closed_tabs.push(tab);
        if self.closed_tabs.len() > MAX_CLOSED {
            self.closed_tabs.remove(0);
        }
    }

    /// Closes all tabs but one. Pinned tabs stay.
    pub fn close_others(&mut self, id: Uuid) {
        self.close_where(|_, tab| tab.id != id);
    }

    pub fn close_to_the_right(&mut self, id: Uuid) {
        let Some(index) = self.tabs.iter().position(|tab| tab.id == id) else { return };
        self.close_where(|position, _| position > index);
    }

    pub fn close_all(&mut self) {
        self.close_where(|_, _| true);
    }

    fn close_where(&mut self, matches: impl Fn(usize, &Tab) -> bool) {
        let wanted = self.tabs.iter().enumerate().filter(|(index, tab)| !tab.pinned && matches(*index, tab));
        let ids: Vec<Uuid> = wanted.map(|(_, tab)| tab.id).collect();
        ids.into_iter().for_each(|id| self.close_tab(id));
    }

    pub fn close_pane(&mut self, id: Uuid) {
        let Some(tab) = self.tabs.iter_mut().find(|tab| tab.panes.iter().any(|pane| pane.id == id)) else { return };
        if tab.panes.len() == 1 {
            let tab = tab.id;
            return self.close_tab(tab);
        }
        let index = tab.panes.iter().position(|pane| pane.id == id).unwrap_or_default();
        tab.panes.remove(index);
        if tab.focused_pane == id {
            tab.focused_pane = tab.panes[index.min(tab.panes.len() - 1)].id;
        }
    }

    pub fn reopen(&mut self) {
        if let Some(tab) = self.closed_tabs.pop() {
            self.insert(tab);
        }
    }

    /// Activates the next (`1`) or previous (`-1`) tab, going around at the ends.
    pub fn step(&mut self, by: isize) {
        let Some(index) = self.tabs.iter().position(|tab| Some(tab.id) == self.active_tab) else { return };
        let next = (index as isize + by).rem_euclid(self.tabs.len() as isize) as usize;
        self.active_tab = Some(self.tabs[next].id);
    }

    /// Moves a tab so that it ends up where `target` is now.
    pub fn move_tab(&mut self, id: Uuid, target: Uuid) {
        let position = |id| self.tabs.iter().position(|tab| tab.id == id);
        if let (Some(from), Some(to)) = (position(id), position(target)) {
            let tab = self.tabs.remove(from);
            self.tabs.insert(to, tab);
            self.pinned_first();
        }
    }

    pub fn toggle_pin(&mut self, id: Uuid) {
        if let Some(tab) = self.tabs.iter_mut().find(|tab| tab.id == id) {
            tab.pinned ^= true;
            self.pinned_first();
        }
    }

    pub(super) fn pinned_first(&mut self) {
        self.tabs.sort_by_key(|tab| !tab.pinned);
    }

    /// Activates the tab at a position, counted from zero.
    pub fn activate_position(&mut self, index: usize) {
        if let Some(tab) = self.tabs.get(index) {
            self.active_tab = Some(tab.id);
        }
    }

    /// Follows a renamed or moved file, or all files in a renamed folder.
    pub fn renamed(&mut self, from: &str, to: &str) {
        for pane in self.tabs.iter_mut().chain(&mut self.closed_tabs).flat_map(|tab| &mut tab.panes) {
            if let Some(rest) = below(&pane.path, from) {
                pane.path = format!("{to}{rest}");
            }
        }
        for folder in &mut self.sidebar.expanded_folders {
            if let Some(rest) = below(folder, from) {
                *folder = format!("{to}{rest}");
            }
        }
    }

    pub(super) fn insert(&mut self, tab: Tab) {
        let after = self.tabs.iter().position(|tab| Some(tab.id) == self.active_tab).map_or(self.tabs.len(), |i| i + 1);
        self.active_tab = Some(tab.id);
        self.tabs.insert(after, tab);
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_tab_can_open_behind_the_one_in_front() {
        let mut session = Session::default();
        let front = session.open("a.md", DocumentKind::Markdown);
        assert!(session.open_behind("b.md", DocumentKind::Markdown).is_some());
        assert_eq!(session.focused().map(|pane| pane.id), Some(front));
        assert_eq!(session.tabs.len(), 2);
        assert_eq!(session.open_behind("a.md", DocumentKind::Markdown), None);
    }

    use super::*;
    use DocumentKind::{Markdown, Pdf};

    fn paths(session: &Session) -> Vec<Vec<&str>> {
        session.tabs.iter().map(|tab| tab.panes.iter().map(|pane| pane.path.as_str()).collect()).collect()
    }

    #[test]
    fn opening_here_replaces_the_document_in_front() {
        let mut session = Session::default();
        session.open("a.pdf", Pdf);
        session.open("b.pdf", Pdf);
        session.open_here("a.pdf", Pdf);
        assert_eq!(session.tabs.len(), 2, "it was open already");
        let new = session.open_here("c.md", Markdown);
        assert_eq!((session.tabs.len(), session.focused().unwrap().id), (2, new));

        // In a split view it stays in there, even if another tab has the document.
        session.open_beside("d.md", Markdown);
        session.open_here("b.pdf", Pdf);
        let paths: Vec<_> = session.active().unwrap().panes.iter().map(|pane| pane.path.as_str()).collect();
        assert_eq!(paths, ["c.md", "b.pdf"]);
    }

    #[test]
    fn a_document_opens_once() {
        let mut session = Session::default();
        let first = session.open("a.md", Markdown);
        session.open("b.md", Markdown);
        assert_eq!(session.open("a.md", Markdown), first);
        assert_eq!(paths(&session), [["a.md"], ["b.md"]]);
        assert_eq!(session.focused().unwrap().path, "a.md");
    }

    #[test]
    fn panes_are_listed_by_their_last_use() {
        let mut session = Session::default();
        let [a, b, c] = ["a", "b", "c"].map(|name| session.open(name, Pdf));
        let d = session.open_beside("d", Pdf);
        let order =
            |recent: &[Uuid]| session.panes_by_use(recent).into_iter().map(|(_, pane)| pane.id).collect::<Vec<_>>();
        assert_eq!(order(&[c, a]), [c, a, b, d]);
        assert_eq!(order(&[]), [a, b, c, d]);
        session.show(a);
        assert_eq!(session.focused().unwrap().id, a);
        session.show(c);
        assert_eq!(session.focused().unwrap().id, c);
    }

    #[test]
    fn closing_moves_on_to_a_neighbour_and_can_be_undone() {
        let mut session = Session::default();
        for name in ["a", "b", "c"] {
            session.open(name, Pdf);
        }
        session.open("b", Pdf);
        session.close_tab(session.active_tab.unwrap());
        assert_eq!(session.focused().unwrap().path, "c");
        session.reopen();
        assert_eq!(session.focused().unwrap().path, "b");

        let beside = session.open_beside("d", Pdf);
        session.close_pane(beside);
        assert_eq!(session.focused().unwrap().path, "b");
    }

    #[test]
    fn tabs_follow_renames_and_close_with_their_files() {
        let mut session = Session::default();
        session.open("Week 1/a.md", Markdown);
        session.open("Week 10/a.md", Markdown);
        session.renamed("Week 1", "Intro");
        assert_eq!(paths(&session), [["Intro/a.md"], ["Week 10/a.md"]]);
        session.removed("Intro");
        assert_eq!(paths(&session), [["Week 10/a.md"]]);
    }

    #[test]
    fn pinned_tabs_stay_in_front_and_open() {
        let mut session = Session::default();
        for name in ["a", "b", "c"] {
            session.open(name, Pdf);
        }
        session.toggle_pin(session.tabs[2].id);
        assert_eq!(paths(&session), [["c"], ["a"], ["b"]]);
        session.shift(session.tabs[1].focused_pane, -1);
        assert_eq!(paths(&session), [["c"], ["a"], ["b"]], "nothing goes in front of a pinned tab");
        session.shift(session.tabs[1].focused_pane, 1);
        assert_eq!(paths(&session), [["c"], ["b"], ["a"]]);
        session.close_to_the_right(session.tabs[1].id);
        assert_eq!(paths(&session), [["c"], ["b"]]);
        session.close_all();
        assert_eq!(paths(&session), [["c"]]);
    }

    #[test]
    fn going_past_the_last_tab_starts_over() {
        let mut session = Session::default();
        session.open("a", Pdf);
        session.open("b", Pdf);
        session.step(1);
        assert_eq!(session.focused().unwrap().path, "a");
        session.step(-1);
        assert_eq!(session.focused().unwrap().path, "b");
    }
}
