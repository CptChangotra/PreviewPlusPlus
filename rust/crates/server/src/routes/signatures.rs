//! Saved signatures.

use super::{Shared, blocking};
use crate::error::Result;
use axum::{
    Json,
    body::Bytes,
    extract::{Path, State},
    http::header,
    response::IntoResponse,
};
use model::pdf::{NewSignature, SavedSignature};
use uuid::Uuid;

pub async fn list(State(app): Shared) -> Result<Json<Vec<SavedSignature>>> {
    blocking(move || Ok(Json(app.store.signatures()?))).await
}

pub async fn add(State(app): Shared, Json(signature): Json<NewSignature>) -> Result<Json<SavedSignature>> {
    blocking(move || Ok(Json(app.store.add_signature(signature)?))).await
}

pub async fn delete(State(app): Shared, Path(id): Path<Uuid>) -> Result<()> {
    blocking(move || Ok(app.store.delete_signature(id)?)).await
}

/// Takes the paper out of a picture of a signature. Nothing is saved yet.
pub async fn import(picture: Bytes) -> Result<impl IntoResponse> {
    blocking(move || Ok(([(header::CONTENT_TYPE, "image/png")], pdf::signature::import(&picture)?.to_png()))).await
}
