//! Newer versions of the app. Windows hear about progress through the events.

use super::{Shared, blocking};
use crate::{
    error::{AppError, Result},
    updates::detached,
};
use axum::{Json, extract::State};
use model::{app::ErrorCode, update::AppUpdate};

/// Asks GitHub. Without a newer version, the answer is empty.
pub async fn check(State(app): Shared) -> Result<Json<Option<AppUpdate>>> {
    let answer = detached(move || app.config.updater.check()).await;
    let answer = answer.ok_or_else(|| AppError::new(ErrorCode::Internal, "The look for updates broke off."))?;
    answer.map(Json).map_err(|error| AppError::new(ErrorCode::Unsupported, error.to_string()))
}

pub async fn download(State(app): Shared) {
    app.config.updater.download();
}

pub async fn pause(State(app): Shared) {
    app.config.updater.pause();
}

pub async fn resume(State(app): Shared) {
    app.config.updater.resume();
}

pub async fn stop(State(app): Shared) {
    app.config.updater.stop();
}

pub async fn put_off(State(app): Shared) {
    app.config.updater.put_off();
}

pub async fn install(State(app): Shared) {
    app.config.updater.install();
}

pub async fn retry(State(app): Shared) {
    app.config.updater.retry();
}

/// Closes the app and starts the version that has been installed.
pub async fn restart(State(app): Shared) -> Result<()> {
    blocking(move || {
        if !app.config.updater.is_installed() {
            return Err(AppError::new(ErrorCode::Invalid, "There is no update to start."));
        }
        app.config.host.restart();
        Ok(())
    })
    .await
}
