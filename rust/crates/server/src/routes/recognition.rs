//! Text recognition.

use super::{Shared, in_project, pdfs::AtPage};
use crate::error::Result;
use axum::{
    Json,
    extract::{Path, Query, State},
};
use model::pdf::TextLine;
use pdf::RenderOptions;
use uuid::Uuid;

/// About 300 dpi, which Tesseract is trained for.
const SCALE: f32 = 4.0;

pub async fn recognize(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<AtPage>,
) -> Result<Json<Vec<TextLine>>> {
    in_project(app, id, move |app, project| {
        let open = app.documents.pdf(project, &at.path)?;
        if let Some(known) = app.documents.recognized.load(&open.version, at.page) {
            return Ok(Json(known));
        }
        let size = open.file.page_sizes().get(at.page).copied().ok_or(pdf::PdfError::NoSuchPage(at.page))?;
        let image = open.file.render(at.page, RenderOptions { scale: SCALE, dark: false })?;
        // Very large pages are rendered at a lower scale than asked for.
        let scale = f64::from(image.width) / size.width;
        let lines = ocr::recognize(&image.to_png(), scale)?;
        app.documents.recognized.save(&open.version, at.page, &lines);
        Ok(Json(lines))
    })
    .await
}
