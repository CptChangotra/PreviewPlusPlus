//! Notes and other text files.

use super::{At, Shared, in_project};
use crate::{
    error::{AppError, Result},
    projects::Project,
};
use axum::{
    Json,
    extract::{Path, Query, State},
};
use find::Pattern;
use links::Index;
use markdown::{RenderStyle, Resolver};
use model::{
    app::ErrorCode,
    document::FileVersion,
    file::{SaveText, TextFile},
    markdown::{RenderRequest, RenderedNote},
    search::{FindOptions, FindRequest},
};
use percent_encoding::{NON_ALPHANUMERIC, utf8_percent_encode};
use std::ops::Range;
use uuid::Uuid;

/// More matches than anyone goes through.
const MAX_MATCHES: usize = 5_000;

pub async fn read(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<Json<TextFile>> {
    in_project(app, id, move |_, project| Ok(Json(library::read_text(&project.folder, &at.path)?))).await
}

pub async fn save(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Query(at): Query<At>,
    Json(save): Json<SaveText>,
) -> Result<Json<FileVersion>> {
    in_project(app, id, move |_, project| {
        let text = save.text.as_bytes();
        let version = match &save.base {
            Some(base) => library::replace(&project.folder, &at.path, base, text)?,
            None => library::overwrite(&project.folder, &at.path, text)?,
        };
        project.touch();
        Ok(Json(version))
    })
    .await
}

/// Finds words in the text of the editor, which may be ahead of the file.
pub async fn find(Json(request): Json<FindRequest>) -> Result<Json<Vec<Range<usize>>>> {
    let pattern = pattern(&request.query, request.options)?;
    let find = move || pattern.map_or(Vec::new(), |pattern| pattern.ranges(&request.text, MAX_MATCHES));
    Ok(Json(tokio::task::spawn_blocking(find).await?))
}

/// A mistake in a regular expression is the user's to correct.
pub(super) fn pattern(query: &str, options: FindOptions) -> Result<Option<Pattern>> {
    Pattern::new(query, options).map_err(|problem| AppError::new(ErrorCode::Invalid, problem))
}

pub async fn render(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(note): Json<RenderRequest>,
) -> Result<Json<RenderedNote>> {
    in_project(app, id, move |app, project| {
        let settings = app.store.settings()?.notes;
        let style = RenderStyle {
            remote_images: settings.remote_images,
            strict_breaks: settings.strict_breaks,
            html: settings.render_html,
            is_alone: false,
        };
        project.with_index(|index| {
            let resolver = NoteResolver { project, index, note: &note.path };
            Json(markdown::render(&note.text, &note.path, &resolver, style))
        })
    })
    .await
}

struct NoteResolver<'a> {
    project: &'a Project,
    index: &'a Index,
    note: &'a str,
}

impl Resolver for NoteResolver<'_> {
    fn resolve(&self, target: &str, wiki: bool) -> Option<String> {
        self.project.find(self.index, target, wiki, self.note)
    }

    fn file_url(&self, path: &str) -> String {
        format!("/api/workspaces/{}/raw?path={}", self.project.id, encode(path))
    }

    fn pdf_page_url(&self, path: &str, page: usize) -> String {
        format!("/api/workspaces/{}/pdf/page?path={}&page={page}&scale=1.5", self.project.id, encode(path))
    }
}

fn encode(path: &str) -> String {
    utf8_percent_encode(path, NON_ALPHANUMERIC).to_string()
}
