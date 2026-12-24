//! The UI, built into the program so that there is a single file to install.

use crate::App;
use axum::{
    extract::State,
    http::{HeaderMap, StatusCode, Uri, header},
    response::{Html, IntoResponse, Response},
};
use model::window::Start;
use rust_embed::RustEmbed;
use std::sync::Arc;

#[derive(RustEmbed)]
#[folder = "../ui/dist"]
struct Files;

/// One of the UI's own scripts or styles.
pub fn text_of(path: &str) -> Option<String> {
    Files::get(path.trim_start_matches('/')).and_then(|file| String::from_utf8(file.data.into_owned()).ok())
}

const NOT_BUILT: &str = "<h1>The UI has not been built</h1><p>Run <code>cargo xtask ui</code>, then start again.</p>";

pub async fn serve(State(app): State<Arc<App>>, uri: Uri, request: HeaderMap) -> Response {
    let path = uri.path().trim_start_matches('/');
    match Files::get(path) {
        Some(file) if !path.is_empty() && path != "index.html" => {
            let version = format!("\"{}\"", hex(&file.metadata.sha256_hash()[..16]));
            let is_known = request.get(header::IF_NONE_MATCH).is_some_and(|known| known == version.as_str());
            let headers = [
                (header::CONTENT_TYPE, file.metadata.mimetype().to_owned()),
                // Names stay the same between versions, so browsers check back each time.
                (header::CACHE_CONTROL, "no-cache".to_owned()),
                (header::ETAG, version),
            ];
            if is_known {
                (StatusCode::NOT_MODIFIED, headers).into_response()
            } else {
                (headers, file.data).into_response()
            }
        }
        // Anything with an extension was meant to be a file.
        _ if path.contains('.') && path != "index.html" => StatusCode::NOT_FOUND.into_response(),
        _ => page(&app, Start::parse(uri.query().unwrap_or_default())),
    }
}

fn page(app: &App, start: Start) -> Response {
    let Some(page) = Files::get("index.html") else {
        return (StatusCode::SERVICE_UNAVAILABLE, Html(NOT_BUILT)).into_response();
    };
    let remote = app.store.settings().is_ok_and(|settings| settings.notes.remote_images);
    let headers = [
        (header::CONTENT_TYPE, "text/html; charset=utf-8".to_owned()),
        (header::CACHE_CONTROL, "no-cache".to_owned()),
        (header::CONTENT_SECURITY_POLICY, policy(remote, matches!(start, Start::Floating(_)))),
    ];
    (headers, page.data).into_response()
}

/// Keeps the app offline: even if hostile content got past the sanitiser, it could neither
/// run scripts of its own nor send anything anywhere.
///
/// Only the page that floats may be part of another one, which has to be a page of the app as
/// well: that is how a browser lets it float.
fn policy(remote_images: bool, is_floating: bool) -> String {
    let images = if remote_images { " https: http:" } else { "" };
    let outside = if is_floating { "'self'" } else { "'none'" };
    format!(
        "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; \
         img-src 'self' data: blob:{images}; font-src 'self' data:; connect-src 'self'; frame-src 'self'; \
         base-uri 'none'; form-action 'none'; frame-ancestors {outside}"
    )
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}
