//! Facts about the running app that the UI needs before it can draw anything.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

/// What people read.
pub const APP_NAME: &str = "Preview++";
/// What data folders and files are called.
pub const APP_ID: &str = "previewplusplus";

/// What this installation can do. The browser build hides what a container cannot offer.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Capabilities {
    /// Native file and folder dialogs exist (desktop only).
    pub native_dialogs: bool,
    /// Shells can run here (desktop only).
    #[serde(default)]
    pub terminal: bool,
    /// Tesseract is installed, so scanned pages can be read.
    pub ocr: bool,
    /// The user signs in with a password, so "Sign out" makes sense.
    pub password: bool,
    /// Where the user was last, on this or any other device.
    pub last_workspace: Option<Uuid>,
}

/// The body of every failed API response.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ApiError {
    pub code: ErrorCode,
    pub message: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ErrorCode {
    NotSignedIn,
    Forbidden,
    NotFound,
    /// The file changed on disk since it was loaded.
    Conflict,
    AlreadyExists,
    Invalid,
    Unsupported,
    Internal,
}
