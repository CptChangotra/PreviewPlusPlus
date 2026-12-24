//! The file tree.

use super::{At, Shared, blocking, in_project, notes::pattern};
use crate::{
    App, documents,
    error::{AppError, Result},
};
use axum::{
    Json,
    body::Bytes,
    extract::{Path, Query, State},
};
use library::{Folder, create_file, create_folder, duplicate, move_to, rename, with_extension, write_new};
use model::{
    app::ErrorCode,
    ask::Excerpt,
    document::{DocumentKind, StatusTag, tagged_name},
    event::ServerEvent,
    file::{FileNode, FileOperation, FileOperationResult, file_name},
    pdf::PageStyle,
    search::{SearchRequest, SearchResults},
};
use serde::Deserialize;
use uuid::Uuid;

pub async fn tree(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<Vec<FileNode>>> {
    in_project(app, id, move |app, project| Ok(Json(project.tree(&app.store.status_tags(id)?)?))).await
}

pub async fn operate(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(operation): Json<FileOperation>,
) -> Result<Json<FileOperationResult>> {
    in_project(app, id, move |app, project| {
        let folder = &project.folder;
        let mut trashed = None;
        let path = match operation {
            FileOperation::CreateFolder { .. }
            | FileOperation::CreateFile { .. }
            | FileOperation::CreateNote { .. }
            | FileOperation::CreatePdf { .. } => Some(create(folder, operation)?),
            FileOperation::Duplicate { path } => Some(duplicate(folder, &path)?),
            FileOperation::Rename { path, name } => {
                let tag = app.store.status_tags(id)?.get(&path).copied();
                let name = tagged_name(&with_extension(&folder.existing(&path)?, &name), None, tag);
                Some(rename_everywhere(app, folder, &path, &name)?)
            }
            FileOperation::Move { path, folder: destination } => {
                let before = folder.existing(&path)?;
                let moved = move_to(folder, &path, &destination)?;
                follow(app, folder, &before, &moved)?;
                Some(moved)
            }
            FileOperation::Trash { path } => {
                trashed = Some(app.trashed.keep(app.config.trash.discard(folder, &path)?));
                None
            }
            FileOperation::Restore { trashed } => folder.relative(&app.trashed.restore(trashed)?),
        };
        project.touch();
        Ok(Json(FileOperationResult { path, trashed }))
    })
    .await
}

fn rename_everywhere(app: &App, folder: &Folder, path: &str, name: &str) -> Result<String> {
    let before = folder.existing(path)?;
    let renamed = rename(folder, path, name)?;
    if renamed != path {
        follow(app, folder, &before, &renamed)?;
    }
    Ok(renamed)
}

/// Everyone who knows a file has to learn its new name.
fn follow(app: &App, folder: &Folder, from: &std::path::Path, to: &str) -> Result<()> {
    let to = folder.existing(to)?;
    let (from, to) = (from.to_string_lossy().into_owned(), to.to_string_lossy().into_owned());
    app.store.follow_move(&from, &to)?;
    app.projects.close_all();
    app.floating_moved(&from, &to)?;
    app.announce(ServerEvent::FileMoved { from, to });
    Ok(())
}

/// Makes a document in a folder that belongs to no workspace, and returns its absolute path.
pub async fn create_anywhere(State(app): Shared, Json(mut operation): Json<FileOperation>) -> Result<Json<String>> {
    blocking(move || {
        let (FileOperation::CreateNote { parent, .. } | FileOperation::CreatePdf { parent, .. }) = &mut operation
        else {
            return Err(AppError::new(ErrorCode::Invalid, "Only documents can be made without a workspace."));
        };
        let folder = app.allowed_folder(std::path::Path::new(&std::mem::take(parent)))?;
        let path = create(&folder, operation)?;
        Ok(Json(folder.root().join(path).to_string_lossy().into_owned()))
    })
    .await
}

fn create(folder: &Folder, operation: FileOperation) -> Result<String> {
    let read_only = || AppError::new(ErrorCode::Invalid, "The app can read these files, but not create them.");
    let path = match operation {
        FileOperation::CreateFolder { parent, name } => create_folder(folder, &parent, &name)?,
        FileOperation::CreateNote { parent, name } => create_file(folder, &parent, &name, "md", b"")?,
        FileOperation::CreatePdf { parent, name, style } => {
            create_file(folder, &parent, &name, "pdf", &pdf::create::blank(style)?)?
        }
        FileOperation::CreateFile { parent, name } => match DocumentKind::detect(&name) {
            None => create_file(folder, &parent, &name, "md", b"")?,
            Some(DocumentKind::Pdf) => {
                create_file(folder, &parent, &name, "pdf", &pdf::create::blank(PageStyle::Blank)?)?
            }
            Some(DocumentKind::Epub | DocumentKind::Image) => return Err(read_only()),
            Some(DocumentKind::Rtf) => create_file(folder, &parent, &name, "rtf", rtf::empty().as_bytes())?,
            Some(_) => {
                let extension = name.rsplit('.').next().unwrap_or_default().to_owned();
                create_file(folder, &parent, &name, &extension, b"")?
            }
        },
        _ => return Err(AppError::new(ErrorCode::Invalid, "That does not create anything.")),
    };
    Ok(path)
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
        Ok(Json(FileOperationResult { path: Some(path), trashed: None }))
    })
    .await
}

/// The name shows the tag as well, so it is not lost with the app's own data. Returns the new path.
pub async fn set_tag(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
    Json(tag): Json<Option<StatusTag>>,
) -> Result<Json<String>> {
    in_project(app, id, move |app, project| {
        let before = app.store.status_tags(id)?.get(&at.path).copied();
        let name = tagged_name(file_name(&at.path), before, tag);
        let path = rename_everywhere(app, &project.folder, &at.path, &name)?;
        app.store.set_status_tag(id, &path, tag)?;
        project.touch();
        Ok(Json(path))
    })
    .await
}

#[derive(Deserialize)]
pub struct Around {
    path: String,
    /// A page or a chapter.
    place: usize,
    /// How many characters there is room for.
    limit: usize,
}

/// The text a question is about.
pub async fn excerpt(State(app): Shared, Path(id): Path<Uuid>, Query(around): Query<Around>) -> Result<Json<Excerpt>> {
    in_project(app, id, move |app, project| {
        Ok(Json(documents::excerpt(&app.documents, project, &around.path, around.place, around.limit)?))
    })
    .await
}

/// One step of a search in all files.
pub async fn search(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(search): Json<SearchRequest>,
) -> Result<Json<SearchResults>> {
    in_project(app, id, move |app, project| {
        let Some(pattern) = pattern(&search.query, search.options)? else {
            return Ok(Json(SearchResults::default()));
        };
        Ok(Json(documents::search(&app.documents, project, &pattern, search.kind, &search.stage)?))
    })
    .await
}
