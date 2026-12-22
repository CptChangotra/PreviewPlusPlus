//! The file tree.

use super::{At, Shared, in_project};
use crate::{
    documents,
    error::{AppError, Result},
};
use axum::{
    Json,
    body::Bytes,
    extract::{Path, Query, State},
};
use library::{create_file, create_folder, duplicate, move_to, read_tree, rename, write_new};
use model::{
    app::ErrorCode,
    document::{DocumentKind, StatusTag},
    file::{FileNode, FileOperation, FileOperationResult},
    pdf::PageStyle,
    search::SearchResults,
    workspace::WorkspaceKind,
};
use serde::Deserialize;
use uuid::Uuid;

pub async fn tree(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<Vec<FileNode>>> {
    in_project(app, id, move |app, project| {
        // A file opened on its own should not drag its whole folder into view.
        if project.kind == WorkspaceKind::Solo {
            return Ok(Json(Vec::new()));
        }
        Ok(Json(read_tree(&project.folder, &app.store.status_tags(id)?)?))
    })
    .await
}

pub async fn operate(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(operation): Json<FileOperation>,
) -> Result<Json<FileOperationResult>> {
    in_project(app, id, move |app, project| {
        let folder = &project.folder;
        let path = match operation {
            FileOperation::CreateFolder { parent, name } => Some(create_folder(folder, &parent, &name)?),
            FileOperation::CreateNote { parent, name } => Some(create_file(folder, &parent, &name, "md", b"")?),
            FileOperation::CreatePdf { parent, name } => {
                let page = pdf::create::blank(PageStyle::Blank)?;
                Some(create_file(folder, &parent, &name, "pdf", &page)?)
            }
            FileOperation::Duplicate { path } => Some(duplicate(folder, &path)?),
            FileOperation::Rename { path, name } => {
                let renamed = rename(folder, &path, &name)?;
                app.store.move_status_tags(id, &path, &renamed)?;
                Some(renamed)
            }
            FileOperation::Move { path, folder: destination } => {
                let moved = move_to(folder, &path, &destination)?;
                app.store.move_status_tags(id, &path, &moved)?;
                Some(moved)
            }
            FileOperation::Trash { path } => {
                app.config.trash.discard(folder, &path)?;
                None
            }
        };
        project.touch();
        Ok(Json(FileOperationResult { path }))
    })
    .await
}

#[derive(Deserialize)]
pub struct Upload {
    folder: String,
    name: String,
}

/// Copies a file in from the user's computer. The body is the file.
pub async fn upload(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(upload): Query<Upload>,
    body: Bytes,
) -> Result<Json<FileOperationResult>> {
    if DocumentKind::detect(&upload.name).is_none() {
        // It would take up space without ever being shown.
        let message = format!("“{}” is not a kind of file the app can show.", upload.name);
        return Err(AppError::new(ErrorCode::Unsupported, message));
    }
    in_project(app, id, move |_, project| {
        // Pasted pictures go to a folder that may not exist yet.
        if project.folder.existing(&upload.folder).is_err() {
            let (parent, name) = upload.folder.rsplit_once('/').unwrap_or(("", &upload.folder));
            create_folder(&project.folder, parent, name)?;
        }
        let path = write_new(&project.folder, &upload.folder, &upload.name, &body)?;
        project.touch();
        Ok(Json(FileOperationResult { path: Some(path) }))
    })
    .await
}

pub async fn set_tag(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
    Json(tag): Json<Option<StatusTag>>,
) -> Result<()> {
    in_project(app, id, move |app, project| {
        project.folder.existing(&at.path)?;
        Ok(app.store.set_status_tag(id, &at.path, tag)?)
    })
    .await
}

pub async fn reveal(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<()> {
    in_project(app, id, move |app, project| {
        app.config.host.reveal(&project.folder.existing(&at.path)?);
        Ok(())
    })
    .await
}

#[derive(Deserialize)]
pub struct Search {
    query: String,
}

pub async fn search(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(search): Query<Search>,
) -> Result<Json<SearchResults>> {
    in_project(app, id, move |app, project| Ok(Json(documents::search(&app.documents, project, &search.query)?))).await
}
