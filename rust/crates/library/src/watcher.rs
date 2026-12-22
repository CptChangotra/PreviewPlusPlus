//! Notices when files change, whoever changed them.

use crate::{Folder, Result};
use notify::{EventKind, RecommendedWatcher, RecursiveMode, Watcher as _};
use std::{
    collections::BTreeSet,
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
        let (sender, receiver) = mpsc::channel();
        let root = folder.root().to_owned();
        let mut watcher = notify::recommended_watcher(move |event: notify::Result<notify::Event>| {
            if let Ok(event) = event
                && !matches!(event.kind, EventKind::Access(_))
            {
                let _ = sender.send(event.paths);
            }
        })?;
        watcher.watch(&root, RecursiveMode::Recursive)?;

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
                let visible = |path: &String| !path.split('/').any(|part| part.starts_with('.'));
                let paths: Vec<_> = paths.iter().filter_map(|path| folder.relative(path)).filter(visible).collect();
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
}
