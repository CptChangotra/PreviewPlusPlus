//! Workspaces: a folder of study material with its own colour and open tabs.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Workspace {
    pub id: Uuid,
    pub name: String,
    /// Absolute path of the folder on the machine that runs the server.
    pub root: String,
    pub color: WorkspaceColor,
    pub kind: WorkspaceKind,
    /// Position in the switcher.
    pub position: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WorkspaceKind {
    /// Chosen by the user and listed in the switcher.
    Folder,
    /// Created behind the scenes to show a single file that belongs to no workspace.
    Solo,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WorkspaceColor {
    #[default]
    Sage,
    Slate,
    Ocean,
    Sand,
    Lavender,
    Rose,
    Amber,
    Mist,
}

impl WorkspaceColor {
    pub const ALL: [Self; 8] =
        [Self::Sage, Self::Slate, Self::Ocean, Self::Sand, Self::Lavender, Self::Rose, Self::Amber, Self::Mist];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Sage => "Green",
            Self::Slate => "Gray",
            Self::Ocean => "Blue",
            Self::Sand => "Yellow",
            Self::Lavender => "Purple",
            Self::Rose => "Pink",
            Self::Amber => "Orange",
            Self::Mist => "Teal",
        }
    }

    pub const fn css(self) -> &'static str {
        match self {
            Self::Sage => "rgb(97 166 122)",
            Self::Slate => "rgb(122 133 148)",
            Self::Ocean => "rgb(77 143 204)",
            Self::Sand => "rgb(209 184 87)",
            Self::Lavender => "rgb(148 122 199)",
            Self::Rose => "rgb(209 122 148)",
            Self::Amber => "rgb(214 143 77)",
            Self::Mist => "rgb(87 166 168)",
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct NewWorkspace {
    /// Empty means "use the folder's name".
    #[serde(default)]
    pub name: String,
    pub root: String,
    #[serde(default)]
    pub color: WorkspaceColor,
}

/// Only the fields that are present change.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct WorkspaceUpdate {
    pub name: Option<String>,
    pub color: Option<WorkspaceColor>,
}

/// One folder in the "choose a folder" list shown when there is no native dialog.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FolderListing {
    pub path: String,
    /// `None` at the top of what the server may show.
    pub parent: Option<String>,
    pub folders: Vec<String>,
}
