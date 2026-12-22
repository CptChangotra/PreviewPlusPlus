use crate::error::{AppError, Result};
use library::{Folder, LibraryError, Watcher};
use links::Index;
use model::{
    app::ErrorCode,
    event::ServerEvent,
    workspace::{Workspace, WorkspaceKind},
};
use std::sync::{
    Arc, Mutex, PoisonError,
    atomic::{AtomicBool, Ordering},
};
use tokio::sync::broadcast;
use uuid::Uuid;

/// One open workspace.
pub struct Project {
    pub id: Uuid,
    pub folder: Folder,
    pub kind: WorkspaceKind,
    index: Mutex<Index>,
    /// Files changed since the index was last refreshed.
    is_stale: Arc<AtomicBool>,
    /// `None` when changes go unnoticed, so the index can never be trusted.
    watcher: Option<Watcher>,
}

impl Project {
    pub fn open(workspace: &Workspace, events: broadcast::Sender<ServerEvent>) -> Result<Self> {
        let folder = Folder::open(&workspace.root).map_err(|error| match error {
            LibraryError::NotFound => {
                AppError::new(ErrorCode::NotFound, format!("The folder {} no longer exists.", workspace.root))
            }
            error => error.into(),
        })?;
        let is_stale = Arc::new(AtomicBool::new(true));
        let watcher = match workspace.kind {
            // The file may sit in a home folder, which is far too much to watch for its sake.
            WorkspaceKind::Solo => None,
            WorkspaceKind::Folder => watch(workspace.id, folder.clone(), is_stale.clone(), events),
        };
        Ok(Self { id: workspace.id, folder, kind: workspace.kind, index: Mutex::default(), is_stale, watcher })
    }

    /// Runs `read` on an index that is up to date.
    pub fn with_index<T>(&self, read: impl FnOnce(&Index) -> T) -> Result<T> {
        let mut index = self.index.lock().unwrap_or_else(PoisonError::into_inner);
        let is_stale = self.is_stale.swap(false, Ordering::AcqRel);
        if self.kind == WorkspaceKind::Folder && (is_stale || self.watcher.is_none()) {
            index.refresh(&self.folder)?;
        }
        Ok(read(&index))
    }

    /// Notes a change without waiting for the watcher to see it.
    pub fn touch(&self) {
        self.is_stale.store(true, Ordering::Release);
    }
}

fn watch(
    id: Uuid,
    folder: Folder,
    is_stale: Arc<AtomicBool>,
    events: broadcast::Sender<ServerEvent>,
) -> Option<Watcher> {
    let changed = move |paths| {
        is_stale.store(true, Ordering::Release);
        let _ = events.send(ServerEvent::FilesChanged { workspace: id, paths });
    };
    Watcher::start(folder, changed)
        .inspect_err(|error| tracing::warn!("changes by other programs will not show up by themselves: {error}"))
        .ok()
}
