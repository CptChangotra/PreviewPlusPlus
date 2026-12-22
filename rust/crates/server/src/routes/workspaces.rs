//! Workspaces, their open tabs, and choosing folders for them.

use super::{Shared, blocking};
use crate::{
    error::{AppError, Result},
    opening::Opened,
};
use axum::{
    Json,
    extract::{Path, Query, State},
};
use library::LibraryError;
use model::{
    app::ErrorCode,
    event::ServerEvent,
    session::Session,
    workspace::{FolderListing, NewWorkspace, Workspace, WorkspaceUpdate},
};
use serde::Deserialize;
use std::path::{Path as FilePath, PathBuf};
use uuid::Uuid;

pub async fn list(State(app): Shared) -> Result<Json<Vec<Workspace>>> {
    blocking(move || Ok(Json(app.store.workspaces()?))).await
}

pub async fn create(State(app): Shared, Json(new): Json<NewWorkspace>) -> Result<Json<Workspace>> {
    blocking(move || Ok(Json(app.folder_workspace(FilePath::new(&new.root), &new.name, new.color)?))).await
}

pub async fn update(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(change): Json<WorkspaceUpdate>,
) -> Result<Json<Workspace>> {
    blocking(move || {
        let mut workspace = app
            .store
            .workspace(id)?
            .ok_or_else(|| AppError::new(ErrorCode::NotFound, "That workspace no longer exists."))?;
        if let Some(name) = change.name.map(|name| name.trim().to_owned()).filter(|name| !name.is_empty()) {
            workspace.name = name;
        }
        workspace.color = change.color.unwrap_or(workspace.color);
        app.store.save_workspace(&workspace)?;
        app.announce(ServerEvent::WorkspacesChanged);
        Ok(Json(workspace))
    })
    .await
}

/// Forgets a workspace. Its folder is not touched.
pub async fn remove(State(app): Shared, Path(id): Path<Uuid>) -> Result<()> {
    blocking(move || {
        app.store.delete_workspace(id)?;
        app.projects.close(id);
        app.announce(ServerEvent::WorkspacesChanged);
        Ok(())
    })
    .await
}

pub async fn session(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<Session>> {
    blocking(move || {
        // Whoever asks for the tabs is about to look at them.
        app.store.mark_used(id)?;
        Ok(Json(app.store.session(id)?))
    })
    .await
}

pub async fn save_session(State(app): Shared, Path(id): Path<Uuid>, Json(session): Json<Session>) -> Result<()> {
    blocking(move || Ok(app.store.save_session(id, &session)?)).await
}

#[derive(Deserialize)]
pub struct InFolder {
    path: Option<PathBuf>,
}

/// Subfolders to choose from, for when there is no native dialog.
pub async fn folders(State(app): Shared, Query(at): Query<InFolder>) -> Result<Json<FolderListing>> {
    blocking(move || {
        let top = app.config.documents.clone().unwrap_or_else(|| PathBuf::from("/"));
        let folder = app.allowed_folder(at.path.as_deref().unwrap_or(&top))?;
        let mut folders: Vec<String> = std::fs::read_dir(folder.root())
            .map_err(LibraryError::from)?
            .flatten()
            .filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_dir()))
            .filter_map(|entry| entry.file_name().into_string().ok())
            .filter(|name| !name.starts_with('.'))
            .collect();
        folders.sort_by_key(|name| name.to_lowercase());
        let parent = folder.root().parent().filter(|parent| app.allowed_folder(parent).is_ok());
        Ok(Json(FolderListing {
            path: folder.root().to_string_lossy().into_owned(),
            parent: parent.map(|parent| parent.to_string_lossy().into_owned()),
            folders,
        }))
    })
    .await
}

pub async fn pick_folder(State(app): Shared) -> Result<Json<Option<String>>> {
    blocking(move || Ok(Json(app.config.host.pick_folder().map(|path| path.to_string_lossy().into_owned())))).await
}

/// Asks for a document and says where it is.
pub async fn pick_document(State(app): Shared) -> Result<Json<Option<Opened>>> {
    blocking(move || Ok(Json(app.config.host.pick_document().map(|path| app.locate(&path)).transpose()?))).await
}

#[derive(Deserialize)]
pub struct Open {
    /// Absolute paths of documents and folders. Without any, the window just comes to the front.
    paths: Vec<PathBuf>,
}

/// Shows documents in the running app. Used when the app is started a second time.
pub async fn open(State(app): Shared, Json(open): Json<Open>) -> Result<()> {
    blocking(move || {
        app.config.host.come_to_front();
        open.paths.iter().try_for_each(|path| Ok(app.open(path)?))
    })
    .await
}
