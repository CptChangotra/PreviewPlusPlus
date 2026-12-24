//! Newer versions of the app. How far they are comes through the events.

use super::{Result, request::post};
use model::update::AppUpdate;

/// Asks GitHub. `None` means that this is the newest version.
pub async fn check_for_updates() -> Result<Option<AppUpdate>> {
    post("/api/update/check", &()).await
}

#[derive(Clone, Copy, Debug)]
pub enum UpdateAction {
    Download,
    Pause,
    Resume,
    Stop,
    PutOff,
    Install,
    Retry,
}

pub async fn update(action: UpdateAction) -> Result<()> {
    let route = match action {
        UpdateAction::Download => "download",
        UpdateAction::Pause => "pause",
        UpdateAction::Resume => "resume",
        UpdateAction::Stop => "stop",
        UpdateAction::PutOff => "put-off",
        UpdateAction::Install => "install",
        UpdateAction::Retry => "retry",
    };
    post(&format!("/api/update/{route}"), &()).await
}

pub async fn restart() -> Result<()> {
    post("/api/update/restart", &()).await
}
