//! Undo and redo for PDFs, as whole earlier versions of the file.

use model::document::FileVersion;
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::Arc,
};

const MAX_STEPS: usize = 100;
/// Across all files. The oldest steps of the longest history go first.
const MAX_BYTES: usize = 256 * 1024 * 1024;

type Snapshot = Arc<Vec<u8>>;

#[derive(Default)]
pub struct Histories(HashMap<PathBuf, History>);

struct History {
    /// The version these steps lead away from. Any other version on disk makes them useless.
    current: FileVersion,
    undo: Vec<Snapshot>,
    redo: Vec<Snapshot>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Direction {
    Undo,
    Redo,
}

impl Histories {
    /// Whether there is something to undo and to redo.
    pub fn state(&self, path: &Path, version: &FileVersion) -> (bool, bool) {
        self.valid(path, version).map_or((false, false), |history| (!history.undo.is_empty(), !history.redo.is_empty()))
    }

    /// Records an edit that turned `before` into the version `after`.
    pub fn record(&mut self, path: &Path, before: (&FileVersion, Snapshot), after: FileVersion) {
        let is_valid = self.valid(path, before.0).is_some();
        let history = self.0.entry(path.to_owned()).or_insert_with(|| History::new(after.clone()));
        if !is_valid {
            *history = History::new(after.clone());
        }
        history.current = after;
        history.redo.clear();
        history.undo.push(before.1);
        if history.undo.len() > MAX_STEPS {
            history.undo.remove(0);
        }
        self.trim();
    }

    /// What the file contained one step away.
    pub fn peek(&self, path: &Path, version: &FileVersion, direction: Direction) -> Option<Snapshot> {
        let history = self.valid(path, version)?;
        match direction {
            Direction::Undo => history.undo.last(),
            Direction::Redo => history.redo.last(),
        }
        .cloned()
    }

    /// Takes that step, after the file has been written.
    pub fn step(&mut self, path: &Path, left: Snapshot, now: FileVersion, direction: Direction) {
        let Some(history) = self.0.get_mut(path) else { return };
        history.current = now;
        let (from, to) = match direction {
            Direction::Undo => (&mut history.undo, &mut history.redo),
            Direction::Redo => (&mut history.redo, &mut history.undo),
        };
        from.pop();
        to.push(left);
    }

    fn valid(&self, path: &Path, version: &FileVersion) -> Option<&History> {
        self.0.get(path).filter(|history| history.current == *version)
    }

    fn trim(&mut self) {
        while self.0.values().map(History::bytes).sum::<usize>() > MAX_BYTES {
            let Some(longest) = self.0.values_mut().max_by_key(|history| history.bytes()) else { return };
            if longest.undo.len() <= 1 {
                return;
            }
            longest.undo.remove(0);
        }
    }
}

impl History {
    fn new(current: FileVersion) -> Self {
        Self { current, undo: Vec::new(), redo: Vec::new() }
    }

    fn bytes(&self) -> usize {
        self.undo.iter().chain(&self.redo).map(|snapshot| snapshot.len()).sum()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn version(name: &str) -> FileVersion {
        FileVersion(name.into())
    }

    fn snapshot(name: &str) -> Snapshot {
        Arc::new(name.into())
    }

    #[test]
    fn steps_back_and_forth() {
        let path = Path::new("a.pdf");
        let mut histories = Histories::default();
        histories.record(path, (&version("a"), snapshot("a")), version("b"));
        histories.record(path, (&version("b"), snapshot("b")), version("c"));
        assert_eq!(histories.state(path, &version("c")), (true, false));

        assert_eq!(histories.peek(path, &version("c"), Direction::Undo), Some(snapshot("b")));
        histories.step(path, snapshot("c"), version("b"), Direction::Undo);
        assert_eq!(histories.state(path, &version("b")), (true, true));
        assert_eq!(histories.peek(path, &version("b"), Direction::Redo), Some(snapshot("c")));
    }

    #[test]
    fn a_change_from_outside_ends_the_history() {
        let path = Path::new("a.pdf");
        let mut histories = Histories::default();
        histories.record(path, (&version("a"), snapshot("a")), version("b"));
        assert_eq!(histories.state(path, &version("changed elsewhere")), (false, false));
        histories.record(path, (&version("changed elsewhere"), snapshot("x")), version("y"));
        assert_eq!(histories.peek(path, &version("y"), Direction::Undo), Some(snapshot("x")));
        histories.step(path, snapshot("y"), version("x"), Direction::Undo);
        assert_eq!(histories.state(path, &version("x")), (false, true));
    }
}
