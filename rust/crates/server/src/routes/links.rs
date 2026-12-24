//! Links, tags and the graph.

use super::{At, Shared, in_project};
use crate::{error::Result, projects::Project};
use axum::{
    Json,
    extract::{Path, Query, State},
};
use model::link::{Graph, GraphPlaces, LinkTarget, Mention, TagCount};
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
        let path = project.with_index(|index| project.find(index, &target, link.wiki, &link.from))?;
        Ok(Json(LinkTarget { path, anchor }))
    })
    .await
}

pub async fn backlinks(State(app): Shared, Path(id): Path<Uuid>, Query(at): Query<At>) -> Result<Json<Vec<Mention>>> {
    in_project(app, id, move |_, project| {
        let path = project.to_library(&at.path);
        Ok(Json(named(project, project.with_index(|index| index.backlinks(&path))?)))
    })
    .await
}

/// With the names that the window knows the notes by.
fn named(project: &Project, mentions: Vec<Mention>) -> Vec<Mention> {
    let name = |mention: Mention| Mention { path: project.local_name(mention.path), ..mention };
    mentions.into_iter().map(name).collect()
}

pub async fn tags(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<Vec<TagCount>>> {
    in_project(app, id, |_, project| project.with_index(|index| Json(index.tags()))).await
}

#[derive(Deserialize)]
pub struct Tag {
    tag: String,
}

pub async fn tagged(State(app): Shared, Path(id): Path<Uuid>, Query(tag): Query<Tag>) -> Result<Json<Vec<Mention>>> {
    in_project(app, id, move |_, project| Ok(Json(named(project, project.with_index(|index| index.tagged(&tag.tag))?))))
        .await
}

pub async fn graph(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<Graph>> {
    in_project(app, id, |_, project| project.with_index(|index| Json(index.graph()))).await
}

pub async fn graph_places(State(app): Shared, Path(id): Path<Uuid>) -> Result<Json<GraphPlaces>> {
    in_project(app, id, move |app, _| Ok(Json(app.store.graph_places(id)?))).await
}

pub async fn save_graph_places(
    State(app): Shared,
    Path(id): Path<Uuid>,
    Json(places): Json<GraphPlaces>,
) -> Result<Json<()>> {
    in_project(app, id, move |app, _| Ok(Json(app.store.save_graph_places(id, &places)?))).await
}
