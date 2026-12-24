//! Workspaces, groups and Solo windows, their open tabs, and choosing folders for them.

use super::{Shared, blocking};
use crate::{error::Result, opening::free_name};
use axum::{
    Json,
    extract::{Path, Query, State},
};
use library::LibraryError;
use model::{
    event::ServerEvent,
    session::Session,
    workspace::{
        FolderListing, ListedFiles, NewGroup, NewSolo, NewWorkspace, Workspace, WorkspaceKind, WorkspaceUpdate,
    },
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

pub async fn create_group(State(app): Shared, Json(new): Json<NewGroup>) -> Result<Json<Workspace>> {
    blocking(move || Ok(Json(app.group(new)?))).await
}

pub async fn create_solo(State(app): Shared, Json(new): Json<NewSolo>) -> Result<Json<Workspace>> {
    blocking(move || Ok(Json(app.solo(new)?))).await
}

pub async fn update(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(change): Json<WorkspaceUpdate>,
) -> Result<Json<Workspace>> {
    blocking(move || {
        let mut workspace = app.known(id)?;
        if let Some(name) = change.name.map(|name| name.trim().to_owned()).filter(|name| !name.is_empty())
            && name != workspace.name
        {
            workspace.name = free_name(&name, &app.store.workspaces()?, Some(id));
        }
        workspace.color = change.color.unwrap_or(workspace.color);
        if let Some(root) = change.root {
            workspace.root = app.new_root(id, FilePath::new(&root))?;
        }
        if let Some(parent) = change.parent.filter(|_| workspace.kind == WorkspaceKind::Group) {
            workspace.parent = Some(app.known(parent)?.id);
        }
        app.store.save_workspace(&workspace)?;
        // Its folder may be another one now, which its groups look into as well.
        app.projects.close_all();
        if change.move_by != 0 {
            app.store.move_workspace(id, change.move_by)?;
        }
        app.announce(ServerEvent::WorkspacesChanged);
        Ok(Json(workspace))
    })
    .await
}

/// Forgets a workspace with its groups. Its folder is not touched.
pub async fn remove(State(app): Shared, Path(id): Path<Uuid>) -> Result<()> {
    blocking(move || app.forget(id)).await
}

/// Adds files from anywhere.
pub async fn list_files(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(listed): Json<ListedFiles>,
) -> Result<Json<Workspace>> {
    blocking(move || {
        app.store.list_files(id, &app.documents(&listed.files)?)?;
        lists_changed(&app, id)
    })
    .await
}

/// Takes files off the list. They stay where they are.
pub async fn unlist_files(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(listed): Json<ListedFiles>,
) -> Result<Json<Workspace>> {
    blocking(move || {
        app.store.unlist_files(id, &listed.files)?;
        lists_changed(&app, id)
    })
    .await
}

fn lists_changed(app: &crate::App, id: Uuid) -> Result<Json<Workspace>> {
    app.projects.close(id);
    app.announce(ServerEvent::WorkspacesChanged);
    Ok(Json(app.known(id)?))
}

pub async fn session(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<Session>> {
    blocking(move || {
        // Whoever asks for the tabs is about to look at them.
        app.store.mark_used(id)?;
        if let Some(session) = app.store.session(id)? {
            return Ok(Json(session));
        }
        let kind = app.store.workspace(id)?.map_or(WorkspaceKind::Folder, |workspace| workspace.kind);
        Ok(Json(Session::starting(&app.store.settings()?.views, kind)))
    })
    .await
}

pub async fn save_session(State(app): Shared, Path(id): Path<Uuid>, Json(session): Json<Session>) -> Result<()> {
    blocking(move || {
        // A window may still be saving while another one deletes the workspace.
        if app.store.workspace(id)?.is_some() {
            app.store.save_session(id, &session)?;
        }
        Ok(())
    })
    .await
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
