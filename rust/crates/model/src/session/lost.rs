//! Tabs whose files are deleted, and may come back.

use super::{Pane, Session, Tab};
use crate::file::below;
use uuid::Uuid;

/// A tab that showed deleted files, as it was before.
#[derive(Clone, Debug, PartialEq)]
pub struct LostTab {
    index: usize,
    tab: Tab,
    /// The panes with those files. There may have been others.
    gone: Vec<Uuid>,
}

impl Session {
    /// Closes everything that showed a deleted file or folder, and returns what that was.
    pub fn removed(&mut self, path: &str) -> Vec<LostTab> {
        let is_gone = |pane: &Pane| below(&pane.path, path).is_some();
        let lost = |(index, tab): (usize, &Tab)| {
            let gone: Vec<Uuid> = tab.panes.iter().filter(|pane| is_gone(pane)).map(|pane| pane.id).collect();
            (!gone.is_empty()).then(|| LostTab { index, tab: tab.clone(), gone })
        };
        let lost: Vec<LostTab> = self.tabs.iter().enumerate().filter_map(lost).collect();
        lost.iter().flat_map(|lost| &lost.gone).for_each(|pane| self.close_pane(*pane));
        self.closed_tabs.retain(|tab| !tab.panes.iter().any(is_gone));
        lost
    }

    /// Opens tabs again whose files are back, where they were.
    pub fn found_again(&mut self, lost: Vec<LostTab>) {
        for LostTab { index, mut tab, gone } in lost {
            self.active_tab = Some(tab.id);
            if let Some(known) = self.tabs.iter_mut().find(|known| known.id == tab.id) {
                // The rest of the split view is still there.
                for (place, pane) in tab.panes.into_iter().enumerate().filter(|(_, pane)| gone.contains(&pane.id)) {
                    known.focused_pane = pane.id;
                    known.panes.insert(place.min(known.panes.len()), pane);
                }
                continue;
            }
            tab.panes.retain(|pane| gone.contains(&pane.id));
            if !gone.contains(&tab.focused_pane) {
                tab.focused_pane = gone[0];
            }
            self.tabs.insert(index.min(self.tabs.len()), tab);
        }
        self.pinned_first();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::document::DocumentKind::Markdown;

    fn paths(session: &Session) -> Vec<Vec<&str>> {
        session.tabs.iter().map(|tab| tab.panes.iter().map(|pane| pane.path.as_str()).collect()).collect()
    }

    #[test]
    fn tabs_come_back_with_their_files() {
        let mut session = Session::default();
        for path in ["a/x.md", "b.md", "a/y.md", "c.md"] {
            session.open(path, Markdown);
        }
        let (second, third) = (session.tabs[1].id, session.tabs[2].id);
        session.active_tab = Some(second);
        session.split_with(third);
        let before = [vec!["a/x.md"], vec!["b.md", "a/y.md"], vec!["c.md"]];
        assert_eq!(paths(&session), before);
        let lost = session.removed("a");
        assert_eq!(paths(&session), [["b.md"], ["c.md"]]);
        session.found_again(lost);
        assert_eq!(paths(&session), before);
        // What was left of the split view is closed in the meantime.
        let lost = session.removed("a/y.md");
        session.close_tab(second);
        session.found_again(lost);
        assert_eq!(paths(&session), [["a/x.md"], ["a/y.md"], ["c.md"]]);
    }
}
