//! Routes that belong to no workspace.

use super::{
    Result, encode,
    request::{get, post, put, send},
};
use gloo_net::http::Method;
use model::{
    app::Capabilities,
    settings::Settings,
    workspace::{FolderListing, NewWorkspace, Workspace, WorkspaceUpdate},
};
use serde::Deserialize;
use uuid::Uuid;

pub async fn login(password: &str) -> Result<()> {
    post("/api/login", &serde_json::json!({ "password": password })).await
}

pub async fn logout() -> Result<()> {
    post("/api/logout", &()).await
}

pub async fn capabilities() -> Result<Capabilities> {
    get("/api/capabilities").await
}

pub async fn settings() -> Result<Settings> {
    get("/api/settings").await
}

pub async fn save_settings(settings: &Settings) -> Result<()> {
    put("/api/settings", settings).await
}

pub async fn workspaces() -> Result<Vec<Workspace>> {
    get("/api/workspaces").await
}

pub async fn create_workspace(new: &NewWorkspace) -> Result<Workspace> {
    post("/api/workspaces", new).await
}

pub async fn update_workspace(id: Uuid, change: &WorkspaceUpdate) -> Result<Workspace> {
    send(Method::PATCH, &format!("/api/workspaces/{id}"), change).await
}

pub async fn remove_workspace(id: Uuid) -> Result<()> {
    send(Method::DELETE, &format!("/api/workspaces/{id}"), &()).await
}

/// Subfolders of `path`, or of the topmost folder the server shows.
pub async fn folders(path: Option<&str>) -> Result<FolderListing> {
    get(&path.map_or("/api/folders".to_owned(), |path| format!("/api/folders?path={}", encode(path)))).await
}

pub async fn pick_folder() -> Result<Option<String>> {
    post("/api/dialogs/folder", &()).await
}

#[derive(Deserialize)]
pub struct Opened {
    pub workspace: Uuid,
    pub path: String,
}

pub async fn pick_document() -> Result<Option<Opened>> {
    post("/api/dialogs/document", &()).await
}
