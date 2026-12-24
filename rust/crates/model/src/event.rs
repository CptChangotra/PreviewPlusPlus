//! Messages the server pushes to open windows.

use crate::{
    floating::{Floating, Followed},
    update::AppUpdate,
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ServerEvent {
    /// Files were added, removed, renamed or edited, by this app or any other program.
    FilesChanged { workspace: Uuid, paths: Vec<String> },
    /// A file or folder has another absolute path now. Everything that shows it follows.
    FileMoved { from: String, to: String },
    /// Asks one window to show a workspace or group, because it is the right one for it.
    Show { window: Uuid, place: Uuid },
    /// Asks what a new PDF in this folder should look like. Without a window, the first one does.
    NewPdf { window: Option<Uuid>, folder: String, name: String },
    /// Something that was asked for from outside did not work.
    Problem { message: String },
    /// All documents that float in windows of their own.
    FloatingChanged { all: Vec<Floating> },
    /// Asks the window to open something from a floating one that belongs to it.
    Follow { window: Uuid, place: Uuid, followed: Followed },
    /// Workspaces or groups were added, changed or removed.
    WorkspacesChanged,
    /// Another window changed the settings.
    SettingsChanged {
        /// The one that did, which knows already.
        window: Uuid,
    },
    /// "Reopen Closed Window" has something else to do, or nothing.
    ClosedWindowsChanged,
    /// Nothing means that there is no newer version to talk about.
    UpdateChanged { update: Option<AppUpdate> },
    /// The app has been started again by an update. If the versions are the same, it did not work.
    Updated { from: String, to: String },
}
