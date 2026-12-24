//! The files that are chosen in the left island, for what their menu does.
//!
//! Swift: selectedSidebarPaths in WorkspaceSessionController+Sidebar.swift

use super::App;
use leptos::prelude::*;
use model::file::below;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Chosen {
    pub paths: Vec<String>,
    /// Where Shift starts from, and Vim's keys go on.
    last: Option<String>,
}

impl Chosen {
    pub fn all(paths: Vec<String>) -> Self {
        Self { last: paths.last().cloned(), paths }
    }

    pub fn has(&self, path: &str) -> bool {
        self.paths.iter().any(|known| known == path)
    }

    /// The one that keys are about.
    pub fn cursor(&self) -> Option<&str> {
        self.last.as_deref().filter(|last| self.has(last))
    }

    /// Everything between the last one and this one, in the order of `rows`.
    fn extend_to(&mut self, path: &str, rows: &[String]) {
        let place = |path: &str| rows.iter().position(|row| row == path);
        match (self.last.as_deref().and_then(place), place(path)) {
            (Some(from), Some(to)) => self.paths = rows[from.min(to)..=from.max(to)].to_vec(),
            _ => *self = Self::all(vec![path.to_owned()]),
        }
    }

    fn toggle(&mut self, path: &str) {
        if self.has(path) {
            self.paths.retain(|known| known != path);
        } else {
            self.paths.push(path.to_owned());
            self.last = Some(path.to_owned());
        }
    }

    /// Follows a file or folder to its new name.
    fn renamed(&mut self, from: &str, to: &str) {
        for path in self.paths.iter_mut().chain(&mut self.last) {
            if let Some(rest) = below(path, from) {
                *path = format!("{to}{rest}");
            }
        }
    }

    fn removed(&mut self, path: &str) {
        self.paths.retain(|known| below(known, path).is_none());
        self.last = self.last.take().filter(|last| self.has(last));
    }
}

impl App {
    /// A click: with Shift up to this file, with Alt this one more or less.
    pub fn choose_by_click(self, path: &str, has_shift: bool, has_alt: bool) {
        let rows = if has_shift { self.listed_files() } else { Vec::new() };
        self.chosen.update(|chosen| match (has_shift, has_alt) {
            (true, _) => chosen.extend_to(path, &rows),
            (_, true) => chosen.toggle(path),
            _ => *chosen = Chosen::all(vec![path.to_owned()]),
        });
    }

    pub fn choose_files(self, paths: Vec<String>) {
        self.chosen.set(Chosen::all(paths));
    }

    /// What the menu of a file is about: all chosen ones if it is among them, in their order.
    pub fn chosen_with(self, path: &str) -> Vec<String> {
        let chosen = self.chosen.get_untracked();
        if chosen.paths.len() < 2 || !chosen.has(path) {
            return vec![path.to_owned()];
        }
        self.listed_files().into_iter().filter(|path| chosen.has(path)).collect()
    }

    pub(super) fn chosen_renamed(self, from: &str, to: &str) {
        self.chosen.update(|chosen| chosen.renamed(from, to));
    }

    pub(super) fn chosen_removed(self, path: &str) {
        self.chosen.update(|chosen| chosen.removed(path));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn paths(paths: &[&str]) -> Vec<String> {
        paths.iter().map(|path| (*path).to_owned()).collect()
    }

    #[test]
    fn shift_takes_everything_in_between() {
        let rows = paths(&["a", "a/x", "a/y", "b"]);
        let mut chosen = Chosen::all(paths(&["a/y"]));
        chosen.extend_to("a", &rows);
        assert_eq!(chosen.paths, ["a", "a/x", "a/y"]);
        // It still starts where the first click was.
        chosen.extend_to("b", &rows);
        assert_eq!(chosen.paths, ["a/y", "b"]);
        assert_eq!(chosen.cursor(), Some("a/y"));
    }

    #[test]
    fn alt_takes_single_ones() {
        let mut chosen = Chosen::all(paths(&["a"]));
        chosen.toggle("b");
        assert_eq!((chosen.paths.len(), chosen.cursor()), (2, Some("b")));
        chosen.toggle("b");
        assert_eq!((chosen.paths.clone(), chosen.cursor()), (paths(&["a"]), None));
    }

    #[test]
    fn they_follow_their_files() {
        let mut chosen = Chosen::all(paths(&["a/x", "ab"]));
        chosen.renamed("a", "c");
        assert_eq!(chosen.paths, ["c/x", "ab"]);
        chosen.removed("c");
        assert_eq!(chosen.paths, ["ab"]);
    }
}
