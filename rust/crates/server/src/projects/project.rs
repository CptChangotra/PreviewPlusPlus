use crate::error::{AppError, Result};
use library::{Folder, LibraryError, Watcher, file_paths, listed_files, read_tree, sort};
use links::Index;
use model::{
    app::ErrorCode,
    document::{DocumentKind, StatusTag},
    event::ServerEvent,
    file::{FileNode, join, parent_of},
    workspace::{SOLO, Workspace, WorkspaceKind},
};
use std::{
    collections::HashMap,
    path::Path,
    sync::{
        Arc, Mutex, PoisonError,
        atomic::{AtomicBool, Ordering},
    },
};
use tokio::sync::broadcast;
use uuid::Uuid;

/// One open workspace, group or Solo window.
pub struct Project {
    pub id: Uuid,
    /// Finds its documents.
    pub folder: Folder,
    kind: WorkspaceKind,
    /// The documents that do not come from the folder, by absolute path.
    files: Vec<String>,
    /// Whether the sidebar lists them. In a plain Solo window, the open tabs are list enough.
    has_list: bool,
    /// The folder whose notes know each other. For a group, that of its workspace.
    library: Option<Folder>,
    index: Mutex<Index>,
    /// Files changed since the index was last refreshed.
    is_stale: Arc<AtomicBool>,
    /// Without it changes go unnoticed, so the index can never be trusted.
    library_watcher: Option<Watcher>,
    _file_watcher: Option<Watcher>,
}

impl Project {
    /// `parent` is the workspace of a group.
    pub fn open(
        workspace: &Workspace,
        parent: Option<&Workspace>,
        events: broadcast::Sender<ServerEvent>,
    ) -> Result<Self> {
        let is_group = workspace.kind == WorkspaceKind::Group;
        let home = if is_group { parent } else { Some(workspace) };
        let library = match home.filter(|home| home.has_folder()) {
            Some(home) => match Folder::open(&home.root) {
                Ok(folder) => Some(folder),
                // The files of a group may be somewhere else entirely.
                Err(_) if is_group => None,
                Err(LibraryError::NotFound) => {
                    let message = format!("The folder {} no longer exists.", home.root);
                    return Err(AppError::new(ErrorCode::NotFound, message));
                }
                Err(error) => return Err(error.into()),
            },
            None => None,
        };
        let folder = match &library {
            Some(library) if is_group => Folder::nowhere().with_folder(library),
            Some(library) => library.clone(),
            None => Folder::nowhere(),
        };
        let folder = folder.with_files(workspace.files.iter().map(String::as_str));

        let id = workspace.id;
        let is_stale = Arc::new(AtomicBool::new(true));
        let library_watcher = library.as_ref().and_then(|library| {
            let (is_stale, events, folder) = (is_stale.clone(), events.clone(), library.clone());
            let changed = move |paths: Vec<String>| {
                is_stale.store(true, Ordering::Release);
                let paths = paths.into_iter().map(|path| if is_group { absolute(&folder, &path) } else { path });
                let _ = events.send(ServerEvent::FilesChanged { workspace: id, paths: paths.collect() });
            };
            told(Watcher::start(library.clone(), changed))
        });
        let file_watcher = if workspace.files.is_empty() {
            None
        } else {
            let changed = move |paths| drop(events.send(ServerEvent::FilesChanged { workspace: id, paths }));
            told(Watcher::files(&workspace.files, changed))
        };
        Ok(Self {
            id,
            folder,
            kind: workspace.kind,
            files: workspace.files.clone(),
            has_list: workspace.kind != WorkspaceKind::Solo || workspace.name != SOLO && !workspace.has_folder(),
            library,
            index: Mutex::default(),
            is_stale,
            library_watcher,
            _file_watcher: file_watcher,
        })
    }

    /// What the sidebar lists.
    pub fn tree(&self, tags: &HashMap<String, StatusTag>) -> Result<Vec<FileNode>> {
        let mut nodes = if self.folder.has_root() { read_tree(&self.folder, tags)? } else { Vec::new() };
        if self.has_list {
            nodes.extend(listed_files(&self.files, tags));
            sort(&mut nodes);
        }
        Ok(nodes)
    }

    /// Every document that belongs here.
    pub fn documents(&self) -> Result<Vec<(String, DocumentKind)>> {
        let mut documents = if self.folder.has_root() { file_paths(&self.folder)? } else { Vec::new() };
        let listed = listed_files(&self.files, &HashMap::new());
        documents.extend(listed.into_iter().filter_map(|node| Some((node.path.clone(), node.kind()?))));
        Ok(documents)
    }

    /// Runs `read` on an index that is up to date.
    pub fn with_index<T>(&self, read: impl FnOnce(&Index) -> T) -> Result<T> {
        let mut index = self.index.lock().unwrap_or_else(PoisonError::into_inner);
        let is_stale = self.is_stale.swap(false, Ordering::AcqRel);
        if let Some(library) = &self.library
            && (is_stale || self.library_watcher.is_none())
        {
            index.refresh(library)?;
        }
        Ok(read(&index))
    }

    /// Notes a change without waiting for the watcher to see it.
    pub fn touch(&self) {
        self.is_stale.store(true, Ordering::Release);
    }

    /// The document that a link in the note `from` leads to.
    pub fn find(&self, index: &Index, target: &str, wiki: bool, from: &str) -> Option<String> {
        let known = index.find(target, wiki, &self.to_library(from)).map(|path| self.local_name(path));
        known.or_else(|| {
            // A note opened on its own has no index, but its pictures are still next to it.
            let beside = join(parent_of(from), target);
            self.folder.existing(&beside).ok().filter(|path| path.is_file())?;
            // Written without the steps up and down, it is the name that tabs know it by.
            let path = self.folder.existing(&beside).ok()?;
            self.folder.relative(&path)
        })
    }

    /// The name of a document in the index.
    pub fn to_library(&self, path: &str) -> String {
        let relative = self.library.as_ref().and_then(|library| library.relative(Path::new(path)));
        relative.unwrap_or_else(|| path.to_owned())
    }

    /// The name of a document from the index in here.
    pub fn local_name(&self, path: String) -> String {
        match &self.library {
            Some(library) if self.kind == WorkspaceKind::Group => absolute(library, &path),
            _ => path,
        }
    }
}

fn absolute(folder: &Folder, path: &str) -> String {
    folder.root().join(path).to_string_lossy().into_owned()
}

fn told(watcher: library::Result<Watcher>) -> Option<Watcher> {
    watcher
        .inspect_err(|error| tracing::warn!("changes by other programs will not show up by themselves: {error}"))
        .ok()
}
