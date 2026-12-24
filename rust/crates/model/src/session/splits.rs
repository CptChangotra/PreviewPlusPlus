//! Split views: tabs with several panes side by side (Swift: WorkspaceSessionController+SplitPanes.swift).
//!
//! How many panes fit depends on the window, so whoever calls these has asked for the room before.

use super::{MIN_PANE_WIDTH, Pane, Session, Tab};
use crate::document::DocumentKind;
use uuid::Uuid;

/// Where one step leads.
enum Step {
    /// To this place in the split view.
    Pane(usize),
    /// The tab, and the one it changes places with.
    Tab(Uuid, Uuid),
}

impl Tab {
    pub fn holds(&self, pane: Uuid) -> bool {
        self.panes.iter().any(|known| known.id == pane)
    }

    /// What a pane gets that joins the others.
    fn usual_weight(&self) -> f64 {
        self.panes.iter().map(|pane| pane.weight).sum::<f64>() / self.panes.len().max(1) as f64
    }

    /// The pane at the right end, with the focus.
    fn append(&mut self, pane: Pane) {
        let weight = self.usual_weight();
        self.focused_pane = pane.id;
        self.panes.push(Pane { weight, ..pane });
    }

    fn take(&mut self, id: Uuid) -> Option<Pane> {
        let index = self.panes.iter().position(|pane| pane.id == id)?;
        let pane = self.panes.remove(index);
        if let Some(next) = self.panes.get(index.min(self.panes.len().saturating_sub(1))) {
            if self.focused_pane == id {
                self.focused_pane = next.id;
            }
            if self.panes.len() == 1 {
                self.panes[0].weight = 1.0;
            }
        }
        Some(Pane { weight: 1.0, ..pane })
    }

    /// Moves a pane to another place. The widths stay where they are.
    fn arrange(&mut self, id: Uuid, to: usize) {
        let weights: Vec<f64> = self.panes.iter().map(|pane| pane.weight).collect();
        let Some(from) = self.panes.iter().position(|pane| pane.id == id) else { return };
        let pane = self.panes.remove(from);
        self.panes.insert(to.min(self.panes.len()), pane);
        self.panes.iter_mut().zip(weights).for_each(|(pane, weight)| pane.weight = weight);
    }
}

impl Session {
    fn place_of(&self, pane: Uuid) -> Option<usize> {
        self.tabs.iter().position(|tab| tab.holds(pane))
    }

    fn tab_mut(&mut self, id: Uuid) -> Option<&mut Tab> {
        self.tabs.iter_mut().find(|tab| tab.id == id)
    }

    /// Adds a document to the active tab. One that is open already joins it, or is shown if it is in a split view.
    pub fn open_beside(&mut self, path: &str, kind: DocumentKind) -> Uuid {
        let known = self.panes().find(|pane| pane.path == path && pane.kind == kind).map(|pane| pane.id);
        if let Some(known) = known {
            match self.place_of(known).map(|index| (self.tabs[index].id, self.tabs[index].is_split())) {
                Some((tab, false)) if self.active_tab != Some(tab) => self.split_with(tab),
                _ => self.show(known),
            }
            return known;
        }
        let pane = Pane::new(path, kind);
        let id = pane.id;
        match self.active_tab.and_then(|active| self.tab_mut(active)) {
            Some(tab) => tab.append(pane),
            None => self.insert(Tab::new(pane)),
        }
        id
    }

    /// "Close Pane from Split": the pane becomes a tab of its own, next to the split view.
    pub fn separate(&mut self, id: Uuid) {
        let Some(index) = self.place_of(id).filter(|index| self.tabs[*index].is_split()) else { return };
        let pinned = self.tabs[index].pinned;
        if let Some(pane) = self.tabs[index].take(id) {
            self.tabs.insert(index + 1, Tab { pinned, ..Tab::new(pane) });
        }
    }

    /// The tab that "Split Pane" takes in: the next one that is no split view, or else the one before.
    pub fn split_partner(&self) -> Option<Uuid> {
        let active = self.tabs.iter().position(|tab| Some(tab.id) == self.active_tab)?;
        let before = self.tabs[..active].iter().rev();
        self.tabs[active + 1..].iter().chain(before).find(|tab| !tab.is_split()).map(|tab| tab.id)
    }

    /// Moves a tab into the active one, to the right of what is there.
    pub fn split_with(&mut self, id: Uuid) {
        if let Some(active) = self.active_tab {
            self.join(id, active);
        }
    }

