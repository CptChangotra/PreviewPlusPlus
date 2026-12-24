//! Files on their way to other apps and back: the clipboard, the file manager, "Open With". And
//! files anywhere on the computer.
//!
//! Swift: FileOperationHelpers.swift

use super::{At, Shared, blocking, in_project};
use crate::{App, error::Result};
use axum::{
    Json,
    extract::{Path, Query, State},
};
use library::{Folder, paste, places_in, search_places};
use model::{
    file::{OtherApp, Pasted},
    quick_open::FoundFile,
};
use serde::Deserialize;
use std::path::PathBuf;
use uuid::Uuid;

fn existing(folder: &Folder, paths: &[String]) -> Result<Vec<PathBuf>> {
    Ok(paths.iter().map(|path| folder.existing(path)).collect::<library::Result<_>>()?)
}

pub async fn reveal(State(app): Shared, Path(id): Path<Uuid>, Json(paths): Json<Vec<String>>) -> Result<()> {
    in_project(app, id, move |app, project| {
        app.config.host.reveal(&existing(&project.folder, &paths)?);
        Ok(())
    })
    .await
}

pub async fn show_info(State(app): Shared, Path(id): Path<Uuid>, Json(paths): Json<Vec<String>>) -> Result<()> {
    in_project(app, id, move |app, project| {
        app.config.host.show_info(&existing(&project.folder, &paths)?);
        Ok(())
    })
    .await
}

pub async fn copy(State(app): Shared, Path(id): Path<Uuid>, Json(paths): Json<Vec<String>>) -> Result<()> {
    in_project(app, id, move |app, project| {
        app.config.host.copy_files(existing(&project.folder, &paths)?);
        Ok(())
    })
    .await
}

/// Whether there are files on the clipboard.
pub async fn has_copied(State(app): Shared) -> Result<Json<bool>> {
    blocking(move || Ok(Json(!app.config.host.copied_files().is_empty()))).await
}

/// Puts copies of the files on the clipboard into a folder.
pub async fn paste_into(State(app): Shared, Path(id): Path<Uuid>, Query(folder): Query<At>) -> Result<Json<Pasted>> {
    in_project(app, id, move |app, project| {
        let mut pasted = Pasted::default();
        for source in app.config.host.copied_files() {
            match paste(&project.folder, &source, &folder.path) {
                Ok(path) => pasted.paths.push(path),
                Err(error) => {
                    let name = source.file_name().unwrap_or_default().to_string_lossy().into_owned();
                    pasted.failures.push((name, error.to_string()));
                }
            }
        }
        project.touch();
        Ok(Json(pasted))
    })
    .await
}

pub async fn apps(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<Json<Vec<OtherApp>>> {
    in_project(app, id, move |app, project| Ok(Json(app.config.host.apps_for(&project.folder.existing(&at.path)?))))
        .await
}

#[derive(Deserialize)]
pub struct With {
    path: String,
    app: String,
}

pub async fn open_with(State(app): Shared, Path(id): Path<Uuid>, Query(with): Query<With>) -> Result<()> {
    in_project(app, id, move |app, project| {
        app.config.host.open_with(&project.folder.existing(&with.path)?, &with.app);
        Ok(())
    })
    .await
}

pub async fn open_terminal(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<()> {
    in_project(app, id, move |app, project| {
        app.config.host.open_terminal(&project.folder.existing(&at.path)?);
        Ok(())
    })
    .await
}

#[derive(Deserialize)]
pub struct Name {
    query: String,
}

/// Finds files by their names, wherever they are.
pub async fn search_computer(State(app): Shared, Query(name): Query<Name>) -> Result<Json<Vec<FoundFile>>> {
    blocking(move || {
        let kinds = app.store.settings()?.search_kinds;
        Ok(Json(search_places(&places(&app), &name.query, &kinds)))
    })
    .await
}

/// Where a container has its documents, or else where people have theirs.
fn places(app: &App) -> Vec<PathBuf> {
    if let Some(documents) = &app.config.documents {
        return vec![documents.clone()];
    }
    let Some(home) = dirs::home_dir() else { return Vec::new() };
    let first = [dirs::document_dir(), dirs::desktop_dir(), dirs::download_dir()].into_iter().flatten().collect();
    let skipped = [dirs::picture_dir(), dirs::audio_dir(), dirs::video_dir(), dirs::public_dir(), dirs::template_dir()];
    places_in(&home, first, &skipped.into_iter().flatten().collect::<Vec<_>>())
}
