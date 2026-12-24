//! Windows, the dialogs above them, and what was open before.

use super::{
    Result, encode,
    request::{get, post, put, send},
};
use gloo_net::http::Method;
use model::{
    file::FileOperation,
    quick_open::FoundFile,
    recent::Recent,
    window::{ClosedWindow, Start, Wish},
    workspace::{ListedFiles, NewGroup, NewSolo, Workspace},
};
use uuid::Uuid;

/// Only for the desktop app. A browser opens its own.
pub async fn open_window(start: Start) -> Result<()> {
    post("/api/windows", &start).await
}

/// Has the desktop app open something, as if it was asked from outside.
pub async fn open(wishes: &[Wish]) -> Result<()> {
    post("/api/open", &wishes).await
}

/// Even if some window shows the place already.
pub async fn open_another_window(place: Uuid) -> Result<()> {
    post("/api/windows/another", &place).await
}

/// Tells the server what this window shows, so that it can be found and reopened.
pub async fn window_shows(window: Uuid, place: Option<Uuid>) -> Result<()> {
    put(&format!("/api/windows/{window}"), &place).await
}

/// The answer to the desktop's question whether the window may be closed.
pub async fn may_close(window: Uuid, may: bool) -> Result<()> {
    put(&format!("/api/windows/{window}/closing"), &may).await
}

pub async fn last_closed_window() -> Result<Option<ClosedWindow>> {
    get("/api/windows/closed").await
}

pub async fn create_group(new: &NewGroup) -> Result<Workspace> {
    post("/api/groups", new).await
}

pub async fn create_solo(new: &NewSolo) -> Result<Workspace> {
    post("/api/solo", new).await
}

pub async fn list_files(place: Uuid, files: Vec<String>) -> Result<Workspace> {
    put(&format!("/api/workspaces/{place}/listed"), &ListedFiles { files }).await
}

pub async fn unlist_files(place: Uuid, files: Vec<String>) -> Result<Workspace> {
    send(Method::DELETE, &format!("/api/workspaces/{place}/listed"), &ListedFiles { files }).await
}

/// `start` is where the dialog begins.
pub async fn pick_folder(start: Option<&str>) -> Result<Option<String>> {
    post(&dialog("folder", start), &()).await
}

pub async fn pick_documents(start: Option<&str>) -> Result<Vec<String>> {
    post(&dialog("documents", start), &()).await
}

/// Finds the file behind a name that a program has printed in the terminal. A folder is shown right away.
pub async fn follow(name: &str, folder: &str) -> Result<Option<String>> {
    post("/api/terminal/follow", &serde_json::json!({ "name": name, "folder": folder })).await
}

fn dialog(kind: &str, start: Option<&str>) -> String {
    let query = start.map(|start| format!("?folder={}", encode(start))).unwrap_or_default();
    format!("/api/dialogs/{kind}{query}")
}

/// Makes a document in a folder that no open workspace needs to have. Returns its absolute path.
pub async fn create_anywhere(operation: &FileOperation) -> Result<String> {
    post("/api/documents", operation).await
}

pub async fn reveal(path: &str) -> Result<()> {
    post(&format!("/api/reveal?path={}", encode(path)), &()).await
}

/// Whether there are files on the clipboard.
pub async fn has_copied_files() -> Result<bool> {
    get("/api/copied").await
}

/// Files anywhere on the computer whose names match.
pub async fn search_computer(query: &str) -> Result<Vec<FoundFile>> {
    get(&format!("/api/computer?query={}", encode(query))).await
}

pub async fn recents() -> Result<Vec<Recent>> {
    get("/api/recents").await
}

pub async fn remember_recent(recent: &Recent) -> Result<()> {
    put("/api/recents", recent).await
}

pub async fn forget_recent(path: &str) -> Result<()> {
    send(Method::DELETE, &format!("/api/recents?path={}", encode(path)), &()).await
}