    /// Moves the panes of a tab into another one, which becomes the active tab.
    pub fn join(&mut self, id: Uuid, target: Uuid) {
        let is_known = self.tabs.iter().any(|tab| tab.id == target);
        let Some(index) = self.tabs.iter().position(|tab| tab.id == id).filter(|_| is_known && id != target) else {
            return;
        };
        let moved = self.tabs.remove(index);
        self.active_tab = Some(target);
        if let Some(tab) = self.tab_mut(target) {
            moved.panes.into_iter().for_each(|pane| tab.append(pane));
            tab.focused_pane = moved.focused_pane;
        }
    }

    /// Puts a pane to the left or right of another one, out of whatever tab it was in. A split view is never
    /// pinned.
    pub fn split_beside(&mut self, pane: Uuid, beside: Uuid, is_after: bool) {
        let (Some(from), Some(to)) = (self.place_of(pane), self.place_of(beside)) else { return };
        if pane == beside {
            return;
        }
        let target = self.tabs[to].id;
        if from != to {
            let Some(moved) = self.tabs[from].take(pane) else { return };
            if self.tabs[from].panes.is_empty() {
                self.tabs.remove(from);
            }
            if let Some(tab) = self.tab_mut(target) {
                tab.pinned = false;
                tab.append(moved);
            }
            self.pinned_first();
        }
        if let Some(tab) = self.tab_mut(target) {
            let others = tab.panes.iter().filter(|known| known.id != pane);
            let index = others.map(|known| known.id).position(|id| id == beside).unwrap_or_default();
            let index = index + usize::from(is_after);
            if from == to {
                tab.arrange(pane, index);
            } else if let Some(moved) = tab.panes.pop() {
                tab.panes.insert(index, moved);
            }
        }
        self.show(pane);
    }

    /// Moves a pane to another place in its split view.
    pub fn move_pane(&mut self, id: Uuid, to: usize) {
        if let Some(index) = self.place_of(id) {
            self.tabs[index].arrange(id, to);
        }
    }

    /// Moves a pane one place to the left (`-1`) or right (`1`): in its split view first, then with the whole tab.
    pub fn shift(&mut self, pane: Uuid, by: isize) {
        match self.step_of(pane, by) {
            Some(Step::Pane(to)) => self.move_pane(pane, to),
            Some(Step::Tab(tab, neighbour)) => self.move_tab(tab, neighbour),
            None => {}
        }
    }

    pub fn can_shift(&self, pane: Uuid, by: isize) -> bool {
        self.step_of(pane, by).is_some()
    }

    fn step_of(&self, pane: Uuid, by: isize) -> Option<Step> {
        let index = self.place_of(pane)?;
        let tab = &self.tabs[index];
        let place = tab.panes.iter().position(|known| known.id == pane)?;
        if let Some(to) = place.checked_add_signed(by).filter(|to| *to < tab.panes.len()) {
            return Some(Step::Pane(to));
        }
        let neighbour = self.tabs.get(index.checked_add_signed(by)?)?;
        (neighbour.pinned == tab.pinned).then_some(Step::Tab(tab.id, neighbour.id))
    }

    /// Takes over the order and the widths that tabs and panes had `before`.
    pub fn arrange_as(&mut self, before: &[Tab]) {
        let place = |id| before.iter().position(|tab| tab.id == id).unwrap_or(usize::MAX);
        self.tabs.sort_by_key(|tab| place(tab.id));
        for tab in &mut self.tabs {
            let Some(known) = before.iter().find(|known| known.id == tab.id) else { continue };
            tab.focused_pane = known.focused_pane;
            tab.panes.sort_by_key(|pane| known.panes.iter().position(|known| known.id == pane.id));
            for (pane, known) in tab.panes.iter_mut().zip(&known.panes) {
                pane.weight = known.weight;
            }
        }
    }

    /// Puts a tab in the place of a pane, which becomes a tab of its own where the other one was.
    pub fn exchange(&mut self, tab: Uuid, pane: Uuid) {
        let single = self.tabs.iter().position(|known| known.id == tab && !known.is_split());
        let (Some(single), Some(split)) = (single, self.place_of(pane)) else { return };
        let Some(index) = self.tabs[split].panes.iter().position(|known| known.id == pane).filter(|_| single != split)
        else {
            return;
        };
        let wanted = self.tabs[single].panes[0].id;
        let (left, right) = self.tabs.split_at_mut(single.max(split));
        let (one, many) =
            if single < split { (&mut left[single], &mut right[0]) } else { (&mut right[0], &mut left[split]) };
        std::mem::swap(&mut one.panes[0], &mut many.panes[index]);
        many.panes[index].weight = std::mem::replace(&mut one.panes[0].weight, 1.0);
        one.focused_pane = pane;
        self.show(wanted);
    }

