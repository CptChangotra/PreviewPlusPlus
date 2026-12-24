//! The HTTP interface. Each file covers one part of the app.

mod app;
mod books;
mod files;
mod links;
mod notes;
mod pdfs;
mod raw;
mod recognition;
mod updates;
mod workspaces;

use crate::{
    App, access, assets,
    error::{AppError, Result},
    projects::Project,
};
use axum::{
    Router,
    extract::DefaultBodyLimit,
    middleware,
    routing::{get, patch, post, put},
};
use serde::Deserialize;
use std::sync::Arc;
use tower_http::compression::CompressionLayer;
use uuid::Uuid;

/// Large enough for a scanned book, small enough to fit in memory.
const MAX_UPLOAD_BYTES: usize = 512 * 1024 * 1024;

type Shared = axum::extract::State<Arc<App>>;

/// The document a request is about.
#[derive(Deserialize)]
struct At {
    path: String,
}

pub fn router(app: Arc<App>) -> Router {
    let api = Router::new()
        .route("/login", post(access::login))
        .route("/logout", post(access::logout))
        .route("/capabilities", get(app::capabilities))
        .route("/events", get(app::events))
        .route("/settings", get(app::settings).put(app::save_settings))
        .nest("/update", update_routes())
        .route("/folders", get(workspaces::folders))
        .route("/open", post(workspaces::open))
        .route("/dialogs/folder", post(workspaces::pick_folder))
        .route("/dialogs/document", post(workspaces::pick_document))
        .route("/workspaces", get(workspaces::list).post(workspaces::create))
        .route("/workspaces/{id}", patch(workspaces::update).delete(workspaces::remove))
        .nest("/workspaces/{id}", workspace_routes())
        .layer(DefaultBodyLimit::max(MAX_UPLOAD_BYTES));
    let ui = Router::new().fallback(get(assets::serve)).layer(CompressionLayer::new());
    Router::new()
        .nest("/api", api)
        .merge(ui)
        .layer(middleware::from_fn_with_state(app.clone(), access::guard))
        .with_state(app)
}

fn update_routes() -> Router<Arc<App>> {
    Router::new()
        .route("/check", post(updates::check))
        .route("/download", post(updates::download))
        .route("/stop", post(updates::stop))
        .route("/put-off", post(updates::put_off))
        .route("/install", post(updates::install))
        .route("/retry", post(updates::retry))
        .route("/restart", post(updates::restart))
}

fn workspace_routes() -> Router<Arc<App>> {
    Router::new()
        .route("/session", get(workspaces::session).put(workspaces::save_session))
        .route("/tree", get(files::tree))
        .route("/files", post(files::operate))
        .route("/upload", post(files::upload))
        .route("/tag", put(files::set_tag))
        .route("/reveal", post(files::reveal))
        .route("/raw", get(raw::serve))
        .route("/text", get(notes::read).put(notes::save))
        .route("/render", post(notes::render))
        .route("/resolve", get(links::resolve))
        .route("/backlinks", get(links::backlinks))
        .route("/tags", get(links::tags))
        .route("/tagged", get(links::tagged))
        .route("/graph", get(links::graph))
        .route("/search", get(files::search))
        .route("/pdf/info", get(pdfs::info))
        .route("/pdf/page", get(pdfs::page))
        .route("/pdf/text", get(pdfs::text))
        .route("/pdf/links", get(pdfs::links))
        .route("/pdf/search", get(pdfs::search))
        .route("/pdf/annotations", get(pdfs::annotations))
        .route("/pdf/edit", post(pdfs::edit))
        .route("/pdf/undo", post(pdfs::undo))
        .route("/pdf/redo", post(pdfs::redo))
        .route("/pdf/redact", post(pdfs::redact))
        .route("/pdf/recognize", post(recognition::recognize))
        .route("/book/info", get(books::info))
        .route("/book/files/{book}/{*href}", get(books::file))
}

/// Runs `work` where it may take its time without holding up other requests.
async fn blocking<T: Send + 'static>(work: impl FnOnce() -> Result<T> + Send + 'static) -> Result<T> {
    tokio::task::spawn_blocking(work).await.map_err(AppError::from)?
}

/// The same, with the workspace a request is about.
async fn in_project<T: Send + 'static>(
    app: Arc<App>,
    id: Uuid,
    work: impl FnOnce(&App, &Project) -> Result<T> + Send + 'static,
) -> Result<T> {
    blocking(move || work(&app, &*app.projects.get(&app.store, id)?)).await
}
