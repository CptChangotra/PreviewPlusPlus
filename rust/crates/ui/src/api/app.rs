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

/// `window` is the one that has changed them. The others will hear of it.
pub async fn save_settings(window: Uuid, settings: &Settings) -> Result<()> {
    put(&format!("/api/settings?window={window}"), settings).await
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

/// The workspace the tour takes place in.
pub async fn practice() -> Result<Workspace> {
    post("/api/practice", &()).await
}

pub async fn remove_workspace(id: Uuid) -> Result<()> {
    send(Method::DELETE, &format!("/api/workspaces/{id}"), &()).await
}

/// Subfolders of `path`, or of the topmost folder the server shows.
pub async fn folders(path: Option<&str>) -> Result<FolderListing> {
    get(&path.map_or("/api/folders".to_owned(), |path| format!("/api/folders?path={}", encode(path)))).await
}