    /// Gives every pane of a split view the same width.
    pub fn equalize(&mut self, id: Uuid) {
        if let Some(tab) = self.tab_mut(id) {
            tab.panes.iter_mut().for_each(|pane| pane.weight = 1.0);
        }
    }

    /// "Swap Left ↔ Right": the outer panes change places. The widths stay where they are.
    pub fn swap_panes(&mut self, id: Uuid) {
        if let Some(tab) = self.tab_mut(id).filter(|tab| tab.is_split()) {
            let last = tab.panes.len() - 1;
            tab.panes.swap(0, last);
            let weight = tab.panes[0].weight;
            tab.panes[0].weight = std::mem::replace(&mut tab.panes[last].weight, weight);
        }
    }

    /// Turns every pane of a split view into a tab of its own.
    pub fn unsplit(&mut self, id: Uuid) {
        let Some(index) = self.tabs.iter().position(|tab| tab.id == id) else { return };
        let (focused, pinned) = (self.tabs[index].focused_pane, self.tabs[index].pinned);
        let others: Vec<Pane> = self.tabs[index].panes.drain(1..).collect();
        self.tabs[index].panes[0].weight = 1.0;
        self.tabs[index].focused_pane = self.tabs[index].panes[0].id;
        let others = others.into_iter().map(|pane| Tab { pinned, ..Tab::new(Pane { weight: 1.0, ..pane }) });
        self.tabs.splice(index + 1..index + 1, others);
        let active = self.tabs.iter().find(|tab| tab.focused_pane == focused).map(|tab| tab.id);
        self.active_tab = active.or(self.active_tab);
    }

