//! Walking through the files with Vim's keys.
//!
//! Swift: moveThroughFolders in WorkspaceSessionController+VimNavigation.swift

use super::rows::{Entry, Row, RowKind, rows};
use crate::{state::App, steering::ListKey};
use leptos::prelude::*;
use model::file::parent_of;

impl App {
    fn listed_rows(self) -> Vec<Entry> {
        let (expanded, tag) =
            self.session.with_untracked(|s| (s.sidebar.expanded_folders.clone(), s.sidebar.tag_filter));
        let all = self.tree.with_untracked(|tree| rows(tree, &expanded, tag, None));
        let entry = |row| match row {
            Row::Entry(entry) => Some(entry),
            Row::Draft { .. } => None,
        };
        all.into_iter().filter_map(entry).collect()
    }

    /// Every file and folder in the list, in its order.
    pub fn listed_files(self) -> Vec<String> {
        self.listed_rows().into_iter().map(|entry| entry.path).collect()
    }

    /// Starts at the open document unless something in the list is chosen already.
    pub fn choose_some_file(self) {
        let listed = self.listed_files();
        let is_listed = |path: &str| listed.iter().any(|known| known == path);
        if self.chosen.with_untracked(|chosen| chosen.cursor().is_some_and(is_listed)) {
            return;
        }
        let open = self.session.with_untracked(|session| session.focused().map(|pane| pane.path.clone()));
        if let Some(path) = open.filter(|path| is_listed(path)).or_else(|| listed.first().cloned()) {
            self.choose_files(vec![path]);
        }
    }

    pub(super) fn walk_through_files(self, key: ListKey) {
        let rows = self.listed_rows();
        let cursor = self.chosen.with_untracked(|chosen| {
            let cursor = chosen.cursor()?;
            rows.iter().position(|entry| entry.path == cursor)
        });
        let choose = |row: usize| self.choose_files(vec![rows[row].path.clone()]);
        if let Some(next) = key.step(cursor, rows.len()) {
            return choose(next);
        }
        let Some(row) = cursor else { return };
        // With a tag chosen, all folders are open and stay so.
        let is_filtered = self.session.with_untracked(|session| session.sidebar.tag_filter.is_some());
        let toggle = || self.session.update(|session| session.sidebar.toggle_folder(&rows[row].path));
        match (rows[row].kind, key) {
            (RowKind::Folder { is_open: true }, ListKey::Collapse | ListKey::Open) if !is_filtered => toggle(),
            (_, ListKey::Collapse) => {
                let parent = parent_of(&rows[row].path);
                rows[..row].iter().rposition(|entry| entry.path == parent).into_iter().for_each(choose);
            }
            (RowKind::Folder { is_open: false }, _) => toggle(),
            (RowKind::Folder { .. }, ListKey::Expand)
                if rows.get(row + 1).is_some_and(|e| e.depth > rows[row].depth) =>
            {
                choose(row + 1);
            }
            (RowKind::Folder { .. }, _) => {}
            (RowKind::File { .. }, _) => {
                self.open_here(&rows[row].path);
                self.enter_document(None);
            }
        }
    }
}
