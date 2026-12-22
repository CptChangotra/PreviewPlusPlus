//! PDFs.

use super::{At, Shared, in_project};
use crate::{documents::Direction, error::Result};
use axum::{
    Json,
    extract::{Path, Query, State},
    http::header,
    response::IntoResponse,
};
use library::LibraryError;
use model::{
    document::FileVersion,
    file::{FileOperationResult, file_stem, parent_of},
    pdf::{Annotation, PageLink, PageMatch, PdfEditRequest, PdfInfo, RedactionRequest, TextLine},
};
use pdf::RenderOptions;
use serde::Deserialize;
use uuid::Uuid;

const MAX_MATCHES: usize = 1_000;

#[derive(Deserialize)]
pub struct AtPage {
    pub path: String,
    pub page: usize,
}

pub async fn info(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<Json<PdfInfo>> {
    in_project(app, id, move |app, project| Ok(Json(app.documents.pdf_info(project, &at.path)?))).await
}

#[derive(Deserialize)]
pub struct Picture {
    path: String,
    page: usize,
    scale: f32,
    #[serde(default)]
    dark: bool,
    /// Names the content the address stands for, which makes the answer cacheable for good.
    version: Option<String>,
}

pub async fn page(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(picture): Query<Picture>,
) -> Result<impl IntoResponse> {
    in_project(app, id, move |app, project| {
        let open = app.documents.pdf(project, &picture.path)?;
        let options = RenderOptions { scale: picture.scale, dark: picture.dark };
        let png = open.file.render(picture.page, options)?.to_png();
        let is_current = picture.version.is_some_and(|version| version == open.version.0);
        let caching = if is_current { "private, max-age=31536000, immutable" } else { "no-cache" };
        Ok(([(header::CONTENT_TYPE, "image/png"), (header::CACHE_CONTROL, caching)], png))
    })
    .await
}

pub async fn text(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<AtPage>) -> Result<Json<Vec<TextLine>>> {
    in_project(app, id, move |app, project| {
        let open = app.documents.pdf(project, &at.path)?;
        let lines = open.file.text(at.page)?;
        if lines.is_empty() {
            return Ok(Json(app.documents.recognized.load(&open.version, at.page).unwrap_or_default()));
        }
        Ok(Json(lines))
    })
    .await
}

pub async fn links(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<AtPage>) -> Result<Json<Vec<PageLink>>> {
    in_project(app, id, move |app, project| Ok(Json(app.documents.pdf(project, &at.path)?.file.links(at.page)?))).await
}

#[derive(Deserialize)]
pub struct Find {
    path: String,
    query: String,
}

pub async fn search(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(find): Query<Find>,
) -> Result<Json<Vec<PageMatch>>> {
    in_project(app, id, move |app, project| {
        let open = app.documents.pdf(project, &find.path)?;
        Ok(Json(open.file.search(&find.query, MAX_MATCHES)))
    })
    .await
}

pub async fn annotations(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
) -> Result<Json<Vec<Annotation>>> {
    in_project(app, id, move |app, project| Ok(Json(app.documents.pdf(project, &at.path)?.file.annotations()?))).await
}

pub async fn edit(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
    Json(request): Json<PdfEditRequest>,
) -> Result<Json<PdfInfo>> {
    in_project(app, id, move |app, project| {
        Ok(Json(app.documents.edit_pdf(project, &at.path, &request.base, &request.edit)?))
    })
    .await
}

pub async fn undo(shared: Shared, id: Path<Uuid>, at: Query<At>, base: Json<FileVersion>) -> Result<Json<PdfInfo>> {
    step(shared, id, at, base, Direction::Undo).await
}

pub async fn redo(shared: Shared, id: Path<Uuid>, at: Query<At>, base: Json<FileVersion>) -> Result<Json<PdfInfo>> {
    step(shared, id, at, base, Direction::Redo).await
}

async fn step(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
    Json(base): Json<FileVersion>,
    direction: Direction,
) -> Result<Json<PdfInfo>> {
    in_project(app, id, move |app, project| Ok(Json(app.documents.step_pdf(project, &at.path, &base, direction)?)))
        .await
}

/// Writes a redacted copy beside the original, which stays as it is.
pub async fn redact(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
    Json(request): Json<RedactionRequest>,
) -> Result<Json<FileOperationResult>> {
    in_project(app, id, move |app, project| {
        let open = app.documents.pdf(project, &at.path)?;
        // Marks placed on an older version might no longer cover what they were meant to.
        if open.version != request.base {
            return Err(LibraryError::Conflict.into());
        }
        let copy = pdf::redact::export(&open.file, &request.marks)?;
        let name = format!("{} (redacted).pdf", file_stem(&at.path));
        let path = library::write_new(&project.folder, parent_of(&at.path), &name, &copy)?;
        project.touch();
        Ok(Json(FileOperationResult { path: Some(path) }))
    })
    .await
}