    /// Moves the line to the right of a pane by some pixels. `shown` are the panes that share the `width` now.
    pub fn resize(&mut self, pane: Uuid, by: f64, shown: &[Uuid], width: f64) {
        let Some(tab) = self.tabs.iter_mut().find(|tab| tab.panes.iter().any(|p| p.id == pane)) else { return };
        let mut panes: Vec<&mut Pane> = tab.panes.iter_mut().filter(|pane| shown.contains(&pane.id)).collect();
        let total: f64 = panes.iter().map(|pane| pane.weight).sum();
        let Some(index) = panes.iter().position(|p| p.id == pane).filter(|index| index + 1 < panes.len()) else {
            return;
        };
        let per_pixel = total / width.max(1.0);
        let least = MIN_PANE_WIDTH * per_pixel;
        let both = panes[index].weight + panes[index + 1].weight;
        if both < 2.0 * least {
            return;
        }
        let moved = (panes[index].weight + by * per_pixel).clamp(least, both - least);
        panes[index].weight = moved;
        panes[index + 1].weight = both - moved;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use DocumentKind::Pdf;

    fn paths(session: &Session) -> Vec<Vec<&str>> {
        session.tabs.iter().map(|tab| tab.panes.iter().map(|pane| pane.path.as_str()).collect()).collect()
    }

    fn with(names: &[&str]) -> (Session, Vec<Uuid>) {
        let mut session = Session::default();
        let panes = names.iter().map(|name| session.open(name, Pdf)).collect();
        (session, panes)
    }

    #[test]
    fn a_document_joins_once() {
        let (mut session, panes) = with(&["a", "b", "c"]);
        assert_eq!(session.open_beside("a", Pdf), panes[0]);
        assert_eq!(paths(&session), [vec!["b"], vec!["c", "a"]]);
        session.active_tab = Some(session.tabs[0].id);
        session.open_beside("c", Pdf);
        assert_eq!(paths(&session), [vec!["b"], vec!["c", "a"]], "it is in a split view already");
        assert_eq!(session.focused().unwrap().id, panes[2]);
    }

    #[test]
    fn a_tab_is_dropped_on_either_side() {
        let (mut session, panes) = with(&["a", "b", "c"]);
        session.toggle_pin(session.tabs[0].id);
        session.split_beside(panes[2], panes[0], false);
        assert_eq!(paths(&session), [vec!["c", "a"], vec!["b"]]);
        assert!(!session.tabs[0].pinned);
        session.split_beside(panes[1], panes[2], true);
        assert_eq!(paths(&session), [["c", "b", "a"]]);
        assert_eq!(session.focused().unwrap().id, panes[1]);
        // Within the split view, the widths stay where they are.
        session.tabs[0].panes[0].weight = 2.0;
        session.split_beside(panes[2], panes[0], true);
        assert_eq!(paths(&session), [["b", "a", "c"]]);
        assert_eq!(session.tabs[0].panes[0].weight, 2.0);
    }

    #[test]
    fn panes_step_through_their_split_view_first() {
        let (mut session, panes) = with(&["a", "b", "c", "d"]);
        let [a, b, ..] = panes[..] else { unreachable!() };
        assert!(!session.can_shift(a, -1));
        session.shift(a, 1);
        assert_eq!(paths(&session), [["b"], ["a"], ["c"], ["d"]]);
        session.split_beside(b, a, false);
        let before = session.tabs.clone();
        session.shift(b, 1);
        assert_eq!(paths(&session), [vec!["a", "b"], vec!["c"], vec!["d"]]);
        session.shift(b, 1);
        assert_eq!(paths(&session), [vec!["c"], vec!["a", "b"], vec!["d"]]);
        session.arrange_as(&before);
        assert_eq!(paths(&session), [vec!["b", "a"], vec!["c"], vec!["d"]]);
    }

    #[test]
    fn a_tab_takes_the_place_of_a_pane() {
        let (mut session, panes) = with(&["a", "b", "c"]);
        session.split_beside(panes[2], panes[1], true);
        session.tabs[1].panes[1].weight = 1.5;
        session.exchange(session.tabs[0].id, panes[2]);
        assert_eq!(paths(&session), [vec!["c"], vec!["b", "a"]]);
        assert_eq!((session.tabs[1].panes[1].weight, session.tabs[0].panes[0].weight), (1.5, 1.0));
        assert_eq!(session.focused().unwrap().id, panes[0]);
        assert_eq!(session.tabs[0].focused_pane, panes[2]);
    }

    #[test]
    fn dividers_stop_before_a_pane_vanishes() {
        let mut session = Session::default();
        let left = session.open("a", Pdf);
        let both = [left, session.open_beside("b", Pdf)];
        session.resize(left, 100.0, &both, 1000.0);
        let weights = |session: &Session| {
            session.tabs[0].panes.iter().map(|pane| (pane.weight * 100.0).round()).collect::<Vec<_>>()
        };
        assert_eq!(weights(&session), [120.0, 80.0]);
        session.resize(left, 5000.0, &both, 1000.0);
        assert_eq!(weights(&session), [132.0, 68.0]);
        // There is no room to give away.
        session.resize(left, -50.0, &both, 600.0);
        assert_eq!(weights(&session), [132.0, 68.0]);
    }

    #[test]
    fn splitting_takes_in_the_next_tab_and_gives_it_back() {
        let mut session = Session::default();
        for name in ["a", "b", "c"] {
            session.open(name, Pdf);
        }
        let last = session.active_tab.unwrap();
        assert_eq!(session.split_partner(), Some(session.tabs[1].id), "nothing follows the last tab");
        session.split_with(session.tabs[1].id);
        assert_eq!(paths(&session), [vec!["a"], vec!["c", "b"]]);
        assert_eq!(session.focused().unwrap().path, "b");
        session.separate(session.focused().unwrap().id);
        assert_eq!(paths(&session), [["a"], ["c"], ["b"]]);
        assert_eq!((session.active_tab, session.focused().unwrap().path.as_str()), (Some(last), "c"));
        session.split_with(last);
        assert_eq!(paths(&session).len(), 3, "a tab cannot be next to itself");
    }

    #[test]
    fn a_split_view_comes_apart_in_order() {
        let mut session = Session::default();
        for name in ["a", "b", "c"] {
            session.open_beside(name, Pdf);
        }
        let id = session.active_tab.unwrap();
        session.swap_panes(id);
        assert_eq!(paths(&session), [["c", "b", "a"]]);
        session.unsplit(id);
        assert_eq!(paths(&session), [["c"], ["b"], ["a"]]);
        assert_eq!(session.focused().unwrap().path, "c");
        session.activate_position(2);
        assert_eq!(session.focused().unwrap().path, "a");
    }
}
