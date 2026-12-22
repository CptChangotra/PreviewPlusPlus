//! Notes and other text files.

use super::{At, Shared, in_project};
use crate::{error::Result, projects::Project};
use axum::{
    Json,
    extract::{Path, Query, State},
};
use links::Index;
use markdown::Resolver;
use model::{
    document::FileVersion,
    file::{SaveText, TextFile, join, parent_of},
    markdown::{RenderRequest, RenderedNote},
};
use percent_encoding::{NON_ALPHANUMERIC, utf8_percent_encode};
use uuid::Uuid;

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
        let version = library::replace(&project.folder, &at.path, &save.base, save.text.as_bytes())?;
        project.touch();
        Ok(Json(version))
    })
    .await
}

pub async fn render(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(note): Json<RenderRequest>,
) -> Result<Json<RenderedNote>> {
    in_project(app, id, move |app, project| {
        let remote_images = app.store.settings()?.remote_images;
        project.with_index(|index| {
            let resolver = NoteResolver { project, index, note: &note.path, remote_images };
            Json(markdown::render(&note.text, &note.path, &resolver))
        })
    })
    .await
}

struct NoteResolver<'a> {
    project: &'a Project,
    index: &'a Index,
    note: &'a str,
    remote_images: bool,
}

impl Resolver for NoteResolver<'_> {
    fn resolve(&self, target: &str, wiki: bool) -> Option<String> {
        self.index.find(target, wiki, self.note).or_else(|| {
            // A note opened on its own has no index, but its pictures are still next to it.
            let beside = join(parent_of(self.note), target);
            self.project.folder.existing(&beside).ok().filter(|path| path.is_file()).map(|_| beside)
        })
    }

    fn file_url(&self, path: &str) -> String {
        format!("/api/workspaces/{}/raw?path={}", self.project.id, encode(path))
    }

    fn pdf_page_url(&self, path: &str, page: usize) -> String {
        format!("/api/workspaces/{}/pdf/page?path={}&page={page}&scale=1.5", self.project.id, encode(path))
    }

    fn allows_remote_images(&self) -> bool {
        self.remote_images
    }
}

fn encode(path: &str) -> String {
    utf8_percent_encode(path, NON_ALPHANUMERIC).to_string()
}
