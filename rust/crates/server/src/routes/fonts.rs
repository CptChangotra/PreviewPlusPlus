//! The fonts of the computer that the files are on. Text on a page has to look the same everywhere.

use super::blocking;
use crate::error::{AppError, Result};
use axum::{Json, extract::Path, http::header, response::IntoResponse};
use fonts::Library;
use model::{app::ErrorCode, font::InstalledFont};

pub async fn list() -> Result<Json<Vec<InstalledFont>>> {
    blocking(|| Ok(Json(Library::installed().list()))).await
}

/// The font that text in the font `name` is written with, if that one is missing.
pub async fn stand_in(Path(name): Path<String>) -> Result<Json<InstalledFont>> {
    blocking(move || Ok(Json(Library::installed().stand_in(&name)))).await
}

pub async fn file(Path(name): Path<String>) -> Result<impl IntoResponse> {
    blocking(move || {
        let missing = || AppError::new(ErrorCode::NotFound, "This font is not installed.");
        let bytes = Library::installed().file(&name).ok_or_else(missing)?;
        let kind = if bytes.starts_with(b"OTTO") { "font/otf" } else { "font/ttf" };
        Ok(([(header::CONTENT_TYPE, kind), (header::CACHE_CONTROL, "private, max-age=86400")], bytes))
    })
    .await
}
