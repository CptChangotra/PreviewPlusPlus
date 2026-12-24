//! PDFs.

use super::{At, Shared, in_project, notes::pattern};
use crate::{documents::Direction, error::Result};
use axum::{
    Json,
    extract::{Path, Query, State},
    http::header,
    response::IntoResponse,
};
use model::{
    document::FileVersion,
    file::FileOperationResult,
    pdf::{Annotation, ExportRequest, PageLink, PageMatches, PdfEditRequest, PdfInfo, TextLine},
    search::FindOptions,
};
use pdf::{PageImage, RenderOptions};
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
    /// Annotations to leave out, one per line.
    without: Option<String>,
}

pub async fn page(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(picture): Query<Picture>,
) -> Result<impl IntoResponse> {
    in_project(app, id, move |app, project| {
        let open = app.documents.pdf(project, &picture.path)?;
        let options = RenderOptions { scale: picture.scale, dark: picture.dark };
        let image = match picture.without {
            Some(missing) => {
                let missing = missing.split('\n').map(str::to_owned).collect();
                app.documents.without(&open, missing)?.render(picture.page, options)?
            }
            None => open.file.render(picture.page, options)?,
        };
        Ok(png(&image, picture.version.as_deref() == Some(open.version.0.as_str())))
    })
    .await
}

/// `is_current` means that the address says which version of the file it is about.
fn png(image: &PageImage, is_current: bool) -> impl IntoResponse + use<> {
    let caching = if is_current { "private, max-age=31536000, immutable" } else { "no-cache" };
    ([(header::CONTENT_TYPE, "image/png"), (header::CACHE_CONTROL, caching)], image.to_png())
}

#[derive(Deserialize)]
pub struct AtAnnotation {
    path: String,
    id: String,
    version: Option<String>,
}

/// The whole picture of a picture annotation, however it is turned and cropped.
pub async fn picture(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<AtAnnotation>,
) -> Result<impl IntoResponse> {
    in_project(app, id, move |app, project| {
        let open = app.documents.pdf(project, &at.path)?;
        let image = open.file.annotation_picture(&at.id)?;
        Ok(png(&image, at.version.as_deref() == Some(open.version.0.as_str())))
    })
    .await
}

pub async fn text(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<AtPage>) -> Result<Json<Vec<TextLine>>> {
    in_project(app, id, move |app, project| {
        let open = app.documents.pdf(project, &at.path)?;
        Ok(Json(app.documents.known_text(&open, at.page)?.unwrap_or_default()))
    })
    .await
}

pub async fn links(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<Json<Vec<PageLink>>> {
    in_project(app, id, move |app, project| Ok(Json(app.documents.pdf(project, &at.path)?.file.links()?))).await
}

#[derive(Deserialize)]
pub struct Find {
    path: String,
    query: String,
    #[serde(default)]
    match_case: bool,
    #[serde(default)]
    whole_word: bool,
    #[serde(default)]
    regex: bool,
    #[serde(default)]
    relaxed: bool,
    /// Only this scanned page, whose text is recognised first.
    scan: Option<usize>,
}

pub async fn search(State(app): Shared, Path(id): Path<Uuid>, Query(find): Query<Find>) -> Result<Json<PageMatches>> {
    in_project(app, id, move |app, project| {
        let Find { path, query, match_case, whole_word, regex, relaxed, scan } = find;
        let options = FindOptions { match_case, whole_word, regex, relaxed };
        let mut found = PageMatches::default();
        let Some(pattern) = pattern(&query, options)? else { return Ok(Json(found)) };
        if let Some(page) = scan {
            let lines = app.documents.recognize(project, &path, page)?;
            found.matches = pdf::find(&lines, page, &pattern);
            return Ok(Json(found));
        }
        let open = app.documents.pdf(project, &path)?;
        for page in 0..open.file.page_count() {
            match app.documents.known_text(&open, page)? {
                Some(lines) => found.matches.extend(pdf::find(&lines, page, &pattern)),
                None => found.scans.push(page),
            }
            if found.matches.len() >= MAX_MATCHES {
                break;
            }
        }
        found.matches.truncate(MAX_MATCHES);
        Ok(Json(found))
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

/// Writes a new file made from a PDF, which itself stays as it is.
pub async fn export(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
    Json(request): Json<ExportRequest>,
) -> Result<Json<FileOperationResult>> {
    in_project(app, id, move |app, project| {
        let path = app.documents.export(project, &at.path, &request)?;
        project.touch();
        Ok(Json(FileOperationResult { path: Some(path), trashed: None }))
    })
    .await
}
