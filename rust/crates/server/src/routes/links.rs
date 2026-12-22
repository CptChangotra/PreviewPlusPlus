//! Links, tags and the graph.

use super::{At, Shared, in_project};
use crate::error::Result;
use axum::{
    Json,
    extract::{Path, Query, State},
};
use model::link::{Graph, LinkTarget, Mention, TagCount};
use serde::Deserialize;
use uuid::Uuid;

#[derive(Deserialize)]
pub struct Link {
    target: String,
    wiki: bool,
    from: String,
}

pub async fn resolve(State(app): Shared, Path(id): Path<Uuid>, Query(link): Query<Link>) -> Result<Json<LinkTarget>> {
    in_project(app, id, move |_, project| {
        let (target, anchor) = markdown::split_anchor(&link.target, link.wiki);
        let path = project.with_index(|index| index.find(&target, link.wiki, &link.from))?;
        Ok(Json(LinkTarget { path, anchor }))
    })
    .await
}

pub async fn backlinks(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<Json<Vec<Mention>>> {
    in_project(app, id, move |_, project| project.with_index(|index| Json(index.backlinks(&at.path)))).await
}

pub async fn tags(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<Vec<TagCount>>> {
    in_project(app, id, |_, project| project.with_index(|index| Json(index.tags()))).await
}

#[derive(Deserialize)]
pub struct Tag {
    tag: String,
}

pub async fn tagged(State(app): Shared, Path(id): Path<Uuid>, Query(tag): Query<Tag>) -> Result<Json<Vec<Mention>>> {
    in_project(app, id, move |_, project| project.with_index(|index| Json(index.tagged(&tag.tag)))).await
}

pub async fn graph(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<Graph>> {
    in_project(app, id, |_, project| project.with_index(|index| Json(index.graph()))).await
}
