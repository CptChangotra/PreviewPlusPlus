//! The HTTP interface. Each file covers one part of the app.

mod app;
mod books;
mod elsewhere;
mod files;
mod floating;
mod fonts;
mod links;
mod notes;
mod pdfs;
mod practice;
mod raw;
mod recognition;
mod signatures;
mod terminal;
mod updates;
mod windows;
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
    routing::{delete, get, patch, post, put},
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
        .route("/open", post(windows::fulfil))
        .route("/dialogs/folder", post(windows::pick_folder))
        .route("/dialogs/documents", post(windows::pick_documents))
        .route("/windows", post(windows::open))
        .route("/windows/another", post(windows::open_another))
        .route("/windows/closed", get(windows::last_closed))
        .route("/windows/{window}", put(windows::shows))
        .route("/windows/{window}/closing", put(windows::closing))
        .route("/floating", post(floating::open))
        .route("/floating/{id}", get(floating::find).delete(floating::close))
        .route("/floating/{id}/follow", post(floating::follow))
        .route("/reveal", post(windows::reveal))
        .route("/copied", get(elsewhere::has_copied))
        .route("/computer", get(elsewhere::search_computer))
        .route("/fonts", get(fonts::list))
        .route("/fonts/{name}", get(fonts::file))
        .route("/fonts/{name}/stand-in", get(fonts::stand_in))
        .route("/signatures", get(signatures::list).post(signatures::add))
        .route("/signatures/import", post(signatures::import))
        .route("/signatures/{id}", delete(signatures::delete))
        .route("/terminal", get(terminal::open))
        .route("/terminal/follow", post(terminal::follow))
        .route("/recents", get(windows::recents).put(windows::remember_recent).delete(windows::forget_recent))
        .route("/documents", post(files::create_anywhere))
        .route("/groups", post(workspaces::create_group))
        .route("/solo", post(workspaces::create_solo))
        .route("/practice", post(practice::open))
        .route("/workspaces", get(workspaces::list).post(workspaces::create))
        .route("/workspaces/{id}", patch(workspaces::update).delete(workspaces::remove))
        .nest("/workspaces/{id}", workspace_routes())
        .layer(DefaultBodyLimit::max(MAX_UPLOAD_BYTES));
    // On the same computer, packing the interface takes far longer than handing it over as it is.
    let mut ui = Router::new().fallback(get(assets::serve));
    if app.config.access.is_from_afar() {
        ui = ui.layer(CompressionLayer::new());
    }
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
        .route("/pause", post(updates::pause))
        .route("/resume", post(updates::resume))
        .route("/stop", post(updates::stop))
        .route("/put-off", post(updates::put_off))
        .route("/install", post(updates::install))
        .route("/retry", post(updates::retry))
        .route("/restart", post(updates::restart))
}

fn workspace_routes() -> Router<Arc<App>> {
    Router::new()
        .route("/session", get(workspaces::session).put(workspaces::save_session))
        .route("/listed", put(workspaces::list_files).delete(workspaces::unlist_files))
        .route("/tree", get(files::tree))
        .route("/files", post(files::operate))
        .route("/upload", post(files::upload))
        .route("/tag", put(files::set_tag))
        .route("/reveal", post(elsewhere::reveal))
        .route("/info", post(elsewhere::show_info))
        .route("/copied", post(elsewhere::copy))
        .route("/paste", post(elsewhere::paste_into))
        .route("/apps", get(elsewhere::apps))
        .route("/open-with", post(elsewhere::open_with))
        .route("/open-terminal", post(elsewhere::open_terminal))
        .route("/raw", get(raw::serve))
        .route("/text", get(notes::read).put(notes::save))
        .route("/render", post(notes::render))
        .route("/find", post(notes::find))
        .route("/resolve", get(links::resolve))
        .route("/backlinks", get(links::backlinks))
        .route("/tags", get(links::tags))
        .route("/tagged", get(links::tagged))
        .route("/graph", get(links::graph))
        .route("/graph/places", get(links::graph_places).put(links::save_graph_places))
        .route("/search", post(files::search))
        .route("/excerpt", get(files::excerpt))
        .route("/pdf/info", get(pdfs::info))
        .route("/pdf/page", get(pdfs::page))
        .route("/pdf/text", get(pdfs::text))
        .route("/pdf/links", get(pdfs::links))
        .route("/pdf/search", get(pdfs::search))
        .route("/pdf/annotations", get(pdfs::annotations))
        .route("/pdf/picture", get(pdfs::picture))
        .route("/pdf/edit", post(pdfs::edit))
        .route("/pdf/undo", post(pdfs::undo))
        .route("/pdf/redo", post(pdfs::redo))
        .route("/pdf/export", post(pdfs::export))
        .route("/pdf/recognize", post(recognition::recognize))
        .route("/book/info", get(books::info))
        .route("/book/files/{book}/{*href}", get(books::file))
        .route("/book/search", get(books::search))
        .route("/book/memory", get(books::memory).put(books::save_state))
        .route("/book/marks", put(books::save_mark).delete(books::delete_mark))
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
