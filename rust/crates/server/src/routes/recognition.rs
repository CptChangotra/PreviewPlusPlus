//! Text recognition.

use super::{Shared, in_project, pdfs::AtPage};
use crate::error::Result;
use axum::{
    Json,
    extract::{Path, Query, State},
};
use model::pdf::TextLine;
use uuid::Uuid;

pub async fn recognize(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<AtPage>,
) -> Result<Json<Vec<TextLine>>> {
    in_project(app, id, move |app, project| Ok(Json(app.documents.recognize(project, &at.path, at.page)?))).await
}
