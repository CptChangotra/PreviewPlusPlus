//! Documents asked for from outside the window: by the command line or a file manager.

use crate::{
    App,
    error::{AppError, Result},
};
use library::{Folder, LibraryError};
use model::{
    app::{ApiError, ErrorCode},
    document::DocumentKind,
    event::ServerEvent,
    workspace::{Workspace, WorkspaceColor, WorkspaceKind},
};
use serde::Serialize;
use std::{path::Path, sync::PoisonError};
use tokio::sync::broadcast;
use uuid::Uuid;

/// Where a file was found.
#[derive(Serialize)]
pub struct Opened {
    pub workspace: Uuid,
    /// Empty for the workspace itself.
    pub path: String,
}

impl App {
    /// Shows a document or folder in the window. If no window is ready yet, the first one will.
    pub fn open(&self, path: &Path) -> std::result::Result<(), ApiError> {
        let opened = self.locate(path).map_err(ApiError::from)?;
        self.deliver(ServerEvent::OpenDocument { workspace: opened.workspace, path: opened.path });
        Ok(())
    }

    /// Tells the windows, or the first one that will be there.
    pub(crate) fn deliver(&self, event: ServerEvent) {
        let mut waiting = self.waiting.lock().unwrap_or_else(PoisonError::into_inner);
        if let Err(broadcast::error::SendError(event)) = self.events.send(event) {
            waiting.push(event);
        }
    }

    /// Everything from now on, starting with what was opened while nobody was listening.
    pub(crate) fn listen(&self) -> (Vec<ServerEvent>, broadcast::Receiver<ServerEvent>) {
        // Holding the lock while subscribing leaves no gap for an event to fall into.
        let mut waiting = self.waiting.lock().unwrap_or_else(PoisonError::into_inner);
        (std::mem::take(&mut waiting), self.events.subscribe())
    }

    pub(crate) fn locate(&self, path: &Path) -> Result<Opened> {
        let path = path.canonicalize().map_err(LibraryError::from)?;
        if path.is_dir() {
            return Ok(Opened {
                workspace: self.folder_workspace(&path, "", WorkspaceColor::default())?.id,
                path: String::new(),
            });
        }
        if !path.is_file() || DocumentKind::detect(&path.to_string_lossy()).is_none() {
            return Err(AppError::new(ErrorCode::Unsupported, "The app cannot open that kind of file."));
        }
        let workspace = self.workspace_around(&path)?;
        let relative = Folder::open(&workspace.root)?.relative(&path).ok_or(LibraryError::OutsideWorkspace)?;
        Ok(Opened { workspace: workspace.id, path: relative })
    }

    /// The workspace for a folder. Opening a folder twice leads to the same one, tabs included.
    pub(crate) fn folder_workspace(&self, root: &Path, name: &str, color: WorkspaceColor) -> Result<Workspace> {
        let folder = self.allowed_folder(root)?;
        let root = folder.root().to_string_lossy().into_owned();
        let mut existing = self.store.workspaces()?.into_iter();
        if let Some(existing) = existing.find(|w| w.root == root && w.kind == WorkspaceKind::Folder) {
            return Ok(existing);
        }
        let name = match name.trim() {
            "" => {
                folder.root().file_name().map_or_else(|| "Documents".into(), |name| name.to_string_lossy().into_owned())
            }
            name => name.to_owned(),
        };
        let position = self.store.next_workspace_position()?;
        self.add_workspace(Workspace { id: Uuid::new_v4(), name, root, color, kind: WorkspaceKind::Folder, position })
    }

    /// The innermost workspace that contains the file, or one that shows the file on its own.
    fn workspace_around(&self, path: &Path) -> Result<Workspace> {
        let parent = path.parent().unwrap_or(Path::new("/"));
        self.allowed_folder(parent)?;
        let is_home = |workspace: &Workspace| match workspace.kind {
            WorkspaceKind::Folder => path.starts_with(&workspace.root),
            WorkspaceKind::Solo => parent == Path::new(&workspace.root),
        };
        let homes = self.store.workspaces()?.into_iter().filter(is_home);
        if let Some(home) = homes.max_by_key(|w| (w.kind == WorkspaceKind::Folder, w.root.len())) {
            return Ok(home);
        }
        self.add_workspace(Workspace {
            id: Uuid::new_v4(),
            name: "Solo".into(),
            root: parent.to_string_lossy().into_owned(),
            color: WorkspaceColor::Slate,
            kind: WorkspaceKind::Solo,
            position: 0,
        })
    }

    fn add_workspace(&self, workspace: Workspace) -> Result<Workspace> {
        self.store.save_workspace(&workspace)?;
        self.announce(ServerEvent::WorkspacesChanged);
        Ok(workspace)
    }

    /// Opens a folder unless it lies outside what this server may show.
    pub(crate) fn allowed_folder(&self, path: &Path) -> Result<Folder> {
        let folder = Folder::open(path)?;
        if let Some(documents) = &self.config.documents {
            let documents = Folder::open(documents)?;
            if !folder.root().starts_with(documents.root()) {
                return Err(LibraryError::OutsideWorkspace.into());
            }
        }
        Ok(folder)
    }
}
