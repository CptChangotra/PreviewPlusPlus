//! Notices when files change, whoever changed them.

use crate::{Folder, Result};
use notify::{EventKind, RecommendedWatcher, RecursiveMode, Watcher as _};
use std::{
    collections::BTreeSet,
    path::PathBuf,
    sync::mpsc::{self, RecvTimeoutError},
    thread,
    time::Duration,
};

/// Programs often save in several steps. Waiting briefly reports them as one change.
const QUIET: Duration = Duration::from_millis(150);

/// Watches until it is dropped.
pub struct Watcher {
    _watcher: RecommendedWatcher,
}

impl Watcher {
    /// Calls `changed` with relative paths, on a thread of its own.
    pub fn start(folder: Folder, changed: impl Fn(Vec<String>) + Send + 'static) -> Result<Self> {
        let roots = [(folder.root().to_owned(), RecursiveMode::Recursive)];
        let visible = |path: &String| !path.split('/').any(|part| part.starts_with('.'));
        let name = move |path: &PathBuf| folder.relative(path).filter(visible);
        Self::watch(roots, name, changed)
    }

    /// Watches single files, wherever they are, and calls `changed` with their absolute paths.
    pub fn files(files: &[String], changed: impl Fn(Vec<String>) + Send + 'static) -> Result<Self> {
        let files: BTreeSet<PathBuf> = files.iter().map(PathBuf::from).collect();
        // Programs save by putting another file in its place, which only the folder notices.
        let folders: BTreeSet<PathBuf> = files.iter().filter_map(|file| Some(file.parent()?.to_owned())).collect();
        let roots = folders.into_iter().filter(|folder| folder.is_dir());
        let roots: Vec<_> = roots.map(|folder| (folder, RecursiveMode::NonRecursive)).collect();
        let name = move |path: &PathBuf| files.contains(path).then(|| path.to_string_lossy().into_owned());
        Self::watch(roots, name, changed)
    }

    /// `name` turns a path into the one to report, or leaves it out.
    fn watch(
        roots: impl IntoIterator<Item = (PathBuf, RecursiveMode)>,
        name: impl Fn(&PathBuf) -> Option<String> + Send + 'static,
        changed: impl Fn(Vec<String>) + Send + 'static,
    ) -> Result<Self> {
        let (sender, receiver) = mpsc::channel();
        let mut watcher = notify::recommended_watcher(move |event: notify::Result<notify::Event>| {
            if let Ok(event) = event
                && !matches!(event.kind, EventKind::Access(_))
            {
                let _ = sender.send(event.paths);
            }
        })?;
        for (root, mode) in roots {
            watcher.watch(&root, mode)?;
        }

        thread::Builder::new().name("file-watcher".into()).spawn(move || {
            // The channel closes when the watcher is dropped, which ends the thread.
            while let Ok(first) = receiver.recv() {
                let mut paths: BTreeSet<_> = first.into_iter().collect();
                loop {
                    match receiver.recv_timeout(QUIET) {
                        Ok(more) => paths.extend(more),
                        Err(RecvTimeoutError::Timeout) => break,
                        Err(RecvTimeoutError::Disconnected) => return,
                    }
                }
                let paths: Vec<_> = paths.iter().filter_map(&name).collect();
                if !paths.is_empty() {
                    changed(paths);
                }
            }
        })?;
        Ok(Self { _watcher: watcher })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reports_changes_but_not_hidden_files() {
        let temp = tempfile::tempdir().unwrap();
        let folder = Folder::open(temp.path()).unwrap();
        let (sender, receiver) = mpsc::channel();
        let _watcher = Watcher::start(folder.clone(), move |paths| drop(sender.send(paths))).unwrap();
        std::fs::write(folder.root().join(".hidden"), "x").unwrap();
        std::fs::write(folder.root().join("note.md"), "x").unwrap();
        assert_eq!(receiver.recv_timeout(Duration::from_secs(5)).unwrap(), ["note.md"]);
    }

    #[test]
    fn single_files_are_watched_without_their_neighbours() {
        let temp = tempfile::tempdir().unwrap();
        let base = temp.path().canonicalize().unwrap();
        let path = |name: &str| base.join(name).to_string_lossy().into_owned();
        let (sender, receiver) = mpsc::channel();
        let _watcher = Watcher::files(&[path("a.md")], move |paths| sender.send(paths).unwrap()).unwrap();
        std::fs::write(path("b.md"), "x").unwrap();
        std::fs::write(path("new"), "x").unwrap();
        std::fs::rename(path("new"), path("a.md")).unwrap();
        assert_eq!(receiver.recv_timeout(Duration::from_secs(5)).unwrap(), [path("a.md")]);
    }
}
