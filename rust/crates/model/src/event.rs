//! Messages the server pushes to open windows.

use crate::update::AppUpdate;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ServerEvent {
    /// Files were added, removed, renamed or edited, by this app or any other program.
    FilesChanged {
        workspace: Uuid,
        paths: Vec<String>,
    },
    /// Something outside the window, such as the command line, asked for a document.
    OpenDocument {
        workspace: Uuid,
        path: String,
    },
    WorkspacesChanged,
    /// Nothing means that there is no newer version to talk about.
    UpdateChanged {
        update: Option<AppUpdate>,
    },
    /// The app has been started again by an update. If the versions are the same, it did not work.
    Updated {
        from: String,
        to: String,
    },
}
