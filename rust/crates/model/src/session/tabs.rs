//! What happens to tabs and panes when documents are opened, closed and moved.

use super::{MAX_PANES, Pane, Session, Tab};
use crate::document::DocumentKind;
use uuid::Uuid;

/// How many closed tabs can be reopened.
const MAX_CLOSED: usize = 20;
/// No pane gets narrower than this share of its tab.
const MIN_SHARE: f64 = 0.15;

impl Session {
    pub fn active(&self) -> Option<&Tab> {
        let id = self.active_tab?;
        self.tabs.iter().find(|tab| tab.id == id)
    }

    /// The pane that shortcuts and menus act on.
    pub fn focused(&self) -> Option<&Pane> {
        self.active()?.focused()
    }

    pub fn pane(&self, id: Uuid) -> Option<&Pane> {
        self.tabs.iter().flat_map(|tab| &tab.panes).find(|pane| pane.id == id)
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

    /// Adds a document to the active tab. Falls back to a new tab when there is no room.
    pub fn open_beside(&mut self, path: &str, kind: DocumentKind) -> Uuid {
        let active = self.active_tab;
        match self.tabs.iter_mut().find(|tab| Some(tab.id) == active) {
            Some(tab) if tab.panes.len() < MAX_PANES => {
                let mut pane = Pane::new(path, kind);
                let id = pane.id;
                pane.weight = tab.panes.iter().map(|pane| pane.weight).sum::<f64>() / tab.panes.len() as f64;
                let after =
                    tab.panes.iter().position(|pane| pane.id == tab.focused_pane).map_or(tab.panes.len(), |i| i + 1);
                tab.panes.insert(after, pane);
                tab.focused_pane = id;
                id
            }
            _ => {
                let pane = Pane::new(path, kind);
                let id = pane.id;
                self.insert(Tab::new(pane));
                id
            }
        }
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

    /// Turns a pane of a split view into a tab.
    pub fn separate(&mut self, id: Uuid) {
        let Some(tab) = self.tabs.iter_mut().find(|tab| tab.panes.iter().any(|pane| pane.id == id)) else { return };
        if tab.panes.len() < 2 {
            return;
        }
        let index = tab.panes.iter().position(|pane| pane.id == id).unwrap_or_default();
        let pane = Pane { weight: 1.0, ..tab.panes.remove(index) };
        tab.focused_pane = tab.panes[0].id;
        self.insert(Tab::new(pane));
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
        }
    }

    /// Moves the divider to the right of `pane` by a share of the tab's width.
    pub fn resize(&mut self, pane: Uuid, by: f64) {
        let Some(tab) = self.tabs.iter_mut().find(|tab| tab.panes.iter().any(|p| p.id == pane)) else { return };
        let total: f64 = tab.panes.iter().map(|pane| pane.weight).sum();
        let Some(index) = tab.panes.iter().position(|p| p.id == pane).filter(|index| index + 1 < tab.panes.len())
        else {
            return;
        };
        let (left, right) = (tab.panes[index].weight, tab.panes[index + 1].weight);
        let least = MIN_SHARE * total;
        if left + right < 2.0 * least {
            return;
        }
        let moved = (left + by * total).clamp(least, left + right - least);
        tab.panes[index].weight = moved;
        tab.panes[index + 1].weight = left + right - moved;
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

    /// Closes everything that showed a deleted file or folder.
    pub fn removed(&mut self, path: &str) {
        let gone: Vec<Uuid> = self
            .tabs
            .iter()
            .flat_map(|tab| &tab.panes)
            .filter(|pane| below(&pane.path, path).is_some())
            .map(|pane| pane.id)
            .collect();
        gone.into_iter().for_each(|pane| self.close_pane(pane));
        self.closed_tabs.retain(|tab| tab.panes.iter().all(|pane| below(&pane.path, path).is_none()));
    }

    fn insert(&mut self, tab: Tab) {
        let after = self.tabs.iter().position(|tab| Some(tab.id) == self.active_tab).map_or(self.tabs.len(), |i| i + 1);
        self.active_tab = Some(tab.id);
        self.tabs.insert(after, tab);
    }
}

/// What follows `folder` in `path`: empty for the thing itself, `/…` for what is inside.
fn below<'a>(path: &'a str, folder: &str) -> Option<&'a str> {
    path.strip_prefix(folder).filter(|rest| rest.is_empty() || rest.starts_with('/'))
}

#[cfg(test)]
mod tests {
    use super::*;
    use DocumentKind::{Markdown, Pdf};

    fn paths(session: &Session) -> Vec<Vec<&str>> {
        session.tabs.iter().map(|tab| tab.panes.iter().map(|pane| pane.path.as_str()).collect()).collect()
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
    fn splits_hold_four_panes_at_most() {
        let mut session = Session::default();
        for name in ["a", "b", "c", "d", "e"] {
            session.open_beside(name, Pdf);
        }
        assert_eq!(paths(&session), [vec!["a", "b", "c", "d"], vec!["e"]]);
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
    fn dividers_stop_before_a_pane_vanishes() {
        let mut session = Session::default();
        let left = session.open("a", Pdf);
        session.open_beside("b", Pdf);
        session.resize(left, 0.1);
        let weights = |session: &Session| {
            session.tabs[0].panes.iter().map(|pane| (pane.weight * 100.0).round()).collect::<Vec<_>>()
        };
        assert_eq!(weights(&session), [120.0, 80.0]);
        session.resize(left, 5.0);
        assert_eq!(weights(&session), [170.0, 30.0]);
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
