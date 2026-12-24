//! Files as they are, for pictures and downloads.

use super::{Shared, in_project};
use crate::error::Result;
use axum::{
    extract::{Path, Query, State},
    http::{HeaderName, header},
    response::IntoResponse,
};
use model::file::file_name;
use percent_encoding::{NON_ALPHANUMERIC, utf8_percent_encode};
use serde::Deserialize;
use uuid::Uuid;

#[derive(Deserialize)]
pub struct Raw {
    path: String,
    #[serde(default)]
    download: bool,
}

pub async fn serve(State(app): Shared, Path(id): Path<Uuid>, Query(raw): Query<Raw>) -> Result<impl IntoResponse> {
    in_project(app, id, move |app, project| {
        // Who wants to have the file gets the file itself.
        let foreign = pictures::Foreign::detect(&raw.path).filter(|_| !raw.download);
        let bytes = if foreign.is_some() {
            app.documents.picture(project, &raw.path)?.to_vec()
        } else {
            library::read_bytes(&project.folder, &raw.path)?
        };
        let kind = if foreign.is_some() { pictures::content_type(&bytes) } else { content_type(&raw.path) };
        let name = utf8_percent_encode(file_name(&raw.path), NON_ALPHANUMERIC).to_string();
        let disposition = if raw.download { "attachment" } else { "inline" };
        let headers = [
            (header::CONTENT_TYPE, kind.to_owned()),
            (header::CONTENT_DISPOSITION, format!("{disposition}; filename*=UTF-8''{name}")),
            (header::CACHE_CONTROL, "no-cache".to_owned()),
            document_policy(),
        ];
        Ok((headers, bytes))
    })
    .await
}

/// An SVG or a book page opened by itself could otherwise act as a page of this app.
pub fn document_policy() -> (HeaderName, String) {
    let policy = "default-src 'none'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; \
                  font-src 'self' data:; media-src 'self'; form-action 'none'; base-uri 'none'; sandbox allow-same-origin";
    (header::CONTENT_SECURITY_POLICY, policy.to_owned())
}

pub fn content_type(path: &str) -> &'static str {
    let extension = path.rsplit('.').next().unwrap_or_default().to_lowercase();
    match extension.as_str() {
        "pdf" => "application/pdf",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "bmp" => "image/bmp",
        "svg" => "image/svg+xml",
        "tif" | "tiff" => "image/tiff",
        "heic" | "heif" => "image/heic",
        "rtf" => "application/rtf",
        "epub" => "application/epub+zip",
        "json" => "application/json",
        "md" | "txt" | "text" | "markdown" => "text/plain; charset=utf-8",
        "xhtml" | "xml" => "application/xhtml+xml",
        "html" | "htm" => "text/html; charset=utf-8",
        "css" => "text/css; charset=utf-8",
        "ttf" => "font/ttf",
        "otf" => "font/otf",
        "woff" => "font/woff",
        "woff2" => "font/woff2",
        "mp3" => "audio/mpeg",
        "mp4" => "video/mp4",
        _ => "application/octet-stream",
    }
}
