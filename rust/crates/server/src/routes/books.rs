//! EPUB books.

use super::{
    At, Shared, in_project,
    raw::{content_type, document_policy},
};
use crate::error::Result;
use axum::{
    Json,
    extract::{Path, Query, State},
    http::header,
    response::IntoResponse,
};
use epub::EpubFile;
use model::epub::Book;
use uuid::Uuid;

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
            // Books can neither run scripts nor go online.
            document_policy(),
        ];
        Ok((headers, bytes))
    })
    .await
}
