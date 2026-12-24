//! EPUB books.

use super::{At, Shared, in_project, notes::pattern, raw::content_type};
use crate::{error::Result, projects::Project};
use axum::{
    Json,
    extract::{Path, Query, State},
    http::header,
    response::IntoResponse,
};
use epub::EpubFile;
use model::{
    book::{Book, BookMark, BookMatch, BookMemory, BookState},
    search::FindOptions,
};
use serde::Deserialize;
use uuid::Uuid;

const MAX_MATCHES: usize = 10_000;

/// Books can neither run scripts nor go online.
///
/// Forbidding scripts with `sandbox` as well would go too far: WebKit then no longer tells the app
/// about keys and clicks on the page either (https://bugs.webkit.org/show_bug.cgi?id=218086).
const POLICY: &str = "default-src 'none'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; \
                      font-src 'self' data:; media-src 'self'; form-action 'none'; base-uri 'none'";

pub async fn info(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<Json<Book>> {
    in_project(app, id, move |_, project| Ok(Json(EpubFile::open(&project.folder.existing(&at.path)?)?.book))).await
}

/// One file inside a book. The address ends in the file's own path, so that
/// the relative links between a book's pages, pictures and styles just work.
pub async fn file(
    State(app): Shared,
    Path((id, book, href)): Path<(Uuid, String, String)>,
) -> Result<impl IntoResponse> {
    in_project(app, id, move |_, project| {
        let bytes = EpubFile::open(&project.folder.existing(&book)?)?.file(&href)?;
        let headers = [
            (header::CONTENT_TYPE, content_type(&href).to_owned()),
            (header::CACHE_CONTROL, "no-cache".to_owned()),
            (header::CONTENT_SECURITY_POLICY, POLICY.to_owned()),
        ];
        Ok((headers, bytes))
    })
    .await
}

#[derive(Deserialize)]
pub struct Find {
    path: String,
    query: String,
    match_case: bool,
    whole_word: bool,
    regex: bool,
    relaxed: bool,
}

pub async fn search(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(find): Query<Find>,
) -> Result<Json<Vec<BookMatch>>> {
    in_project(app, id, move |_, project| {
        let Find { path, query, match_case, whole_word, regex, relaxed } = find;
        let options = FindOptions { match_case, whole_word, regex, relaxed };
        let Some(pattern) = pattern(&query, options)? else { return Ok(Json(Vec::new())) };
        Ok(Json(EpubFile::open(&project.folder.existing(&path)?)?.find(&pattern, MAX_MATCHES)))
    })
    .await
}

pub async fn memory(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<Json<BookMemory>> {
    in_project(app, id, move |app, project| Ok(Json(app.store.book(&known(project, &at.path)?)?))).await
}

pub async fn save_state(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
    Json(state): Json<BookState>,
) -> Result<Json<()>> {
    in_project(app, id, move |app, project| Ok(Json(app.store.save_book_state(&known(project, &at.path)?, &state)?)))
        .await
}

pub async fn save_mark(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
    Json(mark): Json<BookMark>,
) -> Result<Json<()>> {
    in_project(app, id, move |app, project| Ok(Json(app.store.save_book_mark(&known(project, &at.path)?, &mark)?)))
        .await
}

#[derive(Deserialize)]
pub struct MarkId {
    id: Uuid,
}

pub async fn delete_mark(State(app): Shared, Path(id): Path<Uuid>, Query(mark): Query<MarkId>) -> Result<Json<()>> {
    in_project(app, id, move |app, _| Ok(Json(app.store.delete_book_mark(mark.id)?))).await
}

/// The same book is the same one in every workspace.
fn known(project: &Project, path: &str) -> Result<String> {
    Ok(project.folder.existing(path)?.to_string_lossy().into_owned())
}
