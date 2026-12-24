//! Picture in Picture.

use super::{Shared, blocking};
use crate::error::{AppError, Result};
use axum::{
    Json,
    extract::{Path, State},
};
use model::{
    app::ErrorCode,
    floating::{Floating, Followed},
};
use uuid::Uuid;

pub async fn open(State(app): Shared, Json(floating): Json<Floating>) -> Result<()> {
    blocking(move || app.open_floating(floating)).await
}

/// What the window with this id is to show.
pub async fn find(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<Floating>> {
    let gone = || AppError::new(ErrorCode::NotFound, "That window is closed.");
    app.floating.find(id).map(Json).ok_or_else(gone)
}

pub async fn close(State(app): Shared, Path(id): Path<Uuid>) {
    app.close_floating(id);
}

pub async fn follow(State(app): Shared, Path(id): Path<Uuid>, Json(followed): Json<Followed>) -> Result<()> {
    app.follow_from_floating(id, followed)
}
