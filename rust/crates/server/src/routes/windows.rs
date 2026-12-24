//! Windows, the dialogs above them, and what was open before.

use super::{Shared, blocking};
use crate::{error::Result, windows::now};
use axum::{
    Json,
    extract::{Path, Query, State},
};
use model::{
    recent::Recent,
    window::{ClosedWindow, Start, Wish},
};
use serde::Deserialize;
use std::path::PathBuf;
use uuid::Uuid;

/// Opens a window of the desktop app. A browser does that by itself.
pub async fn open(State(app): Shared, Json(start): Json<Start>) {
    match start {
        Start::Place(place) => app.show(place),
        start => app.config.host.open_window(start),
    }
}

/// Another window for a place that may be on screen already.
pub async fn open_another(State(app): Shared, Json(place): Json<Uuid>) {
    app.config.host.open_window(Start::Place(place));
}

/// A window says what it shows.
pub async fn shows(State(app): Shared, Path(window): Path<Uuid>, Json(place): Json<Option<Uuid>>) -> Result<()> {
    blocking(move || app.window_shows(window, place)).await
}

pub async fn last_closed(State(app): Shared) -> Result<Json<Option<ClosedWindow>>> {
    blocking(move || Ok(Json(app.last_closed_window()?))).await
}

/// The page of a window has saved everything, or the user wants to keep the window.
pub async fn closing(State(app): Shared, Path(window): Path<Uuid>, Json(may_close): Json<bool>) {
    if may_close { app.config.host.close_window(window) } else { app.config.host.keep_window(window) }
}

/// Used when the app is started a second time.
pub async fn fulfil(State(app): Shared, Json(wishes): Json<Vec<Wish>>) -> Result<()> {
    blocking(move || {
        app.fulfil(wishes);
        Ok(())
    })
    .await
}

#[derive(Deserialize)]
pub struct StartIn {
    folder: Option<PathBuf>,
}

pub async fn pick_folder(State(app): Shared, Query(start): Query<StartIn>) -> Result<Json<Option<String>>> {
    blocking(move || {
        let picked = app.config.host.pick_folder(start.folder.as_deref());
        Ok(Json(picked.map(|path| path.to_string_lossy().into_owned())))
    })
    .await
}

pub async fn pick_documents(State(app): Shared, Query(start): Query<StartIn>) -> Result<Json<Vec<String>>> {
    blocking(move || {
        let picked = app.config.host.pick_documents(start.folder.as_deref());
        // Tabs and lists know files by their real paths.
        let real = |path: PathBuf| path.canonicalize().unwrap_or(path).to_string_lossy().into_owned();
        Ok(Json(picked.into_iter().map(real).collect()))
    })
    .await
}

#[derive(Deserialize)]
pub struct Document {
    path: PathBuf,
}

/// Shows a file in the file manager, whatever it belongs to.
pub async fn reveal(State(app): Shared, Query(document): Query<Document>) {
    app.config.host.reveal(&[document.path]);
}

/// Files that are gone are left out.
pub async fn recents(State(app): Shared) -> Result<Json<Vec<Recent>>> {
    blocking(move || {
        let mut recents = app.store.recents()?;
        recents.retain(|recent| std::path::Path::new(&recent.path).is_file());
        Ok(Json(recents))
    })
    .await
}

pub async fn remember_recent(State(app): Shared, Json(recent): Json<Recent>) -> Result<()> {
    blocking(move || {
        app.documents(std::slice::from_ref(&recent.path))?;
        Ok(app.store.remember_recent(&Recent { opened: now(), ..recent })?)
    })
    .await
}

#[derive(Deserialize)]
pub struct Forget {
    path: String,
}

pub async fn forget_recent(State(app): Shared, Query(forget): Query<Forget>) -> Result<()> {
    blocking(move || Ok(app.store.forget_recent(&forget.path)?)).await
}
